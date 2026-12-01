#!/usr/bin/env bash
#
# run_loopback_serial.sh — set up and run the comm-only transport+plugin plumbing
# over serial WITHOUT hardware, using a socat virtual PTY pair.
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
# The RECEIVER hub runs in the FOREGROUND so its TUI is observable: read the
# presence_monitor report from the TUI Agent list 'Report' column and verify the
# expected behavior by eye (see ../README.md). The sender runs in the background;
# only the receiver's report matters. This scenario requires no hardware.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=common.sh
source "$SCRIPT_DIR/common.sh"

BAUD="115200"
HEARTBEAT_FREQ="1"
HEARTBEAT_SYSID="99"
WAIT_S="3"

show_help() {
  cat <<EOF
Usage: run_loopback_serial.sh --prefix <dir> --hub <file> [options]

Sets up and runs the comm-only serial loopback scenario over a socat virtual
PTY pair: two mavlink_hub instances (one sending heartbeat_generator, one
receiving presence_monitor) bridged through a PTY pair, so no serial hardware
is needed. The RECEIVER hub runs in the foreground; observe its TUI Agent list
'Report' column and verify the expected presence_monitor behavior by eye
(expected SYS_ID ${HEARTBEAT_SYSID} present, frequency near the emission rate).
Ctrl-C quits and tears everything down.

Options:
    --prefix <dir>       Install prefix of the comm-only bundle.
    --hub <file>         Path to the mavlink_hub executable.
    --baud <rate>        Serial baud rate for both PTY endpoints (default $BAUD).
    --freq <hz>          heartbeat_generator emission rate (default $HEARTBEAT_FREQ).
    --sysid <id>         SYS_ID stamped on the emitted heartbeats (default $HEARTBEAT_SYSID).
    --wait <sec>         Seconds to let the traffic run before the receiver hub
                         opens (default $WAIT_S).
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
    -h|--help) show_help; exit 0;;
    *) echo "Unknown option: $1" >&2; show_help >&2; exit 1;;
  esac
done
[ -n "$PREFIX" ] || { show_help >&2; exit 1; }
[ -n "$HUB" ] || { show_help >&2; exit 1; }
if [ -n "${FREQ:-}" ]; then HEARTBEAT_FREQ="$FREQ"; fi
if [ -n "${SYSID:-}" ]; then HEARTBEAT_SYSID="$SYSID"; fi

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

echo "== Launching receiver hub (foreground) =="
echo "Give it a few seconds, then observe the presence_monitor report in the TUI."
sleep "$WAIT_S"
RECV_STATUS=0
mhp_launch_hub "receiver" "$RECV_PLAN" || RECV_STATUS=$?

# -- teardown (also wired as the EXIT trap) ------------------------------------
echo "== Teardown =="
mhp_teardown
exit "$RECV_STATUS"
