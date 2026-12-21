#!/bin/sh
#
# Entrypoint of the px4_hitl_gz Gazebo demo container: runs `gz sim -r` on the
# world mounted at $GZ_RESOURCES_ROOT (the repo's gazebo-resources tree).
#
# It only prepares Gazebo's environment and starts the server; it asserts
# nothing. A caller that wants to inspect the running simulation (the model
# check of the next task, for example) runs `gz topic`/`gz model` against the
# same container, or starts the container with a different command.
#
# Usage: px4-hitl-gz-entrypoint [--gui | --headless] [--world <name|path>]
#
#   --headless       server only, offscreen rendering (default). No display and
#                    no GUI; the four HIL sensors and the pose topic publish.
#   --gui            start the GUI as well; needs a display.
#   --world <name>   world to run: a name resolved under <resources>/worlds/
#                    (with or without the .sdf suffix), or a path to an .sdf.
#                    Defaults to $GZ_WORLD, then to `default`.
#
# Environment:
#   GZ_RESOURCES_ROOT  root of the mounted resource tree (default
#                      /gazebo-resources); the world lives under worlds/ and the
#                      models under models/.
#   GZ_SIM_RESOURCE_PATH  used as-is when set; otherwise set from
#                      $GZ_RESOURCES_ROOT/models, because Gazebo resolves
#                      `model://<name>` against the listed directory itself.
#   GZ_WORLD          default world when --world is not given.
#   GZ_SIM_EXTRA_ARGS extra `gz sim` arguments, word-split on purpose, e.g.
#                      `GZ_SIM_EXTRA_ARGS="--iterations 100 --verbose 4"`.

set -eu

resources=${GZ_RESOURCES_ROOT:-/gazebo-resources}
if [ -z "${GZ_SIM_RESOURCE_PATH:-}" ]; then
  GZ_SIM_RESOURCE_PATH="$resources/models"
  export GZ_SIM_RESOURCE_PATH
fi

# The Sensors system needs software OpenGL in a container without a GPU; this is
# a no-op on a machine that has one.
LIBGL_ALWAYS_SOFTWARE=${LIBGL_ALWAYS_SOFTWARE:-1}
export LIBGL_ALWAYS_SOFTWARE

mode="headless"
world=""
while [ $# -gt 0 ]; do
  case "$1" in
    --gui) mode="gui"; shift ;;
    --headless) mode="headless"; shift ;;
    --world)
      if [ $# -lt 2 ]; then
        printf '%s: --world requires an argument\n' "$0" >&2
        exit 2
      fi
      world=$2; shift 2 ;;
    --world=*) world=${1#--world=}; shift ;;
    -h|--help)
      sed -n '2,31p' "$0" | sed 's/^# \{0,1\}//'
      exit 0 ;;
    *)
      printf '%s: unexpected argument: %s\n' "$0" "$1" >&2
      printf "Try '%s --help'.\n" "$0" >&2
      exit 2 ;;
  esac
done

if [ -z "$world" ]; then
  world=${GZ_WORLD:-default}
fi
case "$world" in
  *.sdf|*/*) world_file=$world ;;
  *) world_file="$resources/worlds/$world.sdf" ;;
esac
if [ ! -f "$world_file" ]; then
  printf '%s: world file not found: %s\n' "$0" "$world_file" >&2
  exit 1
fi

if [ "$mode" = "headless" ]; then
  # GZ_SIM_EXTRA_ARGS is deliberately word-split: it carries several arguments.
  # shellcheck disable=SC2086
  exec gz sim -r -s --headless-rendering "$world_file" ${GZ_SIM_EXTRA_ARGS:-}
fi
# shellcheck disable=SC2086
exec gz sim -r "$world_file" ${GZ_SIM_EXTRA_ARGS:-}
