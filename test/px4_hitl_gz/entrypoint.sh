#!/bin/sh
#
# Entrypoint of the px4_hitl_gz Gazebo demo container: runs `gz sim -r` on the
# bundle's one demo world.
#
# The world is fixed. The resource tree is mounted at /gazebo-resources, the
# models are found through GZ_SIM_RESOURCE_PATH=/gazebo-resources/models, and
# the world is /gazebo-resources/worlds/default.sdf. There is deliberately no
# knob to run another world or another tree: this kit answers one question (does
# the demo world run) and an override would only imply it can run something
# else.
#
# The actuator converter is fixed the same way: the model names
# libpendarlab-gz_double_v_bridge.so, a built runtime package's gz-plugins/ is
# mounted at /gazebo-plugins, and GZ_SIM_SYSTEM_PLUGIN_PATH names that one
# directory. The library is not in the image, so a package has to be built
# before the converter can load; without the mount the world still runs and only
# the converter is missing.
#
# It only prepares Gazebo's environment and starts the server; it asserts
# nothing. A caller that wants to inspect the running simulation (the model
# check of the next task, for example) runs `gz topic`/`gz model` against the
# same container, or starts the container with a different command.
#
# Usage: px4-hitl-gz-entrypoint [--gui | --headless | --help]

set -eu

resources=/gazebo-resources
world_file="$resources/worlds/default.sdf"
plugins=/gazebo-plugins

# Gazebo resolves `model://<name>` against the listed directory itself, so this
# names the models directory, not the resource root.
GZ_SIM_RESOURCE_PATH="$resources/models"
export GZ_SIM_RESOURCE_PATH

# Gazebo's system-plugin loader reads this variable. It names exactly one
# directory, the mount target of the built package's gz-plugins/, and never a
# build tree or an install prefix.
GZ_SIM_SYSTEM_PLUGIN_PATH="$plugins"
export GZ_SIM_SYSTEM_PLUGIN_PATH

usage() {
  cat <<'EOF'
Usage: px4-hitl-gz-entrypoint [--gui | --headless | --help]

  --headless  server only, offscreen rendering (default). No display and no
              GUI; the four HIL sensors and the pose topic publish.
  --gui       start the GUI as well; needs DISPLAY and a reachable X server,
              and refuses to start when DISPLAY is unset.
  --help      print this message.

Environment:
  GZ_SIM_EXTRA_ARGS  extra `gz sim` arguments, word-split on purpose, e.g.
                     `GZ_SIM_EXTRA_ARGS="--iterations 100 --verbose 4"` for a
                     bounded run.

The world is fixed to /gazebo-resources/worlds/default.sdf, with
GZ_SIM_RESOURCE_PATH=/gazebo-resources/models. The actuator converter comes from
a built runtime package's gz-plugins/, mounted at /gazebo-plugins and named by
GZ_SIM_SYSTEM_PLUGIN_PATH; see README.md.
EOF
}

mode="headless"
while [ $# -gt 0 ]; do
  case "$1" in
    --gui) mode="gui"; shift ;;
    --headless) mode="headless"; shift ;;
    -h|--help) usage; exit 0 ;;
    *)
      printf '%s: unexpected argument: %s\n' "$0" "$1" >&2
      printf "Try '%s --help'.\n" "$0" >&2
      exit 2 ;;
  esac
done

if [ ! -f "$world_file" ]; then
  printf '%s: world file not found: %s\n' "$0" "$world_file" >&2
  exit 1
fi

# The converter arrives by mount, not in the image, so an empty mount is the
# ordinary "no runtime package built yet" case. It is a warning, not a refusal:
# the rest of the fixture is the resource tree's, and the model check reports the
# missing converted output itself.
if [ ! -f "$plugins/libpendarlab-gz_double_v_bridge.so" ]; then
  printf '%s: warning: %s has no libpendarlab-gz_double_v_bridge.so; the model converter will not load (mount a built runtime package gz-plugins/ there)\n' \
    "$0" "$plugins" >&2
fi

if [ "$mode" = "headless" ]; then
  # GZ_SIM_EXTRA_ARGS is deliberately word-split: it carries several arguments.
  # shellcheck disable=SC2086
  exec gz sim -r -s --headless-rendering "$world_file" ${GZ_SIM_EXTRA_ARGS:-}
fi
# The GUI runs inside the container against the host's X server, which fails
# deep inside Qt (with a stack trace that names no cause) when DISPLAY is unset
# or the socket/cookie are not mounted. Check the three inputs here instead, so
# the message says what to fix. Only the last two are fatal-if-missing in the
# shell's eyes; the socket and cookie are warnings, for exotic setups (TCP
# display, Xwayland wrapper, a cookie stored elsewhere).
if [ "$mode" = "gui" ]; then
  if [ -z "${DISPLAY:-}" ]; then
    printf '%s: --gui needs a display, but DISPLAY is not set.\n' "$0" >&2
    printf 'Set DISPLAY (and XAUTHORITY) on the host, or run a headless mode.\n' >&2
    printf 'See "How to run" and "GUI" in README.md.\n' >&2
    exit 2
  fi
  display_no=${DISPLAY%%.[0-9]*}
  display_no=${display_no##*:}
  if [ ! -S "/tmp/.X11-unix/X$display_no" ]; then
    printf '%s: warning: no X socket at /tmp/.X11-unix/X%s: is the X socket mounted?\n' \
      "$0" "$display_no" >&2
  fi
  if [ ! -f "${XAUTHORITY:-/root/.Xauthority}" ]; then
    printf '%s: warning: no X cookie at %s.\n' "$0" "${XAUTHORITY:-/root/.Xauthority}" >&2
    printf 'If Gazebo stops with "Authorization required", run on the host:\n' >&2
    printf '  xhost +SI:localuser:root\n' >&2
  fi
fi

# shellcheck disable=SC2086
exec gz sim -r "$world_file" ${GZ_SIM_EXTRA_ARGS:-}
