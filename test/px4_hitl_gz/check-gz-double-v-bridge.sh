#!/bin/sh
#
# bridge mode of the px4_hitl_gz test setup: observes the demo model and its
# actuator converter on their own, before mavlink_hub is involved.
#
# The entrypoint starts the world, waits for its topics and owns Gazebo's
# lifecycle; this script only attaches to that running world. It commands the
# model's actuator inputs so the rotors turn and the gimbal joints move, and
# captures each HIL topic's publish rate into its own file. Both ways into the
# model are exercised, one at a time: the direct path (gz.msgs.Actuators on
# command/motor_speed plus gz.msgs.Double on servo_<i>) and the converted path
# (gz.msgs.Double_V on command/raw_actuators, which the model's
# gz_double_v_bridge turns into those same two commands). It starts and stops no
# Gazebo, and asserts no verdict: the rates and the two motion reports are
# printed and written out for a human to judge against the O-01 and O-02
# observations of the test path.
#
# The identity is fixed on purpose: one world (`default`), one vehicle
# (`x500_gimbal`), and one output directory - the run report the entrypoint
# creates and names in PX4_HITL_GZ_REPORT_DIR. The kit ships one demo, and a knob
# would only imply it can run something else.
#
# Usage: px4-hitl-gz-check-gz-double-v-bridge [--help]

set -eu

out_dir=${PX4_HITL_GZ_REPORT_DIR:-}

vehicle=x500_gimbal
world=default
# The sensors hang off base_link, and the names are the ones
# mavlink_hub_gz_agent derives, so they are part of the fixture's contract.
sensors="/world/$world/model/$vehicle/link/base_link/sensor"
pose_info="/world/$world/pose/info"
motor_topic="/$vehicle/command/motor_speed"
# The agent's output and the converter's input: the model SDF maps
# command/raw_actuators to command/motor_speed plus servo_<i>.
raw_topic="/$vehicle/command/raw_actuators"

# The four sensors' 250 Hz is the SDF `update_rate` in
# models/x500_base/model.sdf: it is the single source of truth for the expected
# rate and the check does not re-derive it. The tolerance is the test path's
# +/-20% for a sustained rate; jitter and the start-up transient are recorded
# deviations, not failures.
expected_rate=250
tolerance_pct=20

capture_seconds=5      # per topic; a few seconds at 250 Hz is a stable rate
settle_seconds=5       # discard the world's and the subscriber's start-up transient
observe_seconds=2      # let the rotors spin up and the joints travel
topic_wait_seconds=30  # bounded wait for the topics of a starting world
# A world that is not there at all is told apart from one that is still loading:
# an empty topic list repeated this many times means no server is reachable, so
# the check can fail at once instead of waiting out the topic timeout.
no_world_polls=10
# 100 spins the rotors without lifting the model. 900, the value in the manual
# check the kit grew out of, lifts it; a fixture check wants a spin-level
# command, and "it stayed on the ground" is correct here, not a failure.
motor_command=100
# 0.4 rad is plainly visible travel on all three gimbal joints.
gimbal_command=0.4
# The converted path's input has the shape the agent sends: one value per
# HIL_ACTUATOR_CONTROLS output, the four motors on channels 0..3 and the aux
# outputs after them. 0.1 on the motor channels is the direct path's 100 after the
# model's scale 1000, so the two motion reports are comparable and the model still
# does not lift. The gimbal aux channels are not scaled - the model's scale list
# covers the motors only, which leaves them at the converter's 1.0 fallback - so
# the direct path's 0.4 there is the joint target both paths then clamp alike.
converted_command=0.1

usage() {
  cat <<'EOF'
Usage: px4-hitl-gz-check-gz-double-v-bridge [--help]

Checks the demo model of the world the entrypoint started: commands the four
rotors and the three gimbal joints through both actuator paths, captures the pose
around each of them, and captures each of the five HIL topics' publish rate.

  --help  print this message.

It attaches to the running world; it does not start or stop Gazebo. The entrypoint
runs it for PX4_HITL_GZ_TEST_MODE=bridge, and it writes into the run report it
names in PX4_HITL_GZ_REPORT_DIR.

Two paths into the model, one at a time, because both write
/x500_gimbal/command/motor_speed (the direct path's input and the converter's
output):
  direct     gz.msgs.Actuators 100 on command/motor_speed and gz.msgs.Double 0.4
             on /model/x500_gimbal/servo_{0,1,2};
  converted  gz.msgs.Double_V on command/raw_actuators - 0.1 on the four motor
             channels and 0.4 on the three gimbal aux channels - which the
             model's gz_double_v_bridge converts to Actuators 100 and to the
             servo values, so the rotors turn and the joints travel through that
             path as well. The joints read the aux channels (pos_cmd_map 4 5 6)
             and are not scaled, so they land on the direct path's target. The
             converter is the runtime package's gz-plugins/, found under
             PX4_HITL_GZ_ROOT, so that package has to exist before this path can
             work.

Everything is fixed: world `default`, vehicle `x500_gimbal`, and the output
directory PX4_HITL_GZ_REPORT_DIR (the run's report, created by the entrypoint).
100 spins the rotors without lifting the model; 0.4 travels the gimbal joints.
Each sensor rate is compared with the SDF `update_rate` (250 Hz) within +/-20%;
the pose topic has no `update_rate` and is only recorded.

Exit status: 0 when the run produced its evidence, even if a rate is outside
tolerance; non-zero for a mechanical failure (no running world, a required
topic or link that never appears, a rejected publish, no Actuators on
command/motor_speed after the Double_V publish, an unwritable output directory,
a bad argument). Pass or fail is the reader's call, not the check's.
EOF
}

die() {
  printf '%s: %s\n' "$0" "$*" >&2
  exit 1
}

# Echo a line to the console and to summary.txt, so the copied directory reads
# as the run record without a console log.
say() {
  printf '%s\n' "$*"
  printf '%s\n' "$*" >> "$out_dir/summary.txt"
}

# Print one entity's block (`name`, `position`, `orientation`) from a
# `/world/<world>/pose/info` dump; the blocks are separated by `pose {`.
pose_block() {
  awk -v want="$2" '
    $0 ~ "^  name: \"" want "\"$" { capture = 1 }
    capture && /^pose \{/ { exit }
    capture { print }
  ' "$1"
}

# Print a block's values as a flat `x, y, z` (or `x, y, z, w`) list, so the
# before and after captures can be compared as strings.
pose_field() {
  pose_block "$1" "$2" | awk -v field="$3" '
    $0 == "  " field " {" { inside = 1; next }
    inside && $0 == "  }" { exit }
    inside {
      line = $0
      gsub(/[ \t]+/, "", line)
      if (split(line, parts, ":") == 2)
        values = values (values == "" ? "" : ", ") parts[2]
    }
    END { print values }
  '
}

# Median of the per-window average rates. The first window is dropped: a fresh
# subscriber's first interval is measured from subscription time, so it always
# reads fast. The median then discards the odd stalled window that Gazebo's
# scheduler produces - the criterion is the sustained rate, not every interval.
median_rate() {
  awk '/^average rate:/ && $3 ~ /^[0-9]/ { print $3 }' "$1" \
    | tail -n +2 \
    | sort -n \
    | awk '{ value[NR] = $1 } END { if (NR == 0) exit 1; print value[int((NR + 1) / 2)] }'
}

# Print the topics in the expected table that `gz topic -l` does not list: the
# first one by name, since that is what a reader has to look at, and a count of
# the others.
missing_topics() {
  # The available list is read with getline rather than as awk's first file:
  # with an empty first file NR==FNR stays true into the second file, which
  # would silently declare every topic present exactly when none is.
  awk -v available_file="$out_dir/topics-available.txt" '
    BEGIN {
      while ((getline line < available_file) > 0) available[line] = 1
      close(available_file)
    }
    !($2 in available) {
      if (first == "") first = $2
      count++
    }
    END {
      if (count == 0) exit
      printf "%s", first
      if (count > 1) printf " (and %d more)", count - 1
    }
  ' "$out_dir/topics.txt"
}

# Count the subscribers listed by `gz topic -i`.
subscriber_count() {
  awk '
    /^Subscribers/ { listed = 1; next }
    listed && /^  / { count++ }
    END { print count + 0 }
  ' "$1"
}

capture_pose() {
  # One sample is enough: the check compares two instants, not a trajectory.
  timeout 10 gz topic -e -n 1 -t "$pose_info" > "$1" 2>/dev/null || true
  [ -s "$1" ] || die "the world pose topic $pose_info produced no sample"
}

publish() {
  # A publish is the check's only way to act on the model, so a rejected one is
  # a mechanical failure and not something to carry on from.
  gz topic -t "$1" -m "$2" -p "$3" || die "publish rejected on $1 ($2: $3)"
}

# Return the model to rest. "Before" has to mean "at rest", and a second run
# against a world that is still up must read the same way as the first: the
# rotors keep spinning with the last command and the gimbal holds its target. The
# same reset separates the two actuator paths, so each "before" pose is the same
# model state.
rest_model() {
  publish "$motor_topic" gz.msgs.Actuators \
    "velocity: 0 velocity: 0 velocity: 0 velocity: 0"
  for servo in 0 1 2; do
    publish "/model/$vehicle/servo_$servo" gz.msgs.Double "data: 0"
  done
}

# Drive the model through its direct actuator inputs: the rotors' Actuators topic
# and the joints' servo_<i> topics. The converted Double_V path is the function
# below; both feed the same report_motion, so each path gets its own section.
command_model() {
  # `gz topic -e -n 1` only sees messages published after it subscribes, so the
  # echo has to be listening before the command goes out; otherwise the evidence
  # on the actuator topic would be a race.
  timeout 15 gz topic -e -n 1 -t "$motor_topic" > "$out_dir/motor-speed-echo-direct.txt" 2>/dev/null &
  echo_pid=$!
  sleep 1
  publish "$motor_topic" gz.msgs.Actuators \
    "velocity: $motor_command velocity: $motor_command velocity: $motor_command velocity: $motor_command"
  wait "$echo_pid" || true
  [ -s "$out_dir/motor-speed-echo-direct.txt" ] \
    || die "no actuator message was observed on $motor_topic after publishing"
  say "actuator command seen on $motor_topic: $(tr -s ' \n' ' ' < "$out_dir/motor-speed-echo-direct.txt")"

  # The gimbal joints take the positional contract the converter drives too, so a
  # value well inside the joint limits is what makes the travel visible.
  for servo in 0 1 2; do
    publish "/model/$vehicle/servo_$servo" gz.msgs.Double "data: $gimbal_command"
  done
}

# Drive the model through the converter, the way the gz_agent will: publish
# gz.msgs.Double_V on the raw actuator topic and catch what the model's converter
# forwards. The motor topic is echoed because it is the only observable the
# conversion produces; the servo topics are echoed too, since a positional map
# applied wrongly would still move joints, just the wrong ones.
command_model_converted() {
  # The converter is this topic's only subscriber, so the count is the part of
  # "the plugin loaded" that the output alone cannot show.
  timeout 10 gz topic -i -t "$raw_topic" > "$out_dir/raw-actuators-info.txt" 2>/dev/null || true
  say "converter subscription: $(subscriber_count "$out_dir/raw-actuators-info.txt") subscriber(s) on $raw_topic (gz.msgs.Double_V)"

  timeout 15 gz topic -e -n 1 -t "$motor_topic" > "$out_dir/motor-speed-echo-converted.txt" 2>/dev/null &
  motor_echo_pid=$!
  servo_echo_pids=
  for servo in 0 1 2; do
    timeout 15 gz topic -e -n 1 -t "/model/$vehicle/servo_$servo" \
      > "$out_dir/servo_${servo}-echo-converted.txt" 2>/dev/null &
    servo_echo_pids="$servo_echo_pids $!"
  done
  sleep 1
  # The values are the shape the agent sends: the four motor channels first, then
  # the aux channels the model's pos_cmd_map reads the gimbal from. The joint
  # value is the direct path's, so the two motion reports stay comparable.
  publish "$raw_topic" gz.msgs.Double_V \
    "data: $converted_command data: $converted_command data: $converted_command data: $converted_command data: $gimbal_command data: $gimbal_command data: $gimbal_command"
  wait "$motor_echo_pid" || true
  # shellcheck disable=SC2086
  for pid in $servo_echo_pids; do wait "$pid" || true; done

  # A Double_V that produces no Actuators means the converter is not there: the
  # plugin did not load, or it is not subscribed to this topic. That is a
  # mechanical fault of the fixture, not an observation to report, because the
  # path this run exists to prove has not been exercised at all.
  [ -s "$out_dir/motor-speed-echo-converted.txt" ] \
    || die "no Actuators on $motor_topic after publishing Double_V on $raw_topic: the converter did not consume the raw actuator command (is libpendarlab-gz_double_v_bridge.so under ${PX4_HITL_GZ_ROOT:-unknown}/gz-plugins, on GZ_SIM_SYSTEM_PLUGIN_PATH, and did the model's gz_double_v_bridge plugin load?)"
  say "converted command: gz.msgs.Double_V $converted_command x4 on channels 0..3 (motors), $gimbal_command x3 on channels 4..6 (gimbal aux) of $raw_topic"
  say "converted output:  $(tr -s ' \n' ' ' < "$out_dir/motor-speed-echo-converted.txt") on $motor_topic"
  for servo in 0 1 2; do
    if [ -s "$out_dir/servo_${servo}-echo-converted.txt" ]; then
      say "converted joint:   servo_$servo = $(tr -s ' \n' ' ' < "$out_dir/servo_${servo}-echo-converted.txt")"
    else
      # The Actuators output above proves the converter ran; a missing servo
      # message is recorded rather than fatal, because only the Actuators output
      # is this task's mechanical criterion.
      say "converted joint:   servo_$servo produced no gz.msgs.Double"
    fi
  done
}

# Print, link by link, what the two pose samples of one path say moved. This is
# the headless view of the response: the links come from the same pose topic the
# agent reads, so no display is needed. The command value matters: 100 spins the
# rotors and must not be expected to take off, so an unchanged altitude is correct
# and is reported as such. Each path calls this with its own before/after pair, so
# the evidence has one motion section per path instead of one merged report.
report_motion() {
  say ""
  say "motion, $3, before -> after (orientation as x, y, z, w):"
  for link in rotor_0 rotor_1 rotor_2 rotor_3 \
              cgo3_vertical_arm_link cgo3_horizontal_arm_link camera_link; do
    [ -n "$(pose_block "$1" "$link")" ] \
      || die "link $link is missing from $pose_info (the model does not match the documented fixture)"
    before=$(pose_field "$1" "$link" orientation)
    after=$(pose_field "$2" "$link" orientation)
    if [ "$before" = "$after" ]; then state=unchanged; else state=changed; fi
    say "$(printf '  %-26s %s -> %s (%s)' "$link" "$before" "$after" "$state")"
  done
  before=$(pose_field "$1" base_link position)
  after=$(pose_field "$2" base_link position)
  if [ "$before" = "$after" ]; then state=unchanged; else state=changed; fi
  say "$(printf '  %-26s %s -> %s (%s; the model is not expected to lift with %s)' \
    base_link "$before" "$after" "$state" "$motor_command")"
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

# --- output directory --------------------------------------------------------
# The run's report, created by the entrypoint and named in the environment: this
# script never clears it, because the report already holds the config copy and
# Gazebo's log. It only fails when there is no writable report to write into.
[ -n "$out_dir" ] \
  || die "PX4_HITL_GZ_REPORT_DIR is not set: this check writes into the run report the entrypoint creates; run it through the entrypoint (PX4_HITL_GZ_TEST_MODE=bridge)"
[ -d "$out_dir" ] || die "the output directory does not exist: $out_dir"
: > "$out_dir/summary.txt" || die "cannot write to the output directory: $out_dir"

# --- the expected topics -----------------------------------------------------
# The table is written first because it is both the discovery list and the
# capture list: `name topic expected capture`, where `step` marks the pose topic
# (published per simulation step, no `update_rate`) and `no` marks the actuator
# input, which the check writes to and never measures.
cat > "$out_dir/topics.txt" <<EOF
imu $sensors/imu_sensor/imu $expected_rate yes
air_pressure $sensors/air_pressure_sensor/air_pressure $expected_rate yes
magnetometer $sensors/magnetometer_sensor/magnetometer $expected_rate yes
navsat $sensors/navsat_sensor/navsat $expected_rate yes
pose /model/$vehicle/pose step yes
motor_speed $motor_topic - no
EOF

say "px4_hitl_gz bridge check: world $world, vehicle $vehicle"
say "attached to the world the entrypoint started; evidence in $out_dir"

# The resolved Gazebo version is part of the test path's per-run record. The
# entrypoint records it too; this keeps the check's own summary self-contained.
gz sim --versions > "$out_dir/gazebo-version.txt" 2>/dev/null || true
gazebo_version=$(head -n 1 "$out_dir/gazebo-version.txt" 2>/dev/null || true)
say "Gazebo version: ${gazebo_version:-unknown}"

# --- is a world up -----------------------------------------------------------
# `gz topic -l` prints an empty list and returns 0 when no server is reachable,
# so an empty list is how "no world" looks from here. A starting world answers
# quickly but lists its topics a moment later, which is why an empty list is
# tolerated for a few polls and an incomplete one for longer.
waited=0
empty=0
while :; do
  timeout 10 gz topic -l > "$out_dir/topics-available.txt" 2>/dev/null || true
  missing=$(missing_topics)
  [ -z "$missing" ] && break
  if [ ! -s "$out_dir/topics-available.txt" ]; then
    empty=$((empty + 1))
    [ "$empty" -lt "$no_world_polls" ] \
      || die "missing topic: $missing - no reachable Gazebo server in this container; the check attaches to a world that is already running"
  fi
  [ "$waited" -lt "$topic_wait_seconds" ] \
    || die "missing topic: $missing - the world is up but did not publish it within ${topic_wait_seconds}s"
  sleep 1
  waited=$((waited + 1))
done
say "topics found: the five HIL topics and the motor command topic"

# O-02 is about the topic and its consumers as much as about the values, so the
# subscriber count is evidence too.
timeout 10 gz topic -i -t "$motor_topic" > "$out_dir/motor-speed-info.txt" 2>/dev/null || true
subscribers=$(subscriber_count "$out_dir/motor-speed-info.txt")
say "$motor_topic: $subscribers subscribers (gz.msgs.Actuators)"

# --- settle, then each path in turn ------------------------------------------
say ""
say "settling for ${settle_seconds}s before measuring (start-up transient)"
sleep "$settle_seconds"

# The two paths share command/motor_speed: it is the direct path's input and the
# converter's output. Driving them one at a time - with the model returned to
# rest in between - is what makes a message on that topic attributable to one
# path, and what makes the two motion reports comparable.
say ""
say "direct path: Actuators $motor_command on $motor_topic, Double $gimbal_command on /model/$vehicle/servo_0..2"
rest_model
sleep "$observe_seconds"
capture_pose "$out_dir/pose-before-direct.txt"
command_model
sleep "$observe_seconds"
capture_pose "$out_dir/pose-after-direct.txt"
report_motion "$out_dir/pose-before-direct.txt" "$out_dir/pose-after-direct.txt" "direct path"

say ""
say "converted path: Double_V $converted_command x4 (motors) + $gimbal_command x3 (gimbal aux) on $raw_topic through gz_double_v_bridge"
rest_model
sleep "$observe_seconds"
capture_pose "$out_dir/pose-before-converted.txt"
command_model_converted
sleep "$observe_seconds"
capture_pose "$out_dir/pose-after-converted.txt"
report_motion "$out_dir/pose-before-converted.txt" "$out_dir/pose-after-converted.txt" "converted path"

# --- rates -------------------------------------------------------------------
say ""
say "publish rates, one file per topic (${capture_seconds}s capture each):"
while read -r name topic expected capture; do
  [ "$capture" = yes ] || continue
  file="$out_dir/$name.rate"
  # `gz topic -f` streams the inter-message *period* until it is killed, and its
  # own -d does not bound a topic that stalls, so `timeout` is both the window
  # and the bound: a stalled topic cannot hang the run.
  timeout "$capture_seconds" gz topic -f -t "$topic" > "$file" 2>/dev/null || true
  observed=$(median_rate "$file" 2>/dev/null) \
    || die "no rate window captured for $topic within ${capture_seconds}s"
  rate=$(awk -v r="$observed" 'BEGIN { printf "%.2f", r }')
  if [ "$expected" = step ]; then
    # The pose topic has no `update_rate` to agree with: PosePublisher emits once
    # per simulation step. Recorded, never compared, and never a pass or a fail.
    say "$(printf '  %-14s observed %8s Hz  no update_rate: once per simulation step' \
      "$name" "$rate")"
    continue
  fi
  verdict=$(awk -v r="$observed" -v e="$expected" -v t="$tolerance_pct" 'BEGIN {
    low = e * (100 - t) / 100
    high = e * (100 + t) / 100
    printf "%s", (r >= low && r <= high) ? "within" : "outside"
  }')
  say "$(printf '  %-14s observed %8s Hz  expected %s Hz  %s +/-%s%%' \
    "$name" "$rate" "$expected" "$verdict" "$tolerance_pct")"
done < "$out_dir/topics.txt"

say ""
say "the files under $out_dir are the fixture evidence: five rate files, one"
say "motion section and one pose pair per actuator path, the actuator and joint"
say "echoes and this summary. Read them; the check reports, it does not pass or"
say "fail the observations."
exit 0
