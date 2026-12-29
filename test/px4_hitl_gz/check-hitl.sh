#!/bin/sh
#
# hitl mode of the px4_hitl_gz test setup: runs the packaged hub with a gz_agent
# and a real PX4 autopilot on a USB serial link, so a human can read the live
# report in the TUI.
#
# It is the `px4_sitl` mode with the far end changed from a PX4 SITL process on a
# socat PTY to the board the tester plugged in: the same demo world, the same
# packaged hub and `gz_agent`, the same report directory, the same topic loggers
# and the same report template extended with the device and link facts. The HITL
# link is a serial endpoint on the host's USB device; there is no second
# container, no socat and no PTY, because PX4 runs on the board, and the run
# collects no PX4 evidence - the board is not the kit's to instrument.
#
# The setup assumes the device is plugged in before the run and does not support
# hotplug. The device is checked here, before the hub starts, so a missing or
# unopenable device is a named failure instead of a hub endpoint that silently
# retries; a device that disappears mid-run is recorded and not recovered.
#
# It starts and stops no Gazebo (the entrypoint owns it) and asserts no verdict.
# In particular it says nothing about the drone's behaviour: the hub's report is
# the evidence, and reading it is the tester's job. The exit status is 0 for a
# run that produced its evidence - including one ended by Ctrl-C - and non-zero
# only for a mechanical failure (no report directory, no package, no config or
# plan, no serial device, a bad argument).
#
# Usage: px4-hitl-gz-check-hitl [--help]

set -eu

out_dir=${PX4_HITL_GZ_REPORT_DIR:-}
pkg_root=${PX4_HITL_GZ_ROOT:-}
config=/px4_hitl_gz-config/hub-hitl.json

vehicle=x500_gimbal
world=default
sensors="/world/$world/model/$vehicle/link/base_link/sensor"
# The same six topics `agent` and `px4_sitl` log: the five the entrypoint waited
# for, plus the agent's own output, which the converter consumes.
topics="$sensors/imu_sensor/imu
$sensors/air_pressure_sensor/air_pressure
$sensors/magnetometer_sensor/magnetometer
$sensors/navsat_sensor/navsat
/model/$vehicle/pose"
raw_topic="/$vehicle/command/raw_actuators"
topic_wait_seconds=30

hub_status=0
hub_pid=
sample_pid=
log_pids=

usage() {
  cat <<'EOF'
Usage: px4-hitl-gz-check-hitl [--help]

Runs the hitl mode of the px4_hitl_gz test setup in the world the entrypoint
started. The real autopilot is on the USB serial device the plan names; the
plan's heartbeat agent identifies the hub as a MAVLink device (SYS_ID 203), the
packaged hub with a gz_agent turns the Gazebo sensors into HIL_SENSOR/HIL_GPS,
turns the autopilot's HIL_ACTUATOR_CONTROLS into Double_V, and the TUI reports
the four rates live.

  --help  print this message.

It writes into the run report named in PX4_HITL_GZ_REPORT_DIR and runs the hub
from PX4_HITL_GZ_ROOT. It starts and stops no Gazebo, and reads no
motor_speed/servo_<i> topic: that is the bridge mode's evidence.

What it writes: observations.txt (the template to fill in), device-link.txt (the
device, the link and the plan's own values), gz-topic-<name>.log for the five
agent topics and raw_actuators, and raw-actuators-sample.txt (one message).

The device must be plugged in before the run. There is no hotplug support: a
device that appears late or disappears mid-run is recorded, not waited for or
recovered, and the run fails only when it is absent at the start.

Exit status: 0 when the run produced its evidence, including a run ended by
Ctrl-C; non-zero only for a mechanical failure, never as a verdict on the
observations or on the drone.
EOF
}

die() {
  printf '%s: %s\n' "$0" "$*" >&2
  exit 1
}

# The hub reads the config and the plan as JSON with `//` comments, and jq is
# not in the image. Both files are the kit's own and each field this script needs
# is unique in its file, so a small text match is enough to read it - and a
# field that is missing returns empty, which the caller reports by name.
json_string() {
  awk -v key="\"$2\"" '
    index($0, key) {
      tail = substr($0, index($0, key) + length(key))
      if (match(tail, /^[[:space:]]*:[[:space:]]*"[^"]*"/)) {
        value = substr(tail, RSTART, RLENGTH)
        sub(/^[^"]*"/, "", value)
        sub(/"$/, "", value)
        print value
        exit
      }
    }' "$1"
}

# Stop what this script started, in reverse start order. The loggers and the
# sample are ordinary Gazebo CLI processes.
stop_background() {
  for pid in $sample_pid $log_pids; do
    [ -n "$pid" ] || continue
    kill -0 "$pid" 2>/dev/null || continue
    kill -TERM "$pid" 2>/dev/null || true
  done
  for pid in $sample_pid $log_pids; do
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

# The observations template. Same shape and same report fields as the `agent`
# and `px4_sitl` ones - this mode must not invent a second way of reading the
# report - plus the device and link facts, because the far end is now a board
# whose identity and serial link are what a failure would be attributed to.
# Deliberately short.
write_observations() {
  cat > "$out_dir/observations.txt" <<EOF
px4_hitl_gz hitl observations
=============================

The hub's report is live-only: the hub has no headless mode, so its report is not
captured to a file. Read it in the TUI while the run lasts and transcribe what
you see here. Everything else the run produced is beside this file.

Report format:  tx_gz|rx_gz|tx_mav|rx_mav

  tx_gz   actuator commands (Double_V) published to Gazebo, Hz
  rx_gz   Gazebo sensor messages received, Hz, in the order
          imu / baro / mag / pose / navsat
  tx_mav  HIL_SENSOR and HIL_GPS messages sent to the autopilot, Hz, in that
          order
  rx_mav  HIL_ACTUATOR_CONTROLS messages received from the autopilot, Hz

Each is an integer rate over a five-event window, refreshed every second.

The far end is the real autopilot on the serial device the plan names; read the
device facts before blaming the hub:

  device-link.txt    the device node, its permissions, the plan's device_path and
                     baud_rate, and the serial nodes the container can see

The plan also sends a HEARTBEAT on that link (MAVLink SYS_ID 203, 1 Hz), because
an autopilot may ignore HIL_SENSOR/HIL_GPS or never produce
HIL_ACTUATOR_CONTROLS until a MAVLink device has identified itself. Its agent is
named heartbeat in the hub's agent list.

This setup does not judge the drone. It records what the link and the hub do.
An open loop, an autopilot that does not arm, a rate that collapses and a device
that is not the intended one are observations to transcribe, not failures of
this run. The board's own HITL prerequisites (firmware with pwm_out_sim,
SYS_HITL set to 1, the HIL actuator function mapping) are outside this setup and
are recorded, not changed; without them no HIL_ACTUATOR_CONTROLS reaches the hub.
See the hitl mode in README.md.

elapsed  tx_gz  rx_gz (imu/baro/mag/pose/navsat)  tx_mav  rx_mav
-------  -----  -------------------------------  ------  ------
0:30
1:00
2:00
3:00
5:00
10:00

Device and link
---------------

Plan device_path:
Plan baud_rate:
Device node, owner and mode (from device-link.txt):
Serial nodes visible in the container:
First blocking observation, if any:

Additional findings
-------------------

EOF
}

# The device and the link, captured before the hub starts, so a failure can be
# attributed to the device instead of to the hub. It is evidence, not a check:
# the checks are the input tests above, which name what is missing.
write_device_facts() {
  {
    printf 'hub config: %s\n' "$config"
    printf 'startup plan: %s\n' "$plan_file"
    printf 'plan device_path: %s\n' "$device_path"
    printf 'plan baud_rate: %s\n' "$baud_rate"
    printf '\n'
    printf 'device node:\n'
    ls -l "$device_path" 2>&1 || true
    printf '\ndevice stat (type, mode, owner, group, major:minor):\n'
    stat -c '%F %a %U %G %t:%T' "$device_path" 2>&1 || true
    printf '\nresolved path inside the container: %s\n' \
      "$(readlink -f "$device_path" 2>/dev/null || printf unresolved)"
    printf '\nThe host device is mapped to the same path inside the container by\n'
    printf 'docker-compose.hitl.yml (PX4_HITL_GZ_DEVICE, default /dev/ttyACM0);\n'
    printf 'the container runs as root, so a root-owned node needs no extra group.\n'
    printf '\nserial nodes visible in this container:\n'
    ls -l /dev/ttyACM* /dev/ttyUSB* /dev/serial/by-id 2>&1 || true
  } > "$out_dir/device-link.txt" 2>&1 || true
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
  || die "PX4_HITL_GZ_REPORT_DIR is not set: this check writes into the run report the entrypoint creates; run it through the entrypoint (PX4_HITL_GZ_TEST_MODE=hitl)"
[ -d "$out_dir" ] || die "the output directory does not exist: $out_dir"
[ -n "$pkg_root" ] \
  || die "PX4_HITL_GZ_ROOT is not set: it names the runtime package the hub runs from (the entrypoint sets it)"
[ -x "$pkg_root/mavlink_hub" ] \
  || die "no hub launcher at $pkg_root/mavlink_hub: is there a complete runtime package at $pkg_root (set PX4_HITL_GZ_PACKAGE to a locally built one)?"
[ -f "$config" ] \
  || die "no test config at $config: is the config directory mounted at /px4_hitl_gz-config (PX4_HITL_GZ_CONFIG), and does it hold hub-hitl.json?"

# The plan is the only place the device is named, so it is read from the same
# hub config the hub will load: checking a hardcoded default would pass a run
# whose plan points somewhere else.
plan_file=$(json_string "$config" path_to_startup_user_plan)
[ -n "$plan_file" ] \
  || die "no path_to_startup_user_plan in $config: the hitl hub config must name its plan inside the /px4_hitl_gz-config mount"
[ -f "$plan_file" ] \
  || die "no startup plan at $plan_file: the config directory must supply user-plan-hitl.json (see README.md)"
device_path=$(json_string "$plan_file" device_path)
[ -n "$device_path" ] \
  || die "the plan $plan_file names no device_path: it must name the serial device inside the container (default /dev/ttyACM0)"
baud_rate=$(json_string "$plan_file" baud_rate)

# Plugged in before the run, always: the setup has no hotplug support, so a
# device that is absent now is a mechanical failure named here rather than a hub
# endpoint retrying against a node that does not exist.
[ -e "$device_path" ] \
  || die "no serial device at $device_path (the plan's device_path): plug the autopilot in before the run and map it with PX4_HITL_GZ_DEVICE; this setup does not support hotplug"
[ -c "$device_path" ] \
  || die "$device_path is not a character device: the plan's device_path must name the serial device, not a directory or a file"
if ! ( exec 3<>"$device_path" ) 2>/dev/null; then
  die "cannot open $device_path: check the device mapping in docker-compose.hitl.yml and the host's permissions on the device"
fi

# Everything before this point is a named failure; from here on the run starts,
# so the template exists even when the hub never comes up. It is written before
# the loggers and the hub, as in the other hub modes.
write_observations
write_device_facts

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

# --- the topic loggers -------------------------------------------------------
# The same loggers as `agent` and `px4_sitl`, for the same reason: they are the
# independent record beside the live TUI report. `stdbuf -oL` keeps the output
# line-buffered so a Ctrl-C does not lose the tail, and `gz topic -f` prints the
# period.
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

# One message of the agent's output, to show the values it publishes. It is only
# published once the hub runs and the autopilot sends actuator controls, so the
# bounded sample has to be listening before the hub starts; `timeout` is what
# bounds a run in which the autopilot never sends any.
timeout 300 gz topic -e -n 1 -t "$raw_topic" > "$out_dir/raw-actuators-sample.txt" 2>&1 &
sample_pid=$!

# --- the hub -----------------------------------------------------------------
trap on_exit EXIT
trap 'on_signal 0' INT
trap 'on_signal 0' TERM

printf '%s: starting %s/mavlink_hub --config %s (device %s, baud %s)\n' \
  "$0" "$pkg_root" "$config" "$device_path" "${baud_rate:-unset}"
# The launcher cd's to the package root, sets the loader path for the package's
# libraries and plugins, and execs the binary; the config is outside the package,
# so it is given by its absolute mounted path. The TUI owns this terminal from
# here on: every other process above writes to a file. It runs in the background
# only so that a signal sent to this script can be forwarded to it (see
# on_signal); `wait` keeps it in the foreground of the run.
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
