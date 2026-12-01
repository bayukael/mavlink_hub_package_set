#!/usr/bin/env bash
#
# run_real_udp.sh — run mavlink_hub with the comm-only plugins against a UDP
# endpoint shared with PX4 / QGroundControl, with presence_monitor observing the
# inbound traffic.
#
# This is the REAL-HARDWARE tier of the comm-only test. A single mavlink_hub
# instance binds a UDP endpoint on localhost (the same pattern QGroundControl
# uses: local port 14550, remote PX4 at 127.0.0.1:14540). PX4's simulator or a
# real PX4 connected over UDP, and/or QGC on the same host, exchange MAVLink on
# that endpoint. heartbeat_generator emits a HEARTBEAT so peers see a MAVLink
# link; presence_monitor counts every inbound message by SYS_ID, so it can tell
# which peer produced the traffic (e.g. PX4 vs QGC).
#
# Pass criterion (read from the receiver's TUI 'Report' column):
#   - HARD: the expected peer SYS_ID(s) appear in the presence_monitor report —
#     at minimum the autopilot's SYS_ID (typically 1, confirm manually via
#     QGroundControl/MissionPlanner or another stable system).
#   - NOTE (not a gate): frequencies on this shared endpoint are aggregate inbound
#     rates, not the heartbeat rate; record any abnormal value as a note.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=common.sh
source "$SCRIPT_DIR/common.sh"

LOCAL_PORT="14550"
REMOTE_ADDR="127.0.0.1"
REMOTE_PORT="14540"

show_help() {
  cat <<EOF
Usage: run_real_udp.sh --prefix <dir> --hub <file> [options]

Runs the real-hardware/shared UDP scenario against a UDP endpoint on localhost
(PX4 over UDP and/or QGroundControl). Runs mavlink_hub in the FOREGROUND; read
the presence_monitor report from the TUI Agent list 'Report' column. Ctrl-C quits.

Options:
    --prefix <dir>       Install prefix of the comm-only bundle.
    --hub <file>         Path to the mavlink_hub executable.
    --local-port <p>     Local port to bind (default $LOCAL_PORT).
    --remote-addr <a>    Remote address (default $REMOTE_ADDR).
    --remote-port <p>    Remote PX4 port (default $REMOTE_PORT).
    -h, --help           Show this help.

$(usage_common)
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --prefix) PREFIX="$2"; shift 2;;
    --hub) HUB="$2"; shift 2;;
    --local-port) LOCAL_PORT="$2"; shift 2;;
    --remote-addr) REMOTE_ADDR="$2"; shift 2;;
    --remote-port) REMOTE_PORT="$2"; shift 2;;
    -h|--help) show_help; exit 0;;
    *) echo "Unknown option: $1" >&2; show_help >&2; exit 1;;
  esac
done
[ -n "$PREFIX" ] || { show_help >&2; exit 1; }
[ -n "$HUB" ] || { show_help >&2; exit 1; }

mhp_test_cleanup_on_exit
TMPDIR_RUN="$MHP_TEST_TMPDIR"

PLAN="$TMPDIR_RUN/user_plan_real_udp.json"
mhp_render_template "$MHP_TEST_RESOURCES_DIR/user_plan_real_udp.json" \
  "$PLAN" "LOCAL_PORT=$LOCAL_PORT" "REMOTE_ADDR=$REMOTE_ADDR" \
  "REMOTE_PORT=$REMOTE_PORT" "PREFIX=$PREFIX"
echo "== Real-hardware/shared UDP plan ($PLAN): local $LOCAL_PORT, remote $REMOTE_ADDR:$REMOTE_PORT =="

echo "== Launching mavlink_hub against the UDP endpoint (foreground) =="
echo "  Read the presence_monitor report from the TUI (Agent list 'Report' column)."
mhp_launch_hub "real_udp" "$PLAN"
RECV_STATUS=$?
wait 2>/dev/null || true
exit "$RECV_STATUS"
