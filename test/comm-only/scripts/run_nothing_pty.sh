#!/usr/bin/env bash
#
# run_nothing_pty.sh — run one mavlink_hub instance with NO mavlink_hub agent
# against a serial_byte_transport endpoint on a socat virtual PTY, in the
# FOREGROUND so the TUI is observable.
#
# No agent is started; this isolates the serial_byte_transport plugin (endpoint
# connect + plugin load) from the agents, so one can tell whether the transport
# alone is involved in any TUI sluggishness. The hub opens the serial endpoint on
# a socat PTY pair; nothing listens at the far end.
#
# User plan: resources/run_nothing_pty_user_plan.json

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=common.sh
source "$SCRIPT_DIR/common.sh"

BAUD="115200"

show_help() {
  cat <<EOF
Usage: run_nothing_pty.sh --prefix <dir> --hub <file> [--baud <rate>]

Runs mavlink_hub with NO agent on a serial_byte_transport endpoint backed by a
socat virtual PTY (foreground; observe the TUI, then Ctrl-C).
Options:
    --prefix <dir>   Install prefix of the comm-only bundle.
    --hub <file>     Path to the mavlink_hub executable.
    --baud <rate>    Baud rate (default $BAUD).
    -h, --help       Show this help.

$(usage_common)
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --prefix) PREFIX="$2"; shift 2;;
    --hub) HUB="$2"; shift 2;;
    --baud) BAUD="$2"; shift 2;;
    -h|--help) show_help; exit 0;;
    *) echo "Unknown option: $1" >&2; show_help >&2; exit 1;;
  esac
done
[ -n "$PREFIX" ] || { show_help >&2; exit 1; }
[ -n "$HUB" ] || { show_help >&2; exit 1; }

if ! command -v socat >/dev/null 2>&1; then
  echo "ERROR: 'socat' is required for this PTY scenario." >&2; exit 1
fi

mhp_teardown() { [ -n "${SOCAT_PID:-}" ] && kill "$SOCAT_PID" 2>/dev/null || true; wait 2>/dev/null || true; }
MHP_TEST_EXTRA_TEARDOWN=mhp_teardown
mhp_test_cleanup_on_exit
PTY_A="$MHP_TEST_TMPDIR/ptyA"; PTY_B="$MHP_TEST_TMPDIR/ptyB"
echo "== socat virtual PTY =="
mhp_setup_pty "$PTY_A" "$PTY_B" || exit 1
echo "  * hub serial endpoint -> $PTY_A"

mhp_run "run_nothing_pty_user_plan.json" "DEVICE=$PTY_A" "BAUD=$BAUD"
