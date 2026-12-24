#!/bin/sh
#
# Start one px4_hitl_gz test run and attach to it, in one step.
#
# The agent TUI needs a terminal of the right size whose input reaches the hub,
# and Docker Compose's `up` does not provide that (with compose v5.8.1 the
# container's pty stays 0x0, the log stream is prefixed and stdin is not
# forwarded). This starter therefore starts the chosen service detached and
# attaches to its container immediately with plain `docker attach`, which sizes
# the terminal from this one, forwards window resizes and input, and streams the
# frame without a compose prefix.
#
# Attaching immediately also matters to the mouse: the hub enables mouse
# reporting once, when it starts, so the terminal has to be attached before
# that. Ctrl-C in the attached terminal ends the run; Ctrl-P Ctrl-Q detaches and
# leaves it alive.
#
# It only starts a run. The authoritative mode check, the report directory,
# Gazebo and the selected check stay in the entrypoint and the check scripts;
# this script checks the mode and service early only so a typo fails before
# compose starts anything. `bridge` works too: the attach streams the run and
# returns when it exits.
#
# Usage: ./start-test.sh [--help]
#
# Environment (all optional):
#   PX4_HITL_GZ_OUTPUT     host report directory, must already exist
#                          (default: $HOME/px4-hitl-gz/reports)
#   PX4_HITL_GZ_TEST_MODE  bridge | agent (default: agent)
#   PX4_HITL_GZ_SERVICE    gazebo | gazebo-headless | gazebo-gui-no-gpu |
#                          gazebo-headless-no-gpu
#                          (default: gazebo-headless-no-gpu)
#   PX4_HITL_GZ_PACKAGE    optional local runtime package; passed through
#
# Examples:
#   ./start-test.sh
#   PX4_HITL_GZ_OUTPUT=~/runs \
#     PX4_HITL_GZ_TEST_MODE=bridge \
#     PX4_HITL_GZ_SERVICE=gazebo-headless \
#     ./start-test.sh

set -eu

here=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)

usage() {
  cat <<'EOF'
Usage: ./start-test.sh [--help]

Starts one px4_hitl_gz run in the service named by PX4_HITL_GZ_SERVICE and
attaches to its container, so the agent TUI has a terminal of the right size
with working keyboard and mouse.

  --help  print this message.

Environment (all optional):
  PX4_HITL_GZ_OUTPUT     host report directory; must already exist
                         (default: $HOME/px4-hitl-gz/reports)
  PX4_HITL_GZ_TEST_MODE  bridge | agent (default: agent)
  PX4_HITL_GZ_SERVICE    gazebo | gazebo-headless | gazebo-gui-no-gpu |
                         gazebo-headless-no-gpu
                         (default: gazebo-headless-no-gpu)
  PX4_HITL_GZ_PACKAGE    optional local runtime package; passed through

It runs `docker compose down` first, so it stops a previous run of this project.
Ctrl-C in the attached terminal ends the run and the script returns the
container's exit status. Ctrl-P Ctrl-Q detaches and leaves the run alive.

Examples:
  ./start-test.sh
  PX4_HITL_GZ_OUTPUT=~/runs PX4_HITL_GZ_SERVICE=gazebo ./start-test.sh
EOF
}

die() {
  printf '%s: %s\n' "$0" "$*" >&2
  exit 1
}

while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) usage; exit 0 ;;
    *)
      printf '%s: unexpected argument: %s\n' "$0" "$1" >&2
      printf "Try '%s --help'.\n" "$0" >&2
      exit 2 ;;
  esac
done

output=${PX4_HITL_GZ_OUTPUT:-}
if [ -z "$output" ]; then
  [ -n "${HOME:-}" ] || die "PX4_HITL_GZ_OUTPUT is unset and HOME is not set; name a report directory"
  output=$HOME/px4-hitl-gz/reports
fi
mode=${PX4_HITL_GZ_TEST_MODE:-agent}
service=${PX4_HITL_GZ_SERVICE:-gazebo-headless-no-gpu}

case "$mode" in
  bridge|agent) ;;
  *)
    printf '%s: PX4_HITL_GZ_TEST_MODE is %s; it must be one of: bridge agent\n' \
      "$0" "${mode:-unset}" >&2
    exit 2 ;;
esac
case "$service" in
  gazebo|gazebo-headless|gazebo-gui-no-gpu|gazebo-headless-no-gpu) ;;
  *)
    printf '%s: PX4_HITL_GZ_SERVICE is %s; it must be one of:\n' "$0" "$service" >&2
    printf '  gazebo  gazebo-headless  gazebo-gui-no-gpu  gazebo-headless-no-gpu\n' >&2
    exit 2 ;;
esac

[ -d "$output" ] \
  || die "PX4_HITL_GZ_OUTPUT does not exist: $output (create it first: mkdir -p '$output')"
output=$(CDPATH='' cd -- "$output" && pwd) \
  || die "cannot resolve PX4_HITL_GZ_OUTPUT: $output"

# The report path is absolute now, so a relative PX4_HITL_GZ_OUTPUT means the
# caller's directory, not this script's. Export the two variables compose
# interpolates; PX4_HITL_GZ_SERVICE is only this script's argument.
export PX4_HITL_GZ_OUTPUT="$output"
export PX4_HITL_GZ_TEST_MODE="$mode"

cd "$here"

printf '%s: mode %s, service %s, report directory %s\n' \
  "$0" "$mode" "$service" "$output"
printf '%s: stopping any previous run of this project\n' "$0"
docker compose down

printf '%s: starting %s\n' "$0" "$service"
docker compose up -d "$service"

id=$(docker compose ps -q "$service")
[ -n "$id" ] \
  || die "the $service container is not running; check 'docker compose logs $service' (a missing display or GPU is the usual reason)"

printf '%s: attaching; Ctrl-C ends the run, Ctrl-P Ctrl-Q detaches\n' "$0"
docker attach "$id" && status=0 || status=$?
if [ "$(docker inspect -f '{{.State.Running}}' "$id" 2>/dev/null || printf false)" = true ]; then
  printf '%s: detached; the run is still up (docker compose down stops it)\n' "$0"
  exit 0
fi
printf '%s: run ended (container status %s)\n' "$0" "$status"
exit "$status"
