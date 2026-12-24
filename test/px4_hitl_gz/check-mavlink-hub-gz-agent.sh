#!/bin/sh
#
# agent mode of the px4_hitl_gz test setup: runs the packaged hub with a
# gz_agent and FakeAutopilot, so a human can read the live report in the TUI.
#
# The entrypoint starts the world and waits for its topics; this script starts
# FakeAutopilot, starts one `gz topic -f` logger per observed topic, takes one
# bounded sample of the hub's actuator output, and then runs the hub in the
# foreground so its TUI owns the terminal. The run lasts until the tester stops
# it (Ctrl-C); there is no headless mode to stop at a fixed time.
#
# It starts and stops no Gazebo and asserts no verdict. What it produces is the
# evidence and the empty observations template: the report is live-only, so the
# tester transcribes it, and the judgement is the tester's. The exit status is 0
# for a run that produced its evidence - including one ended by Ctrl-C - and
# non-zero only for a mechanical failure (no report directory, no package, no
# FakeAutopilot, a topic that never appears, a bad argument).
#
# Start order is Gazebo (entrypoint) -> FakeAutopilot -> hub. The first seconds
# are a transient: a connected UDP socket can see ECONNREFUSED from the peer's
# absence until both ends are bound, so either side's counter may read 0 before
# the loop settles. That is recorded, not judged.
#
# Usage: px4-hitl-gz-check-mavlink-hub-gz-agent [--help]

set -eu

out_dir=${PX4_HITL_GZ_REPORT_DIR:-}
pkg_root=${PX4_HITL_GZ_ROOT:-}
config=/px4_hitl_gz-config/hub.json
fake_autopilot=/usr/local/bin/fake-autopilot

vehicle=x500_gimbal
world=default
sensors="/world/$world/model/$vehicle/link/base_link/sensor"
# The five topics the entrypoint waited for, plus the agent's output: the
# converter consumes it, but it is the agent's evidence here.
topics="$sensors/imu_sensor/imu
$sensors/air_pressure_sensor/air_pressure
$sensors/magnetometer_sensor/magnetometer
$sensors/navsat_sensor/navsat
/model/$vehicle/pose"
raw_topic="/$vehicle/command/raw_actuators"
topic_wait_seconds=30

# The hub is stopped by the tester, so a run that ends that way is complete, not
# broken. The hub runs in the background and `wait` sits in the foreground, so a
# forwarded signal can be handled here and passed on to the hub: a shell only runs
# a trap once its foreground command returns, and the hub is the run.
hub_status=0
hub_pid=
fake_pid=
sample_pid=
log_pids=

usage() {
  cat <<'EOF'
Usage: px4-hitl-gz-check-mavlink-hub-gz-agent [--help]

Runs the agent mode of the px4_hitl_gz test setup in the world the entrypoint
started. FakeAutopilot sends HIL_ACTUATOR_CONTROLS, the packaged hub with a
gz_agent turns the Gazebo sensors into HIL_SENSOR/HIL_GPS and the autopilot's
controls into Double_V, and the TUI reports the four rates live.

  --help  print this message.

It writes into the run report named in PX4_HITL_GZ_REPORT_DIR and runs the hub
from PX4_HITL_GZ_ROOT. It starts and stops no Gazebo, and reads no
motor_speed/servo_<i> topic: that is the bridge mode's evidence.

What it writes: observations.txt (the template to fill in), FakeAutopilot.log,
gz-topic-<name>.log for the five agent topics and raw_actuators, and
raw-actuators-sample.txt (one message).

Exit status: 0 when the run produced its evidence, including a run ended by
Ctrl-C; non-zero only for a mechanical failure, never as a verdict on the
observations.
EOF
}

die() {
  printf '%s: %s\n' "$0" "$*" >&2
  exit 1
}

# Stop what this script started, in reverse start order. The loggers and the
# sample are ordinary Gazebo CLI processes; FakeAutopilot traps SIGINT/SIGTERM
# and prints its totals on the way out.
stop_background() {
  for pid in $sample_pid $fake_pid $log_pids; do
    [ -n "$pid" ] || continue
    kill -0 "$pid" 2>/dev/null || continue
    kill -TERM "$pid" 2>/dev/null || true
  done
  for pid in $sample_pid $fake_pid $log_pids; do
    [ -n "$pid" ] || continue
    wait "$pid" 2>/dev/null || true
  done
}

on_exit() {
  status=$?
  trap - EXIT INT TERM
  stop_background
  exit "$status"
}

# A signal ends the run: the tester stopped it, which is a complete run, so the
# script still exits 0. The hub gets the TERM and a few seconds to shut its TUI
# down; the report does not depend on it finishing.
on_signal() {
  trap - INT TERM
  if [ -n "$hub_pid" ] && kill -0 "$hub_pid" 2>/dev/null; then
    kill -TERM "$hub_pid" 2>/dev/null || true
    waited=0
    while kill -0 "$hub_pid" 2>/dev/null && [ "$waited" -lt 5 ]; do
      sleep 1
      waited=$((waited + 1))
    done
    wait "$hub_pid" 2>/dev/null || true
    hub_pid=
  fi
  exit "$1"
}

missing_topics() {
  for topic in $topics; do
    grep -qxF "$topic" "$1" || printf '%s ' "$topic"
  done
}

# The observations template. It is written before the hub starts, so the file
# exists even if the run fails early, and it carries the report's format so the
# tester does not have to hold it in their head. Deliberately short: it will be
# refined after real use.
write_observations() {
  cat > "$out_dir/observations.txt" <<EOF
px4_hitl_gz agent observations
==============================

The hub's report is live-only: the hub has no headless mode, so its report is not
captured to a file. Read it in the TUI while the run lasts and transcribe what
you see here. Everything else the run produced is beside this file.

Report format:  tx_gz|rx_gz|tx_mav|rx_mav

  tx_gz   actuator commands (Double_V) published to Gazebo, Hz
  rx_gz   Gazebo sensor messages received, Hz, in the order
          imu / baro / mag / pose / navsat
  tx_mav  HIL_SENSOR messages sent to the autopilot, Hz (HIL_SENSOR only; the
          report has no HIL_GPS column)
  rx_mav  HIL_ACTUATOR_CONTROLS messages received from the autopilot, Hz

Each is an integer rate over a five-event window, refreshed every second. A
healthy run looks like ~50|250/250/250/250/250|250|~50.

FakeAutopilot prints one line per second in FakeAutopilot.log:

  rx HIL_SENSOR ~250.0 Hz  rx HIL_GPS ~250.0 Hz  tx HIL_ACTUATOR_CONTROLS ~50.0 Hz

Its "rx HIL_GPS" is the only direct HIL_GPS evidence in this setup: the hub's
report does not carry a HIL_GPS rate (MHS-35).

elapsed  tx_gz  rx_gz (imu/baro/mag/pose/navsat)  tx_mav  rx_mav  FakeAutopilot (S/G/A)
-------  -----  -------------------------------  ------  ------  -------------------
0:30
1:00
2:00
3:00
5:00

Additional findings
-------------------

EOF
}

# --- arguments ---------------------------------------------------------------
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) usage; exit 0 ;;
    *)
      printf '%s: unexpected argument: %s\n' "$0" "$1" >&2
      printf "Try '%s --help'.\n" "$0" >&2
      exit 2 ;;
  esac
done

# --- inputs ------------------------------------------------------------------
[ -n "$out_dir" ] \
  || die "PX4_HITL_GZ_REPORT_DIR is not set: this check writes into the run report the entrypoint creates; run it through the entrypoint (PX4_HITL_GZ_TEST_MODE=agent)"
[ -d "$out_dir" ] || die "the output directory does not exist: $out_dir"
[ -n "$pkg_root" ] \
  || die "PX4_HITL_GZ_ROOT is not set: it names the runtime package the hub runs from (the entrypoint sets it)"
[ -x "$pkg_root/mavlink_hub" ] \
  || die "no hub launcher at $pkg_root/mavlink_hub: is there a complete runtime package at $pkg_root (set PX4_HITL_GZ_PACKAGE to a locally built one)?"
[ -x "$fake_autopilot" ] \
  || die "no FakeAutopilot at $fake_autopilot: the image bakes it, so the image is incomplete"
[ -f "$config" ] || die "no test config at $config: is ./config mounted at /px4_hitl_gz-config?"

# --- the world ---------------------------------------------------------------
# The entrypoint already waited for these; this is the safety net that names a
# topic instead of starting a hub against a world that is not there.
waited=0
while :; do
  timeout 10 gz topic -l > "$out_dir/topics-available.txt" 2>/dev/null || true
  missing=$(missing_topics "$out_dir/topics-available.txt")
  [ -z "$missing" ] && break
  [ "$waited" -lt "$topic_wait_seconds" ] \
    || die "missing topic: $(printf '%s' "$missing" | sed 's/ $//') - the world did not publish it within ${topic_wait_seconds}s; see $out_dir/gazebo.log"
  sleep 1
  waited=$((waited + 1))
done

write_observations

# --- FakeAutopilot -----------------------------------------------------------
# 0.3 on channels 0..7 makes the agent's output carry a known non-zero value on
# every output the model consumes: 0..3 are the four motors and 4..6 the gimbal
# aux channels the model's pos_cmd_map reads, so the gimbal travels instead of
# standing at rest. 0.3 is also the joint controllers' cmd_max, so the joints
# reach their full commanded angle, and on the motors it is still below lift. It
# has no RUNPATH, so the package's lib/ comes from LD_LIBRARY_PATH - not from a
# build tree. The runtime package ships the transport plugins as
# `plugins/libpendarlab-*.so` with a versioned SONAME and no versioned file,
# while FakeAutopilot has a NEEDED on
# `libpendarlab-udp_byte_transport.so.1`; LD_LIBRARY_PATH alone cannot satisfy
# that name, so the transport is preloaded from the active package root - by
# SONAME, which is what the loader then reuses. Both streams go to the log: a
# loader or bind failure is evidence too.
LD_LIBRARY_PATH="$pkg_root/lib" \
LD_PRELOAD="$pkg_root/plugins/libpendarlab-udp_byte_transport.so" \
  "$fake_autopilot" --rate 50 --value 0.3 \
  --channel 0 --channel 1 --channel 2 --channel 3 \
  --channel 4 --channel 5 --channel 6 --channel 7 \
  > "$out_dir/FakeAutopilot.log" 2>&1 &
fake_pid=$!

# --- the topic loggers -------------------------------------------------------
# One process per topic, each writing its own file. `stdbuf -oL` keeps the output
# line-buffered so a Ctrl-C does not lose the tail of a log, and `gz topic -f`
# prints the inter-message period, not a rate.
start_logger() {
  stdbuf -oL gz topic -f -t "$2" > "$out_dir/gz-topic-$1.log" 2>&1 &
  log_pids="$log_pids $!"
}
start_logger imu "$sensors/imu_sensor/imu"
start_logger air_pressure "$sensors/air_pressure_sensor/air_pressure"
start_logger magnetometer "$sensors/magnetometer_sensor/magnetometer"
start_logger navsat "$sensors/navsat_sensor/navsat"
start_logger pose "/model/$vehicle/pose"
start_logger raw_actuators "$raw_topic"

# One message of the agent's output, to show the values it publishes. The hub
# publishes raw_actuators only once it runs, so the bounded sample has to be
# listening before the hub starts; `timeout` is what bounds it.
timeout 120 gz topic -e -n 1 -t "$raw_topic" > "$out_dir/raw-actuators-sample.txt" 2>&1 &
sample_pid=$!

# --- the hub -----------------------------------------------------------------
# The launcher cd's to the package root, sets the loader path for the package's
# libraries and plugins, and execs the binary; the config is outside the package,
# so it is given by its absolute mounted path. The TUI owns this terminal from
# here on: every other process above writes to a file. It runs in the background
# only so that a signal sent to this script can be forwarded to it (see
# on_signal); `wait` keeps it in the foreground of the run.
trap on_exit EXIT
trap 'on_signal 0' INT
trap 'on_signal 0' TERM

printf '%s: starting %s/mavlink_hub --config %s\n' "$0" "$pkg_root" "$config"
"$pkg_root/mavlink_hub" --config "$config" &
hub_pid=$!
wait "$hub_pid" || hub_status=$?
hub_pid=

trap - EXIT INT TERM
stop_background

# A run ended by the tester is complete. The hub handles SIGINT itself and may
# report it as its exit status, so 130/143 are accepted alongside 0; anything
# else is the hub failing, which is mechanical.
case "$hub_status" in
  0|130|143) exit 0 ;;
  *) exit "$hub_status" ;;
esac
