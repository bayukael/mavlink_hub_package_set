#!/usr/bin/env bash
#
# run_heartbeat_generator_and_presence_monitor_udp.sh — run one mavlink_hub
# instance with BOTH the heartbeat_generator and the presence_monitor agents on a
# udp_byte_transport endpoint that LOOPS BACK to itself, in the FOREGROUND so
# the TUI is observable.
#
# The UDP endpoint binds a local port and connects to 127.0.0.1 on the SAME port
# (local_port == remote_port), so the HEARTBEATs the heartbeat_generator sends
# out the endpoint are delivered back to the hub's own endpoint as inbound
# traffic. The presence_monitor listens on that endpoint and therefore counts the
# heartbeat_generator's messages and reports its SYS_ID 99 / its emission rate.
#
# User plan: resources/run_heartbeat_generator_and_presence_monitor_udp_user_plan.json

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=common.sh
source "$SCRIPT_DIR/common.sh"

PORT="18550"
FREQ="1"

show_help() {
  cat <<EOF
Usage: run_heartbeat_generator_and_presence_monitor_udp.sh --prefix <dir> --hub <file> [options]
Runs mavlink_hub with heartbeat_generator AND presence_monitor agents on a
self-looping udp_byte_transport endpoint (local_port == remote_port on
127.0.0.1), so presence_monitor reports the heartbeat_generator's SYS_ID 99.
Foreground; observe the TUI, then Ctrl-C.
Options:
    --prefix <dir>   Install prefix of the comm-only bundle.
    --hub <file>     Path to the mavlink_hub executable.
    --port <p>       UDP loopback port, used as both local and remote (default $PORT).
    --freq <hz>      heartbeat_generator emission rate (default $FREQ).
    -h, --help       Show this help.

$(usage_common)
EOF
}

F=""
while [ $# -gt 0 ]; do
  case "$1" in
    --prefix) PREFIX="$2"; shift 2;;
    --hub) HUB="$2"; shift 2;;
    --port) PORT="$2"; shift 2;;
    --freq) F="$2"; shift 2;;
    -h|--help) show_help; exit 0;;
    *) echo "Unknown option: $1" >&2; show_help >&2; exit 1;;
  esac
done
[ -n "$PREFIX" ] || { show_help >&2; exit 1; }
[ -n "$HUB" ] || { show_help >&2; exit 1; }
[ -n "$F" ] && FREQ="$F"

mhp_test_cleanup_on_exit
mhp_run "run_heartbeat_generator_and_presence_monitor_udp_user_plan.json" \
  "PORT=$PORT" "FREQ=$FREQ"
