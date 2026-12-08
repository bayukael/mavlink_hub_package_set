#!/usr/bin/env bash
#
# run_heartbeat_generator_and_presence_monitor_pty.sh — run one mavlink_hub
# instance with BOTH the heartbeat_generator and the presence_monitor agents over
# a pair of serial_byte_transport endpoints that LOOPS BACK through a socat PTY
# pair, in the FOREGROUND so the TUI is observable.
#
# socat provides a virtual PTY pair whose two ends are bridged to each other. The
# hub declares TWO serial endpoints, one per PTY end:
#   - pty_tx (device = PTY end A): the heartbeat_generator targets this endpoint;
#   - pty_rx (device = PTY end B): the presence_monitor listens on this endpoint.
# A HEARTBEAT written by the hub to pty_tx travels out PTY A, across the socat
# bridge, to PTY B, where the hub's pty_rx endpoint reads it as inbound traffic;
# the presence_monitor therefore counts the heartbeat_generator's messages and
# reports its SYS_ID 99 / its emission rate.
#
# User plan: resources/run_heartbeat_generator_and_presence_monitor_pty_user_plan.json

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=common.sh
source "$SCRIPT_DIR/common.sh"

BAUD="115200"
FREQ="1"

show_help() {
  cat <<EOF
Usage: run_heartbeat_generator_and_presence_monitor_pty.sh --prefix <dir> --hub <file> [options]
Runs mavlink_hub with heartbeat_generator AND presence_monitor agents over two
serial_byte_transport endpoints on a socat PTY pair (pty_tx <-> pty_rx), so
presence_monitor reports the heartbeat_generator's SYS_ID 99.
Foreground; observe the TUI, then Ctrl-C.
Options:
    --prefix <dir>   Install prefix of the comm-only bundle.
    --hub <file>     Path to the mavlink_hub executable.
    --baud <rate>    Baud rate (default $BAUD).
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
    --baud) BAUD="$2"; shift 2;;
    --freq) F="$2"; shift 2;;
    -h|--help) show_help; exit 0;;
    *) echo "Unknown option: $1" >&2; show_help >&2; exit 1;;
  esac
done
[ -n "$PREFIX" ] || { show_help >&2; exit 1; }
[ -n "$HUB" ] || { show_help >&2; exit 1; }
[ -n "$F" ] && FREQ="$F"

if ! command -v socat >/dev/null 2>&1; then
  echo "ERROR: 'socat' is required for this PTY scenario." >&2; exit 1
fi

mhp_teardown() { [ -n "${SOCAT_PID:-}" ] && kill "$SOCAT_PID" 2>/dev/null || true; wait 2>/dev/null || true; }
MHP_TEST_EXTRA_TEARDOWN=mhp_teardown
mhp_test_cleanup_on_exit
PTY_A="$MHP_TEST_TMPDIR/ptyA"; PTY_B="$MHP_TEST_TMPDIR/ptyB"
echo "== socat virtual PTY pair (bridged) =="
mhp_setup_pty "$PTY_A" "$PTY_B" || exit 1
echo "  * pty_tx (heartbeat target) -> $PTY_A"
echo "  * pty_rx (presence listen)  -> $PTY_B"

mhp_run "run_heartbeat_generator_and_presence_monitor_pty_user_plan.json" \
  "DEVICE_A=$PTY_A" "DEVICE_B=$PTY_B" "BAUD=$BAUD" "FREQ=$FREQ"
