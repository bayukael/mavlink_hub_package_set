#!/usr/bin/env bash
#
# run_loopback_udp.sh — reproduce the comm-only transport+plugin plumbing over
# UDP on localhost, using two mavlink_hub instances.
#
#     mavlink_hub (sender)                              mavlink_hub (receiver)
#       heartbeat_generator  --UDP 127.0.0.1:R-->        UdpByteTransport :<R>
#        (UdpByteTransport :<S>, dst 127.0.0.1:R)          presence_monitor
#            (emits HEARTBEATs to R)                          (reports SYS_ID/hz)
#
# The sender's UDP endpoint binds a local port <S> and sends to 127.0.0.1:<R>.
# The receiver's UDP endpoint binds local port <R> and its presence_monitor
# counts every incoming message by SYS_ID.
#
# Two run modes:
#   * default: the receiver hub runs in the FOREGROUND so its TUI is observable.
#   * --check: both hubs run headless and the receiver's captured TUI stream is
#     mined automatically for the pass criteria ([automatable] / CI-friendly).
#
# This scenario requires no hardware and no peer MAVLink device.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=common.sh
source "$SCRIPT_DIR/common.sh"

S_PORT="18550"
R_PORT="18551"
HEARTBEAT_FREQ="1"
HEARTBEAT_SYSID="99"
WAIT_S="3"
CHECK=0
FREQ_LO="0.7"
FREQ_HI="1.4"

show_help() {
  cat <<EOF
Usage: run_loopback_udp.sh --prefix <dir> --hub <file> [options]

Launches the comm-only UDP loopback scenario: two mavlink_hub instances on
localhost — one sending heartbeat_generator (to 127.0.0.1:$R_PORT), one receiving
presence_monitor (bound to $R_PORT) — so no hardware or peer MAVLink device is
needed.

Default: the RECEIVER hub runs in the foreground; read its TUI Agent list
'Report' column to confirm SYS_ID ${HEARTBEAT_SYSID} is present in the
presence_monitor report. Ctrl-C quit tears everything down.

With --check: both hubs run headless and the receiver's captured stream is mined
for the pass criteria automatically (exits 0 on PASS, 1 on FAIL).

Options:
    --prefix <dir>       Install prefix of the comm-only bundle.
    --hub <file>         Path to the mavlink_hub executable.
    --send-port <p>      Sender UDP local port (default $S_PORT).
    --recv-port <p>      Receiver UDP local port, the loopback target (default $R_PORT).
    --freq <hz>          heartbeat_generator emission rate (default $HEARTBEAT_FREQ).
    --sysid <id>         SYS_ID stamped on the emitted heartbeats (default $HEARTBEAT_SYSID).
    --wait <sec>         Seconds to let the traffic run before observing/checking
                         (default $WAIT_S; --check implies >= 8).
    --check              Automatable mode: assert SYS_ID presence + soft frequency band.
    -h, --help           Show this help.

$(usage_common)
EOF
}

FREQ=""
SYSID=""
while [ $# -gt 0 ]; do
  case "$1" in
    --prefix) PREFIX="$2"; shift 2;;
    --hub) HUB="$2"; shift 2;;
    --send-port) S_PORT="$2"; shift 2;;
    --recv-port) R_PORT="$2"; shift 2;;
    --freq) FREQ="$2"; shift 2;;
    --sysid) SYSID="$2"; shift 2;;
    --wait) WAIT_S="$2"; shift 2;;
    --check) CHECK=1; shift;;
    -h|--help) show_help; exit 0;;
    *) echo "Unknown option: $1" >&2; show_help >&2; exit 1;;
  esac
done
[ -n "$PREFIX" ] || { show_help >&2; exit 1; }
[ -n "$HUB" ] || { show_help >&2; exit 1; }
if [ -n "${FREQ:-}" ]; then HEARTBEAT_FREQ="$FREQ"; fi
if [ -n "${SYSID:-}" ]; then HEARTBEAT_SYSID="$SYSID"; fi
[ "$CHECK" -eq 1 ] && { [ "$WAIT_S" -lt 8 ] && WAIT_S=8; }

# Tear down both hubs on EVERY exit path (including a Ctrl-C'd foreground
# receiver, whose non-zero exit would otherwise trip set -e before the explicit
# teardown below runs).
mhp_teardown() {
  [ -n "${SENDER_PID:-}" ] && kill "$SENDER_PID" 2>/dev/null || true
  [ -n "${RECV_PID:-}" ] && kill "$RECV_PID" 2>/dev/null || true
  wait 2>/dev/null || true
}
MHP_TEST_EXTRA_TEARDOWN=mhp_teardown
mhp_test_cleanup_on_exit
TMPDIR_RUN="$MHP_TEST_TMPDIR"
# -- render the per-role plans ------------------------------------------------
SENDER_PLAN="$TMPDIR_RUN/user_plan_sender.json"
mhp_render_template "$MHP_TEST_RESOURCES_DIR/user_plan_loopback_udp_sender.json" \
  "$SENDER_PLAN" "LOCAL_PORT=$S_PORT" "REMOTE_PORT=$R_PORT" "PREFIX=$PREFIX"
echo "== Sender plan: local $S_PORT -> 127.0.0.1:$R_PORT =="

RECV_PLAN="$TMPDIR_RUN/user_plan_receiver.json"
mhp_render_template "$MHP_TEST_RESOURCES_DIR/user_plan_loopback_udp_receiver.json" \
  "$RECV_PLAN" "LOCAL_PORT=$R_PORT" "REMOTE_PORT=$S_PORT" "PREFIX=$PREFIX"
echo "== Receiver plan: bound to $R_PORT =="

sed -i "s|\"heartbeat_freq\": *\"[0-9.]*\"|\"heartbeat_freq\": \"$HEARTBEAT_FREQ\"|" "$SENDER_PLAN"
sed -i "s|\"mavlink_sysid\": *\"[0-9]*\"|\"mavlink_sysid\": \"$HEARTBEAT_SYSID\"|" "$SENDER_PLAN"

# -- launch the two hubs ------------------------------------------------------
echo "== Launching sender hub (background) =="
MHP_APP_BACKGROUND=1 mhp_launch_hub "sender" "$SENDER_PLAN"
SENDER_PID=$MHP_HUB_PID
RECV_APP_CONFIG="$TMPDIR_RUN/app_config_receiver.json"

if [ "$CHECK" -eq 1 ]; then
  mhp_write_app_config "$RECV_PLAN"
  cp "$MHP_APP_CONFIG" "$RECV_APP_CONFIG"
  echo "== Launching receiver hub (headless, for automated check) =="
  env "LD_LIBRARY_PATH=$PREFIX/lib" "$HUB" -c "$RECV_APP_CONFIG" < /dev/null > "$TMPDIR_RUN/receiver.log" 2>&1 &
  RECV_PID=$!
  echo "  * receiver pid $RECV_PID (log: $TMPDIR_RUN/receiver.log)"
  echo "== Waiting ${WAIT_S}s for traffic =="
  sleep "$WAIT_S"

  echo "== Automated check =="
  PASS=1
  if mhp_check_sysid_present "$TMPDIR_RUN/receiver.log" "$HEARTBEAT_SYSID"; then
    echo "  PASS: presence_monitor reports SYS_ID ${HEARTBEAT_SYSID}"
  else
    echo "  FAIL: presence_monitor report does not show SYS_ID ${HEARTBEAT_SYSID}"
    PASS=0
  fi
  # Frequency is a SOFT assertion: an out-of-band reading is recorded as a note,
  # never a failure (the pass rule is SYS_ID presence only). Readings can spike
  # transiently right after connect while a buffered burst drains.
  mhp_check_frequency "$TMPDIR_RUN/receiver.log" "$HEARTBEAT_SYSID" \
    "$HEARTBEAT_FREQ" "$FREQ_LO" "$FREQ_HI" || true
  echo "  (last report token: $(presence_report_token "$TMPDIR_RUN/receiver.log"))"

  # teardown (also wired as the EXIT trap)
  mhp_teardown
  if [ "$PASS" -eq 1 ]; then
    echo "RESULT: PASS"
    exit 0
  fi
  echo "RESULT: FAIL"
  exit 1
fi

# Observing mode: run the receiver in the foreground so its TUI is watchable.
echo "== Launching receiver hub (foreground) =="
echo "Give it a few seconds, then read the presence_monitor report below."
sleep "$WAIT_S"
RECV_STATUS=0
mhp_launch_hub "receiver" "$RECV_PLAN" || RECV_STATUS=$?

# -- teardown (also wired as the EXIT trap) ------------------------------------
echo "== Teardown =="
mhp_teardown
exit "$RECV_STATUS"
