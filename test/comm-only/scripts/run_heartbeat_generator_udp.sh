#!/usr/bin/env bash
#
# run_heartbeat_generator_udp.sh — run one mavlink_hub instance with only the
# heartbeat_generator agent against a udp_byte_transport endpoint on localhost,
# in the FOREGROUND so the TUI is observable.
#
# Isolates the heartbeat_generator agent (with the udp transport): its periodic
# emit loop runs against the localhost UDP endpoint, whose remote port has no
# listener, so nothing echoes back.
#
# User plan: resources/run_heartbeat_generator_udp_user_plan.json

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=common.sh
source "$SCRIPT_DIR/common.sh"

LOCAL_PORT="18550"
REMOTE_PORT="18551"
FREQ="1"

show_help() {
  cat <<EOF
Usage: run_heartbeat_generator_udp.sh --prefix <dir> --hub <file> [options]
Runs mavlink_hub with the heartbeat_generator agent on a udp_byte_transport
endpoint on localhost (foreground; observe the TUI, then Ctrl-C).
Options:
    --prefix <dir>       Install prefix of the comm-only bundle.
    --hub <file>         Path to the mavlink_hub executable.
    --local-port <p>     Local port to bind (default $LOCAL_PORT).
    --remote-port <p>    Remote localhost port to send to (default $REMOTE_PORT).
    --freq <hz>          heartbeat_generator emission rate (default $FREQ).
    -h, --help           Show this help.

$(usage_common)
EOF
}

F=""
while [ $# -gt 0 ]; do
  case "$1" in
    --prefix) PREFIX="$2"; shift 2;;
    --hub) HUB="$2"; shift 2;;
    --local-port) LOCAL_PORT="$2"; shift 2;;
    --remote-port) REMOTE_PORT="$2"; shift 2;;
    --freq) F="$2"; shift 2;;
    -h|--help) show_help; exit 0;;
    *) echo "Unknown option: $1" >&2; show_help >&2; exit 1;;
  esac
done
[ -n "$PREFIX" ] || { show_help >&2; exit 1; }
[ -n "$HUB" ] || { show_help >&2; exit 1; }
[ -n "$F" ] && FREQ="$F"

mhp_test_cleanup_on_exit
mhp_run "run_heartbeat_generator_udp_user_plan.json" \
  "LOCAL_PORT=$LOCAL_PORT" "REMOTE_PORT=$REMOTE_PORT" "FREQ=$FREQ"
