#!/usr/bin/env bash
#
# run_real_serial.sh — run mavlink_hub with the comm-only plugins against a real
# Pixhawk on a serial/USB link, with presence_monitor observing the incoming
# traffic.
#
# This is the REAL-HARDWARE tier of the comm-only test. Unlike the loopback tier
# it requires a physical autopilot (Pixhawk or another MAVLink device) connected
# over serial/USB. A single mavlink_hub instance connects its serial endpoint to
# the device; heartbeat_generator emits a HEARTBEAT so the autopilot sees a
# MAVLink link; presence_monitor counts every inbound message by SYS_ID.
#
# Pass criterion (read from the receiver's TUI 'Report' column):
#   - HARD: the autopilot's SYS_ID appears in the presence_monitor report. Confirm
#     which SYS_ID is the autopilot via QGroundControl / Mission Planner (or your
#     system config) — it is typically 1.
#   - NOTE (not a gate): on real hardware the reported frequency is an aggregate
#     inbound rate (a real PX4 emits far more than HEARTBEATs), so it will NOT equal
#     the heartbeat_generator emission rate; record any abnormal value as a note.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=common.sh
source "$SCRIPT_DIR/common.sh"

DEVICE="/dev/ttyUSB0"
BAUD="115200"

show_help() {
  cat <<EOF
Usage: run_real_serial.sh --prefix <dir> --hub <file> [options]

Runs the real-hardware serial scenario against a physical autopilot (Pixhawk).
Requires the device to be present and readable/writable by your user (may need
dialout group / sudo). Runs mavlink_hub in the FOREGROUND; read the
presence_monitor report from the TUI Agent list 'Report' column. Ctrl-C quits.

Options:
    --prefix <dir>   Install prefix of the comm-only bundle.
    --hub <file>     Path to the mavlink_hub executable.
    --device <path>  Serial device of the autopilot (default $DEVICE).
    --baud <rate>    Baud rate (default $BAUD).
    -h, --help       Show this help.

$(usage_common)
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --prefix) PREFIX="$2"; shift 2;;
    --hub) HUB="$2"; shift 2;;
    --device) DEVICE="$2"; shift 2;;
    --baud) BAUD="$2"; shift 2;;
    -h|--help) show_help; exit 0;;
    *) echo "Unknown option: $1" >&2; show_help >&2; exit 1;;
  esac
done
[ -n "$PREFIX" ] || { show_help >&2; exit 1; }
[ -n "$HUB" ] || { show_help >&2; exit 1; }

if [ ! -e "$DEVICE" ]; then
  echo "ERROR: serial device '$DEVICE' does not exist. Plug in the autopilot and," >&2
  echo " if needed, pass --device <path> for your actual device." >&2
  exit 1
fi

mhp_test_cleanup_on_exit
TMPDIR_RUN="$MHP_TEST_TMPDIR"

PLAN="$TMPDIR_RUN/user_plan_real_serial.json"
mhp_render_template "$MHP_TEST_RESOURCES_DIR/user_plan_real_serial.json" \
  "$PLAN" "DEVICE=$DEVICE" "PREFIX=$PREFIX"
echo "== Real-hardware serial plan ($PLAN): $DEVICE @ $BAUD =="

echo "== Launching mavlink_hub against the autopilot (foreground) =="
echo "  Read the presence_monitor report from the TUI (Agent list 'Report' column)."
mhp_launch_hub "real_serial" "$PLAN"
RECV_STATUS=$?
wait 2>/dev/null || true
exit "$RECV_STATUS"
