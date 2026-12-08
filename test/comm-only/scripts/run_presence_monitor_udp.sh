#!/usr/bin/env bash
#
# run_presence_monitor_udp.sh — run one mavlink_hub instance with only the
# presence_monitor agent against a udp_byte_transport endpoint on localhost, in
# the FOREGROUND so the TUI is observable.
#
# Isolates the presence_monitor agent (with the udp transport). As the only
# agent it counts only bytes that arrive inbound (nothing here, since nothing
# sends), so its report stays empty/all-0 — useful to diagnose the agent and the
# expected report in isolation.
#
# User plan: resources/run_presence_monitor_udp_user_plan.json

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=common.sh
source "$SCRIPT_DIR/common.sh"

LOCAL_PORT="18550"
REMOTE_PORT="18551"

show_help() {
  cat <<EOF
Usage: run_presence_monitor_udp.sh --prefix <dir> --hub <file> [options]
Runs mavlink_hub with the presence_monitor agent on a udp_byte_transport
endpoint on localhost (foreground; observe the TUI, then Ctrl-C).
Options:
    --prefix <dir>       Install prefix of the comm-only bundle.
    --hub <file>         Path to the mavlink_hub executable.
    --local-port <p>     Local port to bind (default $LOCAL_PORT).
    --remote-port <p>    Remote localhost port to send to (default $REMOTE_PORT).
    -h, --help           Show this help.

$(usage_common)
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --prefix) PREFIX="$2"; shift 2;;
    --hub) HUB="$2"; shift 2;;
    --local-port) LOCAL_PORT="$2"; shift 2;;
    --remote-port) REMOTE_PORT="$2"; shift 2;;
    -h|--help) show_help; exit 0;;
    *) echo "Unknown option: $1" >&2; show_help >&2; exit 1;;
  esac
done
[ -n "$PREFIX" ] || { show_help >&2; exit 1; }
[ -n "$HUB" ] || { show_help >&2; exit 1; }

mhp_test_cleanup_on_exit
mhp_run "run_presence_monitor_udp_user_plan.json" \
  "LOCAL_PORT=$LOCAL_PORT" "REMOTE_PORT=$REMOTE_PORT"
