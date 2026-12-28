#!/bin/sh
#
# Entrypoint of the px4_hitl_gz test setup container: owns one run end to end.
#
# It validates the observation mode, creates the per-run report directory,
# selects the runtime package root, starts `gz sim -r` on the bundle's one demo
# world in the background, waits (bounded) for the world's five topics, runs the
# selected check script in the foreground, and stops Gazebo again. The scripts
# write the evidence; this script owns Gazebo's lifecycle, the report directory,
# the config copy and Gazebo's log, so nothing Gazebo prints can land in the
# hub's terminal.
#
# The world is fixed. The resource tree is mounted at /gazebo-resources, the
# models are found through GZ_SIM_RESOURCE_PATH=/gazebo-resources/models, and the
# world is /gazebo-resources/worlds/default.sdf. There is deliberately no knob to
# run another world or another tree: this setup answers one question (what does
# the packaged bundle do with the shipped demo) and an override would only imply
# it can run something else. The demo world and models always come from the
# mount, never from the package's own share/gazebo-resources copy: gz-env.sh is
# never sourced, because its resource path would put the package's models first
# and both modes would run a different SDF.
#
# The runtime package is the delivered artifact. The image bakes it at
# /px4_hitl_gz; a developer's locally built package is mounted beside it at
# /px4_hitl_gz-override, and PX4_HITL_GZ_PACKAGE selects which root the hub and
# the converter come from. The selection is the only thing that variable does:
# the same compose command runs either package.
#
# It asserts no verdict. A run exits non-zero only for a mechanical failure
# (unset or unknown mode, missing report mount, a world that never published its
# topics, a missing script, the script's own mechanical failures). Gazebo's
# allocator message on shutdown (environment risk R-03) is not one of them and
# never changes the exit status.
#
# Usage: px4-hitl-gz-entrypoint [--gui | --headless | --help]

set -eu

resources=/gazebo-resources
world_file="$resources/worlds/default.sdf"
config_dir=/px4_hitl_gz-config
output_dir=/px4_hitl_gz-report
baked_pkg=/px4_hitl_gz
override_pkg=/px4_hitl_gz-override
bridge_script=/usr/local/bin/px4-hitl-gz-check-gz-double-v-bridge
agent_script=/usr/local/bin/px4-hitl-gz-check-mavlink-hub-gz-agent
px4_sitl_script=/usr/local/bin/px4-hitl-gz-check-px4-sitl
hitl_script=/usr/local/bin/px4-hitl-gz-check-hitl

# The identity is fixed. The sensor topics are the ones mavlink_hub_gz_agent
# derives from world and vehicle, so they are part of the fixture's contract, and
# the entrypoint waits for exactly them before it dispatches into a world that is
# not up yet.
vehicle=x500_gimbal
world=default
sensors="/world/$world/model/$vehicle/link/base_link/sensor"
topics="$sensors/imu_sensor/imu
$sensors/air_pressure_sensor/air_pressure
$sensors/magnetometer_sensor/magnetometer
$sensors/navsat_sensor/navsat
/model/$vehicle/pose"
# Long enough for a slow first start, short enough to fail a dead world rather
# than look hung.
topic_wait_seconds=60

gz_pid=
script_pid=
report_dir=

usage() {
  cat <<'EOF'
Usage: px4-hitl-gz-entrypoint [--gui | --headless | --help]

  --headless  server only, offscreen rendering (default). No display and no
              GUI; the four HIL sensors and the pose topic publish.
  --gui       start the GUI as well; needs DISPLAY and a reachable X server,
              and refuses to start when DISPLAY is unset.
  --help      print this message.

Environment:
  PX4_HITL_GZ_TEST_MODE  required. What is observed:
                           bridge    the demo model and its actuator converter,
                                     through both actuator paths. Runs the
                                     checks, writes its evidence and exits.
                           agent     the packaged hub with a gz_agent, plus
                                     FakeAutopilot. Runs until Ctrl-C.
                           px4_sitl  the packaged hub with a gz_agent, plus PX4
                                     SITL over a socat PTY (started by the
                                     px4-sitl service). Runs until Ctrl-C.
                           hitl      the packaged hub with a gz_agent, plus the
                                     real autopilot on the host's USB serial
                                     device. Runs until Ctrl-C.
  PX4_HITL_GZ_PACKAGE    optional. A locally built px4_hitl_gz runtime package
                         to run instead of the one baked at /px4_hitl_gz. It is
                         mounted at /px4_hitl_gz-override.
  GZ_SIM_EXTRA_ARGS      extra `gz sim` arguments, word-split on purpose, e.g.
                         `GZ_SIM_EXTRA_ARGS="--verbose 4"`.

The world is fixed to /gazebo-resources/worlds/default.sdf, with
GZ_SIM_RESOURCE_PATH=/gazebo-resources/models. The runtime package supplies the
hub, its plugins and the actuator converter; its root is /px4_hitl_gz, or
/px4_hitl_gz-override when PX4_HITL_GZ_PACKAGE is set. Each run writes
<report-directory>/<timestamp>/ under the mounted /px4_hitl_gz-report. See
README.md.
EOF
}

die() {
  printf '%s: %s\n' "$0" "$*" >&2
  exit 1
}

# Stop Gazebo and everything it started. It runs in its own session (setsid
# below), so one signal to the process group takes the server and its children
# down; the wait reaps it. Gazebo's exit status is deliberately not inspected:
# its shutdown message on teardown is environment risk R-03, not a result of the
# run under test. Its teardown can also be slow or wedged, and it is not part of
# the run's evidence, so it is bounded: after a few seconds the group is forced
# down, which keeps a stopped run short enough to hand the report over before the
# container itself is killed.
stop_gazebo() {
  [ -n "$gz_pid" ] || return 0
  kill -0 "$gz_pid" 2>/dev/null || return 0
  if ! kill -TERM -- "-$gz_pid" 2>/dev/null; then
    kill -TERM "$gz_pid" 2>/dev/null || true
  fi
  waited=0
  while kill -0 "$gz_pid" 2>/dev/null && [ "$waited" -lt 5 ]; do
    sleep 1
    waited=$((waited + 1))
  done
  if kill -0 "$gz_pid" 2>/dev/null; then
    kill -KILL -- "-$gz_pid" 2>/dev/null || kill -KILL "$gz_pid" 2>/dev/null || true
  fi
  wait "$gz_pid" 2>/dev/null || true
}

# Stop the check script, if it is still running. A Ctrl-C reaches it directly
# (same terminal process group), but a `docker stop` only signals PID 1, so it
# has to be forwarded here.
stop_script() {
  [ -n "$script_pid" ] || return 0
  kill -0 "$script_pid" 2>/dev/null || return 0
  kill -TERM "$script_pid" 2>/dev/null || true
  wait "$script_pid" 2>/dev/null || true
}

# Hand the report to the owner of the mounted directory, so a run made as root
# does not leave root-owned files on the host. The mount's owner is the host user
# who created the directory; the entrypoint is root and can chown to it. When
# that is not possible (a non-root container, or a chown the filesystem refuses),
# the files stay owned by the container user - and the run says so.
hand_over_report() {
  [ -n "$report_dir" ] || return 0
  [ -d "$report_dir" ] || return 0
  [ "$(id -u)" = 0 ] || return 0
  owner=$(stat -c '%u:%g' "$output_dir" 2>/dev/null || true)
  [ -n "$owner" ] || return 0
  [ "$owner" = "0:0" ] && return 0
  chown -R "$owner" "$report_dir" 2>/dev/null \
    || printf '%s: warning: the report stays owned by root; could not hand %s to %s\n' \
      "$0" "$report_dir" "$owner" >&2
}

on_exit() {
  status=$?
  trap - EXIT INT TERM
  stop_gazebo
  hand_over_report
  exit "$status"
}
trap on_exit EXIT
trap 'stop_script; exit 130' INT
trap 'stop_script; exit 143' TERM

# Print the topics in the expected list that `gz topic -l` does not list, so a
# failure names the one to look at.
missing_topics() {
  for topic in $topics; do
    grep -qxF "$topic" "$1" || printf '%s ' "$topic"
  done
}

# --- arguments ---------------------------------------------------------------
gui=no
while [ $# -gt 0 ]; do
  case "$1" in
    --gui) gui=yes; shift ;;
    --headless) gui=no; shift ;;
    -h|--help) usage; exit 0 ;;
    *)
      printf '%s: unexpected argument: %s\n' "$0" "$1" >&2
      printf "Try '%s --help'.\n" "$0" >&2
      exit 2 ;;
  esac
done

# --- the observation mode ----------------------------------------------------
# Validated before anything is created or started: an unset or unknown mode must
# not leave a half-made report directory, and must not start a world.
mode=${PX4_HITL_GZ_TEST_MODE:-}
case "$mode" in
  bridge|agent|px4_sitl|hitl) ;;
  *)
    printf '%s: PX4_HITL_GZ_TEST_MODE is %s; it must be one of: bridge agent px4_sitl hitl\n' \
      "$0" "${mode:-unset}" >&2
    printf '  bridge    the demo model and its actuator converter only; runs and exits\n' >&2
    printf '  agent     the packaged hub with a gz_agent, plus FakeAutopilot; runs until Ctrl-C\n' >&2
    printf '  px4_sitl  the packaged hub with a gz_agent, plus PX4 SITL over a socat PTY; runs until Ctrl-C\n' >&2
    printf '  hitl      the packaged hub with a gz_agent, plus the real autopilot on USB serial; runs until Ctrl-C\n' >&2
    printf 'See "How to run" in README.md.\n' >&2
    exit 2 ;;
esac

if [ ! -f "$world_file" ]; then
  die "world file not found: $world_file"
fi

# --- the report directory ----------------------------------------------------
# `${PX4_HITL_GZ_OUTPUT}/<timestamp>/`, one per run. A missing or unwritable mount
# is a mechanical failure named here rather than a run that writes nowhere.
if [ ! -d "$output_dir" ]; then
  die "the report directory is not mounted at $output_dir (set PX4_HITL_GZ_OUTPUT to an existing host directory)"
fi
report_dir="$output_dir/$(date -u +%Y-%m-%dT%H-%M-%S)"
if ! mkdir "$report_dir" 2>/dev/null; then
  die "cannot create the report directory $report_dir (is the mount writable, or was a run started in the same second?)"
fi
export PX4_HITL_GZ_REPORT_DIR="$report_dir"

# The configuration travels with the evidence: the copy is the configuration the
# run actually used, including the plan, whichever package the run loaded.
mkdir "$report_dir/config" || die "cannot create $report_dir/config"
cp -a "$config_dir/." "$report_dir/config/" \
  || die "cannot copy the mounted config from $config_dir into $report_dir/config"

# The resolved version is part of every run's record, so a behaviour change can
# be attributed to a Gazebo change later.
gz sim --versions > "$report_dir/gazebo-version.txt" 2>&1 || true

# --- the runtime package -----------------------------------------------------
# The image bakes the package at /px4_hitl_gz. A set PX4_HITL_GZ_PACKAGE means
# the developer's package was mounted at the fixed override target, and that is
# the root this run uses; the baked copy stays visible beside it.
if [ -n "${PX4_HITL_GZ_PACKAGE:-}" ]; then
  pkg_root=$override_pkg
else
  pkg_root=$baked_pkg
fi
export PX4_HITL_GZ_ROOT="$pkg_root"

# Gazebo resolves the demo's includes against the listed models directory itself,
# and loads system plugins from exactly one directory. Both are fixed, and both
# come from the run's package root: the converter is the package's artifact.
GZ_SIM_RESOURCE_PATH="$resources/models"
GZ_SIM_SYSTEM_PLUGIN_PATH="$pkg_root/gz-plugins"
export GZ_SIM_RESOURCE_PATH GZ_SIM_SYSTEM_PLUGIN_PATH

printf '%s: mode %s, runtime package root %s\n' "$0" "$mode" "$pkg_root"
printf '%s: report directory %s\n' "$0" "$report_dir"

if [ ! -f "$pkg_root/gz-plugins/libpendarlab-gz_double_v_bridge.so" ]; then
  printf '%s: warning: %s has no gz-plugins/libpendarlab-gz_double_v_bridge.so; the model'\''s converter will not load (use a package that ships it)\n' \
    "$0" "$pkg_root" >&2
fi

# --- Gazebo ------------------------------------------------------------------
# The GUI needs the host's X server and fails deep inside Qt when DISPLAY is
# unset or the socket and cookie are not mounted, so check the inputs here and say
# what to fix.
if [ "$gui" = yes ]; then
  if [ -z "${DISPLAY:-}" ]; then
    printf '%s: --gui needs a display, but DISPLAY is not set.\n' "$0" >&2
    printf 'Set DISPLAY (and XAUTHORITY) on the host, or run a headless mode.\n' >&2
    printf 'See "GUI" in README.md.\n' >&2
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
  render_args=
else
  render_args="-s --headless-rendering"
fi

# Gazebo owns no evidence and no verdict, but it does own its own log: both
# streams go to the report so nothing it prints can land in the hub's terminal,
# which the agent mode needs for its TUI. setsid gives it its own session, so the
# teardown can stop the whole tree with one signal.
# shellcheck disable=SC2086
setsid gz sim -r $render_args "$world_file" ${GZ_SIM_EXTRA_ARGS:-} \
  > "$report_dir/gazebo.log" 2>&1 &
gz_pid=$!

# Wait for the five topics of a world that is up. This is the difference between
# "the world is slow" and "the world will never come": a missing topic names
# itself instead of turning into five script-level timeouts.
waited=0
while :; do
  timeout 10 gz topic -l > "$report_dir/topics-available.txt" 2>/dev/null || true
  missing=$(missing_topics "$report_dir/topics-available.txt")
  [ -z "$missing" ] && break
  kill -0 "$gz_pid" 2>/dev/null \
    || die "Gazebo exited before the world's topics appeared (missing: $(printf '%s' "$missing" | sed 's/ $//')); see $report_dir/gazebo.log"
  [ "$waited" -lt "$topic_wait_seconds" ] \
    || die "missing topic: $(printf '%s' "$missing" | sed 's/ $//') - the world did not publish it within ${topic_wait_seconds}s; see $report_dir/gazebo.log"
  sleep 1
  waited=$((waited + 1))
done
printf '%s: world %s is up; the five topics publish\n' "$0" "$world"

# --- the selected check ------------------------------------------------------
# Not `exec`: this script has to stop Gazebo after the check returns. The exit
# status is the check's - 0 when it produced its evidence, non-zero only on a
# mechanical failure - so an interrupt or a stop is never turned into a verdict.
script=$bridge_script
[ "$mode" = agent ] && script=$agent_script
[ "$mode" = px4_sitl ] && script=$px4_sitl_script
[ "$mode" = hitl ] && script=$hitl_script
[ -f "$script" ] || die "the $mode check is not mounted at $script"

script_pid_status=0
"$script" &
script_pid=$!
wait "$script_pid" || script_pid_status=$?
script_pid=
exit "$script_pid_status"
