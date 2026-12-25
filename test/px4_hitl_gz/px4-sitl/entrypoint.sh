#!/bin/sh
#
# Entrypoint of the PX4 SITL container: the autopilot side of the kit's
# `px4_sitl` mode.
#
# The hub container owns the run: its check script creates the report
# directory, starts `socat` on TCP 4560 and publishes the PTY the hub's serial
# endpoint opens. This container only supplies PX4: it waits until that socket
# is listening, reads the report directory the check published in the shared
# volume, records PX4's identity there, and then runs PX4 SITL on its MAVLink
# simulator path. PX4 dials TCP 4560, so the kit's socat is the server and PX4
# is the client, as `px4-rc.mavlinksim` expects.
#
# PX4 starts no Gazebo here. `PX4_SYS_AUTOSTART=10015` is a four-rotor airframe
# whose file name says "gazebo-classic"; that name is historical - it is the
# airframe `px4-rc.mavlinksim` was written for - and `px4-rc.simulator` reaches
# the MAVLink path because neither PX4_SIMULATOR=gz nor SIM_GZ_EN is set. The
# kit's demo world stays the only Gazebo in the run.
#
# QGroundControl's link is PX4's own GCS instance, untouched: it sends to
# 127.0.0.1:14550, which is why this container runs with host networking, so a
# QGC on the host reaches it on its usual UDP port. The hub's HITL link is the
# PTY and never 14550.
#
# Usage: entrypoint.sh [--help]

set -eu

px4_root=/opt/px4-sitl
startup=/px4-sitl/startup.sh
shared=/px4-sitl-shared
report_mount=/px4_hitl_gz-report

sim_host=${PX4_HITL_GZ_SIM_HOST:-127.0.0.1}
sim_port=${PX4_HITL_GZ_SIM_PORT:-4560}
# The check starts its socket only after Gazebo is up and its five topics
# publish; a slow first world start still fits in this.
socket_wait_seconds=180
# The check publishes the report directory before it starts the socket, so this
# should be there already; the bound only turns a wrong mount into a message.
report_wait_seconds=180

px4_pid=
report_dir=

usage() {
  cat <<'EOF'
Usage: entrypoint.sh [--help]

Runs PX4 SITL for the px4_hitl_gz test kit's `px4_sitl` mode. It is the
entrypoint of the px4-sitl service; start it through ./start-test.sh or
`docker compose up -d px4-sitl <service>`, never on its own.

It waits for the kit's socat listener on TCP 4560, copies PX4's build record
into the run report, and runs

  ./bin/px4 -d -s /px4-sitl/startup.sh

from /opt/px4-sitl, with PX4_SIM_HOSTNAME naming the socat server. The startup
script runs PX4's own rcS and then writes a full parameter dump.

Environment (set by docker-compose.yml):
  PX4_HITL_GZ_TEST_MODE  must be px4_sitl, so a stray container of this service
                         never runs PX4 for another mode.
  PX4_HITL_GZ_SIM_HOST   host of the kit's TCP listener (default 127.0.0.1).
  PX4_HITL_GZ_SIM_PORT   its port (default 4560).

Exit status: 0 when PX4 ran and was stopped (by the tester or by the check
ending); non-zero only for a mechanical failure (wrong mode, no shared volume,
no report directory, a socket that never appeared, no PX4 binary).
EOF
}

die() {
  printf '%s: %s\n' "$0" "$*" >&2
  exit 1
}

# Stop PX4 with the signal it handles cleanly, and let it flush its console. A
# PX4 that ignores TERM would keep the host's GCS port busy for the next run, so
# it is bounded and then forced.
stop_px4() {
  [ -n "$px4_pid" ] || return 0
  kill -0 "$px4_pid" 2>/dev/null || return 0
  kill -TERM "$px4_pid" 2>/dev/null || true
  waited=0
  while kill -0 "$px4_pid" 2>/dev/null && [ "$waited" -lt 10 ]; do
    sleep 1
    waited=$((waited + 1))
  done
  if kill -0 "$px4_pid" 2>/dev/null; then
    kill -KILL "$px4_pid" 2>/dev/null || true
  fi
  wait "$px4_pid" 2>/dev/null || true
  px4_pid=
}

on_exit() {
  status=$?
  trap - EXIT INT TERM
  stop_px4
  # A stale marker would make the next run's check believe PX4 is up before it
  # is; the same rule as the stale PTY on the other side of the link.
  rm -f "$shared/px4-started" 2>/dev/null || true
  exit "$status"
}
trap on_exit EXIT
trap 'stop_px4; exit 130' INT
trap 'stop_px4; exit 143' TERM

# Is a TCP socket listening for the kit's link? This container shares the host's
# network namespace, so the host's /proc/net/tcp is the right table. A connect
# probe would not do: the kit's socat accepts exactly one connection - PX4's -
# and would exit on a probe's close before PX4 ever dials.
wait_for_listener() {
  hex_port=$(printf '%04X' "$sim_port")
  waited=0
  while :; do
    if awk -v port="$hex_port" \
         '$2 ~ (":" port "$") && $4 == "0A" { found = 1 } END { exit(found ? 0 : 1) }' \
         /proc/net/tcp /proc/net/tcp6 2>/dev/null; then
      return 0
    fi
    [ "$waited" -lt "$socket_wait_seconds" ] \
      || die "no TCP listener on $sim_host:$sim_port after ${socket_wait_seconds}s: the hub container runs socat only when PX4_HITL_GZ_TEST_MODE=px4_sitl (is it up?)"
    sleep 1
    waited=$((waited + 1))
  done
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
# The service exists for one mode. Requiring it keeps a `docker compose
# --profile px4-sitl up` from leaving a PX4 running beside a bridge or agent
# run, where nothing would ever talk to it.
if [ "${PX4_HITL_GZ_TEST_MODE:-}" != px4_sitl ]; then
  printf '%s: PX4_HITL_GZ_TEST_MODE is %s; this service runs only for: px4_sitl\n' \
    "$0" "${PX4_HITL_GZ_TEST_MODE:-unset}" >&2
  printf 'See "How to run" and "The three modes" in README.md.\n' >&2
  exit 2
fi

[ -d "$shared" ] \
  || die "no shared directory at $shared: the px4-sitl-shared volume is not mounted"
[ -x "$px4_root/bin/px4" ] \
  || die "no PX4 SITL binary at $px4_root/bin/px4: the px4-sitl image is incomplete"
[ -f "$startup" ] || die "no PX4 startup script at $startup: is ./px4-sitl/startup.sh mounted?"
[ -f "$px4_root/version.txt" ] \
  || die "no build record at $px4_root/version.txt: the px4-sitl image is incomplete"

# --- the run's report directory ----------------------------------------------
# The check publishes it in the shared volume; it is the same path in both
# containers because both mount ${PX4_HITL_GZ_OUTPUT} at /px4_hitl_gz-report.
waited=0
while [ ! -s "$shared/report-dir" ]; do
  [ "$waited" -lt "$report_wait_seconds" ] \
    || die "the hub side never published a report directory in $shared (is its check running? see the hub container's output)"
  sleep 1
  waited=$((waited + 1))
done
report_dir=$(cat "$shared/report-dir")
[ -d "$report_dir" ] \
  || die "the published report directory does not exist in this container: $report_dir (the report mount must be at $report_mount)"

# --- PX4 starts --------------------------------------------------------------
wait_for_listener

# PX4's identity is part of the run record: a behaviour change has to be
# attributable to a tag, not to "PX4". The build record is baked into the image
# at build time; the environment and the exact command are this run's.
{
  cat "$px4_root/version.txt"
  printf 'airframe: 10015 (four-rotor, mavlinksim path)\n'
  printf 'simulator link: TCP client to %s:%s\n' "$sim_host" "$sim_port"
  printf 'env: PX4_SIM_HOSTNAME=%s PX4_SYS_AUTOSTART=10015\n' "$sim_host"
  printf 'command: cd %s && PX4_SIM_HOSTNAME=%s PX4_SYS_AUTOSTART=10015 ./bin/px4 -d -s %s\n' \
    "$px4_root" "$sim_host" "$startup"
} > "$report_dir/px4-version.txt" \
  || die "cannot write $report_dir/px4-version.txt"

# The hub's check waits for this marker and then for the established connection,
# so it starts the hub only after PX4 is actually dialling.
printf '%s\n' "$$" > "$shared/px4-started"

printf '%s: starting PX4 %s, console in %s/px4-console.log\n' \
  "$0" "$(sed -n 's/^commit: //p' "$px4_root/version.txt")" "$report_dir"

# -d keeps the pxh shell off (stdin is not a terminal here) and leaves the
# modules running after the startup script returns; -w makes ${R} in the startup
# script resolve to this directory's etc/. PX4 handles SIGTERM by shutting its
# modules down, so the console keeps its tail.
PX4_SIM_HOSTNAME="$sim_host" \
PX4_SYS_AUTOSTART=10015 \
PX4_HITL_GZ_REPORT_DIR="$report_dir" \
  "$px4_root/bin/px4" -d -w "$px4_root" -s "$startup" \
  > "$report_dir/px4-console.log" 2>&1 &
px4_pid=$!

# The check ends the run by writing this file, so a Ctrl-C on the hub side - or
# its mechanical failure - also stops PX4 instead of leaving the host's MAVLink
# ports busy for the next run.
reason="PX4 exited on its own"
while kill -0 "$px4_pid" 2>/dev/null; do
  if [ -e "$shared/run-ended" ]; then
    reason="the hub check ended the run"
    stop_px4
    break
  fi
  sleep 1
done

# The status is recorded, not judged: a PX4 that stops because the run stopped
# is the normal end, and a PX4 that stops earlier is the first thing to look at.
status=0
if [ -n "$px4_pid" ]; then
  wait "$px4_pid" || status=$?
  px4_pid=
fi
printf 'status: %s\nreason: %s\n' "$status" "$reason" > "$report_dir/px4-exit.txt" 2>/dev/null || true

# A stopped PX4 is the normal end of the autopilot side, whichever side stopped
# it; the status above is the record. The check's exit status is the run's.
exit 0
