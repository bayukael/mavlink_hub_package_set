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
# `px4_sitl` also starts the `px4-sitl` service, which runs PX4 and nothing else,
# in the same `up -d`: the two containers find each other through the socket PX4
# dials and the handover volume, not through compose ordering. QGroundControl
# then connects to PX4 on UDP 14550.
#
# `hitl` is the only mode that adds a second compose file,
# `docker-compose.hitl.yml`, and it adds it with `-f` for every compose command
# this script runs, so the host's USB serial device is mapped into that run and
# never into another mode. The device has to be plugged in beforehand: the setup
# does not support hotplug, and the pre-flight check below names it before
# compose starts anything.
#
# Usage: ./start-test.sh [--help]
#
# Environment (all optional):
#   PX4_HITL_GZ_OUTPUT     host report directory, must already exist
#                          (default: $HOME/px4-hitl-gz/reports)
#   PX4_HITL_GZ_TEST_MODE  bridge | agent | px4_sitl | hitl (default: agent)
#   PX4_HITL_GZ_SERVICE    gazebo | gazebo-headless | gazebo-gui-no-gpu |
#                          gazebo-headless-no-gpu
#                          (default: gazebo-headless-no-gpu)
#   PX4_HITL_GZ_CONFIG     config directory the run mounts (default: ./config)
#   PX4_HITL_GZ_DEVICE     hitl only: host serial device (default /dev/ttyACM0)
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
  PX4_HITL_GZ_TEST_MODE  bridge | agent | px4_sitl | hitl (default: agent)
  PX4_HITL_GZ_SERVICE    gazebo | gazebo-headless | gazebo-gui-no-gpu |
                         gazebo-headless-no-gpu
                         (default: gazebo-headless-no-gpu)
  PX4_HITL_GZ_CONFIG     config directory the run mounts; must supply the
                         selected mode's hub and plan files
                         (default: the kit's config/)
  PX4_HITL_GZ_DEVICE     hitl only: the host's serial device, mapped at the
                         same path inside the container
                         (default: /dev/ttyACM0)
  PX4_HITL_GZ_PACKAGE    optional local runtime package; passed through

`px4_sitl` also starts the px4-sitl service (PX4 SITL); QGroundControl connects
to PX4 on UDP 14550 and the hub's report is still the TUI. The first px4_sitl
run builds the PX4 image, which takes minutes.

`hitl` runs the packaged hub against the real autopilot on the USB serial device.
The device must be plugged in before the run; there is no hotplug support. It is
the only mode that adds docker-compose.hitl.yml, so the device mapping never
leaks into the other modes.

It runs `docker compose --profile '*' down` first, so it stops a previous run of
this project - including a px4_sitl run's PX4 container, which a plain `down`
would leave behind. Ctrl-C in the attached terminal ends the run and the script
returns the container's exit status. Ctrl-P Ctrl-Q detaches and leaves the run
alive.

Examples:
  ./start-test.sh
  PX4_HITL_GZ_OUTPUT=~/runs PX4_HITL_GZ_SERVICE=gazebo ./start-test.sh
  PX4_HITL_GZ_TEST_MODE=hitl PX4_HITL_GZ_SERVICE=gazebo ./start-test.sh
  PX4_HITL_GZ_TEST_MODE=hitl PX4_HITL_GZ_CONFIG=/path/to/my-config ./start-test.sh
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
  bridge|agent|px4_sitl|hitl) ;;
  *)
    printf '%s: PX4_HITL_GZ_TEST_MODE is %s; it must be one of: bridge agent px4_sitl hitl\n' \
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

# The config directory compose mounts. Resolved like the report directory, for
# the same reason: a relative value means the caller's directory, not this
# script's. Checked here because a missing bind source is silently created as an
# empty root-owned directory, which would turn a typo into a run with no config.
config=${PX4_HITL_GZ_CONFIG:-$here/config}
[ -d "$config" ] \
  || die "PX4_HITL_GZ_CONFIG is not a directory: $config"
config=$(CDPATH='' cd -- "$config" && pwd) \
  || die "cannot resolve PX4_HITL_GZ_CONFIG: $config"
# The hitl mode reads exactly these two; the other modes' files are their own
# checks' business, so only the selected mode's files are required here.
if [ "$mode" = hitl ]; then
  for file in hub-hitl.json user-plan-hitl.json; do
    [ -f "$config/$file" ] \
      || die "$config has no $file: the hitl mode's config directory must supply it (see README.md)"
  done
fi

# The device is the one thing the image cannot supply, and the setup has no
# hotplug. Docker does not create a missing node, so without this the run would
# fail in compose with a message about the override file; naming it here says
# what to plug in. The host path becomes the same path inside the container
# (docker-compose.hitl.yml), so the plan names it unchanged.
if [ "$mode" = hitl ]; then
  device=${PX4_HITL_GZ_DEVICE:-/dev/ttyACM0}
  [ -c "$device" ] \
    || die "no serial device at PX4_HITL_GZ_DEVICE ($device): plug the autopilot in before the run; this setup does not support hotplug"
fi

# The report path is absolute now, so a relative PX4_HITL_GZ_OUTPUT means the
# caller's directory, not this script's. Export the variables compose
# interpolates; PX4_HITL_GZ_SERVICE is only this script's argument.
export PX4_HITL_GZ_OUTPUT="$output"
export PX4_HITL_GZ_TEST_MODE="$mode"
export PX4_HITL_GZ_CONFIG="$config"

cd "$here"

# The device mapping is a second compose file, added for hitl only: a device on
# the shared service anchor would make bridge, agent and px4_sitl fail on a
# machine without a board. Every compose call below uses the same file set, so
# `up`, `ps` and `down` all describe the same run; `up` is the one that needs the
# device, but a manual command needs the same `-f` pair to match it (see
# README.md).
compose_files="-f docker-compose.yml"
[ "$mode" = hitl ] && compose_files="$compose_files -f docker-compose.hitl.yml"

printf '%s: mode %s, service %s, report directory %s\n' \
  "$0" "$mode" "$service" "$output"
if [ "$mode" = hitl ]; then
  printf '%s: serial device %s (mapped at the same path in the container)\n' \
    "$0" "${device:-/dev/ttyACM0}"
fi
printf '%s: config directory %s\n' "$0" "$config"
printf '%s: stopping any previous run of this project\n' "$0"
# `--profile '*'` is required, not decoration: compose v5 `down` without it only
# considers the default profile, so the px4-sitl service and its volume would
# survive a Ctrl-C'd previous px4_sitl run and the network would fail to remove.
# shellcheck disable=SC2086
docker compose --profile '*' $compose_files down

# The PX4 container belongs to px4_sitl only: it is named explicitly, so compose
# enables its profile for this command and never for another mode. Both start in
# one `up -d`; the check and PX4's entrypoint do the ordering themselves.
services=$service
[ "$mode" = px4_sitl ] && services="px4-sitl $service"

printf '%s: starting %s\n' "$0" "$services"
# shellcheck disable=SC2086
docker compose $compose_files up -d $services

# shellcheck disable=SC2086
id=$(docker compose $compose_files ps -q "$service")
[ -n "$id" ] \
  || die "the $service container is not running; check 'docker compose logs $service' (a missing display or GPU is the usual reason)"

if [ "$mode" = px4_sitl ]; then
  printf '%s: QGroundControl: connect to udp://127.0.0.1:14550; PX4 shows attitude but currently rejects arming - see "Known failure" in README.md. PX4 details are in the report\n' "$0"
fi
printf '%s: attaching; Ctrl-C ends the run, Ctrl-P Ctrl-Q detaches\n' "$0"
docker attach "$id" && status=0 || status=$?
if [ "$(docker inspect -f '{{.State.Running}}' "$id" 2>/dev/null || printf false)" = true ]; then
  printf '%s: detached; the run is still up (docker compose down stops it)\n' "$0"
  exit 0
fi
# The run is over. In px4_sitl the PX4 container is still up at this point: it
# stops PX4 itself when the check says the run ended, and this removes the
# stopped container - and any other of this project - so the next run starts
# from nothing.
printf '%s: stopping the remaining containers of this project\n' "$0"
# shellcheck disable=SC2086
docker compose --profile '*' $compose_files down
printf '%s: run ended (container status %s)\n' "$0" "$status"
exit "$status"
