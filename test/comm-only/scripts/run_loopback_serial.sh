#!/usr/bin/env bash
#
# run_loopback_serial.sh — reproduce the comm-only transport+plugin plumbing over
# serial WITHOUT hardware, using a socat virtual PTY pair.
#
# A single socat process bridges a pair of virtual serial PTYs (end A <-> end B).
# Two mavlink_hub instances are launched, one per PTY end:
#
#     mavlink_hub (sender)                                  mavlink_hub (receiver)
#       heartbeat_generator  --serial-->  PTY A             PTY B  --serial-->  presence_monitor
#            (emits HEARTBEATs)         (socat bridge)     (reads incoming bytes)   (reports SYS_ID/hz)
#
# The sender's heartbeat_generator targets its serial endpoint (default SYS_ID 99);
# socat relays those bytes to PTY B, where the receiver's serial endpoint reads them
# and the receiver's presence_monitor counts them by SYS_ID.
#
# Two run modes:
#   * default: the receiver hub runs in the FOREGROUND so its TUI is observable;
#     read the presence_monitor report from the Agent list 'Report' column.
#   * --check: both hubs run headless in the background and the receiver's captured
#     TUI stream is mined automatically for the pass criteria (SYS_ID present + soft
#     frequency band). This is the [automatable] CI-friendly mode.
#
# This scenario requires no hardware.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=common.sh
source "$SCRIPT_DIR/common.sh"

BAUD="115200"
HEARTBEAT_FREQ="1"
HEARTBEAT_SYSID="99"
WAIT_S="3"
CHECK=0
# Soft frequency band factors around the emission rate (see README "Intended
# behavior"/soft assertion): the 5-sample sliding window reports ~1.25x a steady
# rate, so accept a wide band rather than an exact gate.
FREQ_LO="0.7"
FREQ_HI="1.4"

show_help() {
  cat <<EOF
Usage: run_loopback_serial.sh --prefix <dir> --hub <file> [options]

Launches the comm-only serial loopback scenario over a socat virtual PTY pair:
two mavlink_hub instances (one sending heartbeat_generator, one receiving
presence_monitor) bridged through a PTY pair, so no serial hardware is needed.

Default: the RECEIVER hub runs in the foreground; read its TUI Agent list
'Report' column to confirm SYS_ID ${HEARTBEAT_SYSID} is present in the
presence_monitor report. Ctrl-C quit tears everything down.

With --check: both hubs run headless and the receiver's captured stream is mined
for the pass criteria automatically (exits 0 on PASS, 1 on FAIL).

Options:
    --prefix <dir>       Install prefix of the comm-only bundle.
    --hub <file>         Path to the mavlink_hub executable.
    --baud <rate>        Serial baud rate for both PTY endpoints (default $BAUD).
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
    --baud) BAUD="$2"; shift 2;;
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

# -- prerequisites ------------------------------------------------------------
if ! command -v socat >/dev/null 2>&1; then
  echo "ERROR: 'socat' is required for the loopback serial scenario." >&2
  exit 1
fi

# -- setup socat PTY pair -----------------------------------------------------
# Tear down the socat bridge and both hubs on EVERY exit path (including a
# Ctrl-C'd foreground receiver, whose non-zero exit would otherwise trip set -e
# before the explicit teardown below runs).
mhp_teardown() {
  [ -n "${SOCAT_PID:-}" ] && kill "$SOCAT_PID" 2>/dev/null || true
  [ -n "${SENDER_PID:-}" ] && kill "$SENDER_PID" 2>/dev/null || true
  [ -n "${RECV_PID:-}" ] && kill "$RECV_PID" 2>/dev/null || true
  wait 2>/dev/null || true
}
MHP_TEST_EXTRA_TEARDOWN=mhp_teardown
mhp_test_cleanup_on_exit
TMPDIR_RUN="$MHP_TEST_TMPDIR"
SERIAL_A="$TMPDIR_RUN/serialA"
SERIAL_B="$TMPDIR_RUN/serialB"

echo "== Starting socat virtual PTY pair =="
socat pty,raw,echo=0,link="$SERIAL_A" "pty,raw,echo=0,link=$SERIAL_B" &
SOCAT_PID=$!
wait_for_path "$SERIAL_A" || true
wait_for_path "$SERIAL_B" || true
if [ ! -e "$SERIAL_A" ] || [ ! -e "$SERIAL_B" ]; then
  echo "ERROR: socat PTY links did not appear." >&2
  kill "$SOCAT_PID" 2>/dev/null || true
  exit 1
fi
echo "  * PTY A (sender serial endpoint) -> $SERIAL_A"
echo "  * PTY B (receiver serial endpoint) -> $SERIAL_B"
echo "  * socat pid $SOCAT_PID"

# -- render the per-role plans ------------------------------------------------
SENDER_PLAN="$TMPDIR_RUN/user_plan_sender.json"
mhp_render_template "$MHP_TEST_RESOURCES_DIR/user_plan_loopback_serial_sender.json" \
  "$SENDER_PLAN" "DEVICE=$SERIAL_A" "PREFIX=$PREFIX"
RECV_PLAN="$TMPDIR_RUN/user_plan_receiver.json"
mhp_render_template "$MHP_TEST_RESOURCES_DIR/user_plan_loopback_serial_receiver.json" \
  "$RECV_PLAN" "DEVICE=$SERIAL_B" "PREFIX=$PREFIX"

# bake any CLI freq/sysid override into the rendered sender plan
sed -i "s|\"heartbeat_freq\": *\"[0-9.]*\"|\"heartbeat_freq\": \"$HEARTBEAT_FREQ\"|" "$SENDER_PLAN"
sed -i "s|\"mavlink_sysid\": *\"[0-9]*\"|\"mavlink_sysid\": \"$HEARTBEAT_SYSID\"|" "$SENDER_PLAN"

# -- launch the two hubs ------------------------------------------------------
echo "== Launching sender hub (background) =="
MHP_APP_BACKGROUND=1 mhp_launch_hub "sender" "$SENDER_PLAN"
SENDER_PID=$MHP_HUB_PID
RECV_APP_CONFIG="$TMPDIR_RUN/app_config_receiver.json"

if [ "$CHECK" -eq 1 ]; then
  # Automatable mode: receiver also headless; mine its captured stream.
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
