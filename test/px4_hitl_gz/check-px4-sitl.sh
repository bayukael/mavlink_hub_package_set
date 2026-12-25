#!/bin/sh
#
# px4_sitl mode of the px4_hitl_gz test setup: runs the packaged hub with a
# gz_agent and PX4 SITL as the autopilot, so a human can read the live report in
# the TUI and QGroundControl can arm the vehicle.
#
# It is the `agent` mode with the far end swapped: the same demo world, the same
# packaged hub and `gz_agent`, the same report directory, the same topic
# loggers and the same report template extended with the PX4 and link facts. The
# difference is the HITL link - a serial endpoint on the `socat` PTY instead of
# the UDP pair FakeAutopilot uses - plus PX4 SITL running on its MAVLink
# simulator path in the px4-sitl container.
#
# This script owns the link end to end: it starts the TCP listener that PX4
# dials, publishes the run's report directory to the px4-sitl container, waits
# for that container to connect and only then starts the hub. Start order is
# socat -> PX4 -> hub. Both the socket and the PTY link are removed on the way
# out, and the container is told the run ended, so a failed run cannot leave a
# live-looking link or a PX4 behind.
#
# It starts and stops no Gazebo (the entrypoint owns it) and asserts no verdict.
# The report is live-only, so the tester transcribes it; the judgement is the
# tester's. The exit status is 0 for a run that produced its evidence -
# including one ended by Ctrl-C - and non-zero only for a mechanical failure
# (no report directory, no package, no socat, a topic or a link that never
# appeared, a bad argument).
#
# Usage: px4-hitl-gz-check-px4-sitl [--help]

set -eu

out_dir=${PX4_HITL_GZ_REPORT_DIR:-}
pkg_root=${PX4_HITL_GZ_ROOT:-}
config=/px4_hitl_gz-config/hub-px4-sitl.json
shared=/px4-sitl-shared
pty_link=/tmp/px4sim
tcp_port=4560

vehicle=x500_gimbal
world=default
sensors="/world/$world/model/$vehicle/link/base_link/sensor"
# The same six topics `agent` logs: the five the entrypoint waited for, plus the
# agent's own output, which the converter consumes.
topics="$sensors/imu_sensor/imu
$sensors/air_pressure_sensor/air_pressure
$sensors/magnetometer_sensor/magnetometer
$sensors/navsat_sensor/navsat
/model/$vehicle/pose"
raw_topic="/$vehicle/command/raw_actuators"
topic_wait_seconds=30
# PX4 needs a few seconds of boot to reach its simulator link; its container was
# started at the same time as this one and waits for this socket first.
link_wait_seconds=180

hub_status=0
hub_pid=
socat_pid=
sample_pid=
log_pids=

usage() {
  cat <<'EOF'
Usage: px4-hitl-gz-check-px4-sitl [--help]

Runs the px4_sitl mode of the px4_hitl_gz test setup in the world the entrypoint
started. PX4 SITL dials a socat listener this script owns and speaks MAVLink over
the resulting PTY; the packaged hub with a gz_agent turns the Gazebo sensors into
HIL_SENSOR/HIL_GPS, turns PX4's HIL_ACTUATOR_CONTROLS into Double_V, and the TUI
reports the four rates live. QGroundControl reaches PX4 on UDP 14550, its own
GCS link, not through the hub.

  --help  print this message.

It writes into the run report named in PX4_HITL_GZ_REPORT_DIR and runs the hub
from PX4_HITL_GZ_ROOT. It starts and stops no Gazebo.

What it writes: observations.txt (the template to fill in), socat.log,
px4-link.txt (the PTY and the TCP socket it carried), gz-topic-<name>.log for
the five agent topics and raw_actuators, and raw-actuators-sample.txt (one
message). The px4-sitl container writes px4-version.txt, px4-console.log,
px4-params.txt and px4-exit.txt into the same directory.

Exit status: 0 when the run produced its evidence, including a run ended by
Ctrl-C; non-zero only for a mechanical failure, never as a verdict on the
observations.
EOF
}

die() {
  printf '%s: %s\n' "$0" "$*" >&2
  exit 1
}

# Stop what this script started, in reverse start order. socat exits when its
# one connection closes; the loggers and the sample are ordinary Gazebo CLI
# processes.
stop_background() {
  for pid in $sample_pid $socat_pid $log_pids; do
    [ -n "$pid" ] || continue
    kill -0 "$pid" 2>/dev/null || continue
    kill -TERM "$pid" 2>/dev/null || true
  done
  for pid in $sample_pid $socat_pid $log_pids; do
    [ -n "$pid" ] || continue
    wait "$pid" 2>/dev/null || true
  done
}

# The link is the run's, not the machine's: a leftover symlink or socket is what
# makes a later failed run look alive, so both go on every way out. `run-ended`
# tells the px4-sitl container to stop PX4 instead of leaving the host's MAVLink
# ports busy.
end_run() {
  printf '%s\n' "$1" > "$shared/run-ended" 2>/dev/null || true
  rm -f "$shared/report-dir" "$shared/px4-started" 2>/dev/null || true
  rm -f "$pty_link" 2>/dev/null || true
}

on_exit() {
  status=$?
  trap - EXIT INT TERM
  stop_background
  end_run "check exited"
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
# one - this mode must not invent a second way of reading the report - plus the
# PX4 facts, because the far end is now an autopilot whose identity, link and
# parameters are what a failure would be attributed to. Deliberately short.
write_observations() {
  cat > "$out_dir/observations.txt" <<EOF
px4_hitl_gz px4_sitl observations
=================================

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

Each is an integer rate over a five-event window, refreshed every second. A
closed loop looks like 250|250/250/250/250/250|250|non-zero (measured on the run
that added this mode: 248|250/249/250/250/250|246|248). rx_mav is PX4's own
rate, so it follows PX4 and not this plan's send_freq.

The far end is PX4 SITL, not FakeAutopilot. Its console is px4-console.log, its
parameters are px4-params.txt, its identity and commands are px4-version.txt.
Read the link facts before blaming the hub:

  socat.log          the TCP listener and the PTY it created
  px4-link.txt       the PTY, the socket state, and the PTY's slave device
  px4-console.log    PX4's boot, its "sending controls" and its shutdown
  px4-params.txt     a full parameter dump, taken once after boot

QGroundControl is PX4's own instrument: it connects to PX4 on UDP 14550, asks it
to arm, and shows attitude and heading. It is not part of the hub's data path
and its link never touches the PTY.

Known failure, measured when this mode was added: PX4's estimator never becomes
healthy, so arming is rejected (or auto-disarmed) even though the loop closes.
The cause is in the HIL_SENSOR the hub sends - time_usec is 0 whenever a send
period carried no new IMU sample - and PX4 sets its simulation clock from that
field. Read the mode's "Known failure" section in README.md. Two counts in
px4-console.log measure it: "setting initial absolute time to" (clock resets
after boot) and "timestamp error".

elapsed  tx_gz  rx_gz (imu/baro/mag/pose/navsat)  tx_mav  rx_mav  QGC (armed/attitude)
-------  -----  -------------------------------  ------  ------  ---------------------
0:30
1:00
2:00
3:00
5:00
10:00

PX4 and the link
----------------

PX4 tag/commit (from px4-version.txt):
airframe:
simulator link (host:port, TCP client):
PTY path and slave device:
QGC connect/arm result:
Clock resets after boot / timestamp errors (px4-console.log):
First blocking observation, if any:
Parameter changes made in QGC, if any:

Additional findings
-------------------

EOF
}

# Wait until PX4 has actually connected. `px4-started` alone says only that the
# container began; the connection is what makes the PTY exist, and the hub must
# not open the link before it does.
wait_for_px4_link() {
  hex_port=$(printf '%04X' "$tcp_port")
  waited=0
  while [ ! -e "$shared/px4-started" ]; do
    [ "$waited" -lt "$link_wait_seconds" ] \
      || die "the px4-sitl container never started (no marker in $shared): was the px4-sitl service started with this run? (start-test.sh does it for PX4_HITL_GZ_TEST_MODE=px4_sitl)"
    sleep 1
    waited=$((waited + 1))
  done

  waited=0
  while :; do
    if awk -v port="$hex_port" \
         '$2 ~ (":" port "$") && $4 == "01" { found = 1 } END { exit(found ? 0 : 1) }' \
         /proc/net/tcp /proc/net/tcp6 2>/dev/null; then
      break
    fi
    kill -0 "$socat_pid" 2>/dev/null \
      || die "socat exited before PX4 connected; see $out_dir/socat.log"
    [ "$waited" -lt "$link_wait_seconds" ] \
      || die "no connection on TCP $tcp_port after ${link_wait_seconds}s: PX4 is up but never dialled; see $out_dir/px4-console.log"
    sleep 1
    waited=$((waited + 1))
  done

  # socat creates the PTY when it accepts, so the link appears just after the
  # socket; bounded because the two are one step apart.
  waited=0
  while [ ! -e "$pty_link" ]; do
    [ "$waited" -lt 10 ] \
      || die "PX4 connected but socat created no PTY at $pty_link; see $out_dir/socat.log"
    sleep 1
    waited=$((waited + 1))
  done

  # What the link is, as evidence for R-05 (PTY artefacts): a reader has to be
  # able to tell a PTY problem from a hub, agent or PX4 problem.
  {
    printf 'socat: socat -d -d TCP-LISTEN:%s,reuseaddr PTY,raw,echo=0,link=%s\n' \
      "$tcp_port" "$pty_link"
    printf 'pty symlink: %s -> %s\n' "$pty_link" "$(readlink "$pty_link" 2>/dev/null || printf unresolved)"
    printf 'pty slave:\n'
    ls -l "$(readlink -f "$pty_link" 2>/dev/null)" 2>&1 || true
    printf 'socket on TCP %s (established):\n' "$tcp_port"
    awk -v port="$hex_port" '$2 ~ (":" port "$")' /proc/net/tcp /proc/net/tcp6 2>/dev/null \
      || true
    printf 'transports: the hub endpoint is SerialByteTransport on %s; 14550 is PX4'\''s QGC link\n' "$pty_link"
  } > "$out_dir/px4-link.txt" 2>&1 || true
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
  || die "PX4_HITL_GZ_REPORT_DIR is not set: this check writes into the run report the entrypoint creates; run it through the entrypoint (PX4_HITL_GZ_TEST_MODE=px4_sitl)"
[ -d "$out_dir" ] || die "the output directory does not exist: $out_dir"
[ -n "$pkg_root" ] \
  || die "PX4_HITL_GZ_ROOT is not set: it names the runtime package the hub runs from (the entrypoint sets it)"
[ -x "$pkg_root/mavlink_hub" ] \
  || die "no hub launcher at $pkg_root/mavlink_hub: is there a complete runtime package at $pkg_root (set PX4_HITL_GZ_PACKAGE to a locally built one)?"
[ -f "$config" ] || die "no test config at $config: is ./config mounted at /px4_hitl_gz-config?"
[ -d "$shared" ] \
  || die "no shared directory at $shared: the px4-sitl-shared volume is not mounted"
command -v socat >/dev/null 2>&1 \
  || die "no socat in the image: the px4_sitl mode needs it to turn the autopilot's TCP link into a PTY"

# From here on this script owns a listener, a PTY and marker files, so every way
# out has to clean them up - including an early failure, or the next run would
# find a live-looking link that nothing is behind.
trap on_exit EXIT
trap 'on_signal 0' INT
trap 'on_signal 0' TERM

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

# --- the link: socat and the PTY ---------------------------------------------
# Nothing from a previous run may survive: a stale symlink or marker is exactly
# what makes a broken run look alive.
rm -f "$pty_link" "$shared/report-dir" "$shared/px4-started" "$shared/run-ended" 2>/dev/null || true
printf '%s\n' "$out_dir" > "$shared/report-dir" \
  || die "cannot publish the report directory in $shared"

# PX4 is the TCP client, so the kit is the server. -d -d keeps socat's own log,
# which is the link's evidence; the PTY is raw and echo-free, so what the hub
# reads is what PX4 sent.
socat -d -d "TCP-LISTEN:$tcp_port,reuseaddr" "PTY,raw,echo=0,link=$pty_link" \
  > "$out_dir/socat.log" 2>&1 &
socat_pid=$!

wait_for_px4_link

# --- the topic loggers -------------------------------------------------------
# The same loggers as `agent`, for the same reason: they are the independent
# record beside the live TUI report. `stdbuf -oL` keeps the output line-buffered
# so a Ctrl-C does not lose the tail, and `gz topic -f` prints the period.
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

# One message of the agent's output, to show the values it publishes. PX4 sends
# zeros while disarmed, so the sample is for the armed part of the run; the
# bounded wait keeps a disarmed-only run from hanging on it.
timeout 300 gz topic -e -n 1 -t "$raw_topic" > "$out_dir/raw-actuators-sample.txt" 2>&1 &
sample_pid=$!

# --- the hub -----------------------------------------------------------------
# The launcher cd's to the package root, sets the loader path for the package's
# libraries and plugins, and execs the binary; the config is outside the package,
# so it is given by its absolute mounted path. The TUI owns this terminal from
# here on: every other process above writes to a file. It runs in the background
# only so that a signal sent to this script can be forwarded to it (see
# on_signal); `wait` keeps it in the foreground of the run.
printf '%s: starting %s/mavlink_hub --config %s\n' "$0" "$pkg_root" "$config"
"$pkg_root/mavlink_hub" --config "$config" &
hub_pid=$!
wait "$hub_pid" || hub_status=$?
hub_pid=

trap - EXIT INT TERM
stop_background
end_run "the hub check ended"

# A run ended by the tester is complete. The hub handles SIGINT itself and may
# report it as its exit status, so 130/143 are accepted alongside 0; anything
# else is the hub failing, which is mechanical.
case "$hub_status" in
  0|130|143) exit 0 ;;
  *) exit "$hub_status" ;;
esac
