#!/bin/sh
#
# gz-env.sh — Gazebo environment of the px4_hitl_gz runtime package.
#
# SOURCE this file in the shell (or service, or container entrypoint) that starts
# Gazebo, before it starts:
#
#     source gz-env.sh
#
# It prepares the environment of that shell only, because Gazebo resolves its
# plugins and resources in its own process:
#
#     GZ_SIM_SYSTEM_PLUGIN_PATH  <- <package>/gz-plugins
#     GZ_SIM_RESOURCE_PATH       <- <package>/share/gazebo-resources/models
#
# The resource path is the models/ directory, not the tree above it: Gazebo
# resolves a `model://<name>` URI against each listed directory itself, so the
# demo model family (and any world's `model://` includes) only resolves when
# models/ is the entry.
#
# Both are prepended, so a directory a caller already exported is kept after the
# package's one. Nothing else is touched: GZ_PLUGIN_PATH, LD_LIBRARY_PATH and the
# hub's own environment are not this script's business, and mavlink_hub nor any
# of its agents reads the two variables set here.
#
# The package root is derived from this file's own location, so sourcing works
# from any working directory and after the package has been copied or moved. It
# also works in any start order: source it, start Gazebo, and start the hub
# whenever (or never), because the hub sees none of this.
#
# The search paths only make a plugin file name resolvable; nothing is loaded
# until a world's <plugin> element names it.
#
# Executing this file cannot export anything, so it says so and fails instead of
# pretending to set up the shell.

# Sourcing detection: when sourced, the shell's $0 stays the shell, while bash
# still names this file in BASH_SOURCE. Without bash, the shell's $0 is not this
# file's name either, and only an executed script has that.
if [ -n "${BASH_SOURCE:-}" ]; then
  self=$BASH_SOURCE
  if [ "$self" = "$0" ]; then
    printf '%s: source this file, do not execute it: . <package>/gz-env.sh\n' "$0" >&2
    exit 1
  fi
else
  case $0 in
    *gz-env.sh)
      printf '%s: source this file, do not execute it: . <package>/gz-env.sh\n' "$0" >&2
      exit 1
      ;;
    *)
      # Sourced from a shell that does not say which file is running; there is no
      # portable way to locate ourselves there, so ask for bash rather than
      # exporting a directory derived from a guessed path.
      printf '%s: source this file from bash so it can locate itself\n' "$0" >&2
      return 1 2>/dev/null
      exit 1
      ;;
  esac
  self=$0
fi

# Resolve the package root from this file's location. The command substitution
# runs the directory change in a subshell, so the caller's working directory is
# untouched.
ROOT=$(CDPATH= cd -- "$(dirname -- "$self")" && pwd -P)

# "${VAR:+:$VAR}" appends the caller's value only when it is set, which keeps it
# working under `set -u`.
export GZ_SIM_SYSTEM_PLUGIN_PATH="$ROOT/gz-plugins${GZ_SIM_SYSTEM_PLUGIN_PATH:+:$GZ_SIM_SYSTEM_PLUGIN_PATH}"
export GZ_SIM_RESOURCE_PATH="$ROOT/share/gazebo-resources/models${GZ_SIM_RESOURCE_PATH:+:$GZ_SIM_RESOURCE_PATH}"
