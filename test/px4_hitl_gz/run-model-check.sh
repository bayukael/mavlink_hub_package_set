#!/bin/sh
#
# Run the px4_hitl_gz model check end to end on the host: start the headless kit
# service, run the check beside Gazebo, copy the check's evidence out, and stop
# what this script started.
#
# The container-side check (check-model.sh, mounted as
# /usr/local/bin/px4-hitl-gz-check-model) only attaches to a running world; this
# script owns the container's lifecycle so the check does not have to. That also
# keeps Gazebo's teardown - and its unclean-shutdown message, environment risk
# R-03 - outside the check's exit status.
#
# The evidence is collected with `docker compose cp` rather than through an
# output bind mount: the container runs as root, so a mount would leave
# root-owned files on the host, would need an ignored directory in the
# repository, and would give one shared directory for every run. Copying lands
# the files owned by the caller in a fresh per-run directory, and keeps
# docker-compose.yml describing only the simulation.
#
# Usage: run-model-check.sh [--help] [<host-output-directory>]

set -eu

service=gazebo-headless-no-gpu
container_out=/tmp/px4-hitl-gz-check

usage() {
  cat <<'EOF'
Usage: run-model-check.sh [--help] [<host-output-directory>]

Starts `gazebo-headless-no-gpu`, runs the model check in it, copies the check's
evidence to the host, and stops the service again (only if this script started
it). One command, one run directory.

  <host-output-directory>  where the evidence is copied to. It must not exist or
                           be empty; it is never written into the repository by
                           default. Default: ${TMPDIR:-/tmp}/px4-hitl-gz-check-<timestamp>
  --help                   print this message.

The check itself is /usr/local/bin/px4-hitl-gz-check-model in the container, so
the manual two-step is:
  docker compose up -d gazebo-headless-no-gpu
  docker compose exec gazebo-headless-no-gpu /usr/local/bin/px4-hitl-gz-check-model

Exit status: the check's (0 when it produced its evidence, non-zero on a
mechanical failure), or non-zero when the copy of the evidence failed.
EOF
}

die() {
  printf '%s: %s\n' "$0" "$*" >&2
  exit 1
}

out_dir=
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) usage; exit 0 ;;
    -*)
      printf '%s: unexpected option: %s\n' "$0" "$1" >&2
      printf "Try '%s --help'.\n" "$0" >&2
      exit 2 ;;
    *)
      [ -z "$out_dir" ] || die "only one output directory may be given"
      out_dir=$1
      shift ;;
  esac
done

# docker compose reads the file from the current directory, so run from the kit
# directory wherever the caller invoked the script.
cd "$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)"

command -v docker > /dev/null 2>&1 || die "docker is not on PATH"

# --- output directory --------------------------------------------------------
# A fresh directory per run is the point: two runs never share evidence, and a
# half-written run from earlier can never be read as this run's.
[ -n "$out_dir" ] || out_dir="${TMPDIR:-/tmp}/px4-hitl-gz-check-$(date +%Y%m%d-%H%M%S)"
if [ -e "$out_dir" ] && [ ! -d "$out_dir" ]; then
  die "the output destination is not a directory: $out_dir"
fi
if [ -d "$out_dir" ] && [ -n "$(ls -A -- "$out_dir")" ]; then
  # Refused rather than merged: an earlier run's files must not be mistaken for
  # this one's, and silently overwriting a summary is worse than failing.
  die "the output directory already contains files: $out_dir (give a fresh or an empty directory)"
fi
mkdir -p -- "$out_dir" || die "cannot create the output directory: $out_dir"
out_dir=$(CDPATH='' cd -- "$out_dir" && pwd)

# --- is the service ours to stop? --------------------------------------------
# Stopping a service someone else started would kill a world they are using, so
# the script only stops what it started itself.
if docker compose ps --status running --services 2>/dev/null | grep -qx "$service"; then
  started_here=0
  printf 'using the already running %s service (it will be left alone)\n' "$service"
else
  started_here=1
fi

cleanup() {
  status=$?
  trap - EXIT INT TERM
  if [ "$started_here" = 1 ]; then
    printf 'stopping %s\n' "$service"
    # The service is named because it lives behind a compose profile: a bare
    # `docker compose down` only knows the services of the enabled profiles and
    # would leave this one running. R-03: Gazebo may exit uncleanly here. That
    # belongs to teardown, not to the run under test, so its status is
    # deliberately not inspected.
    docker compose down "$service" > /dev/null 2>&1 \
      || printf 'warning: docker compose down %s failed\n' "$service" >&2
  fi
  exit "$status"
}
trap cleanup EXIT INT TERM

# --- start the world ---------------------------------------------------------
if [ "$started_here" = 1 ]; then
  printf 'starting %s\n' "$service"
  docker compose up -d "$service"
  # The check polls for its topics itself, so this only waits for the container
  # to be up at all; a container that dies immediately (a missing mount, for
  # example) has to fail here with its own log rather than as a topic timeout.
  waited=0
  until docker compose ps --status running --services 2>/dev/null | grep -qx "$service"; do
    waited=$((waited + 1))
    [ "$waited" -lt 15 ] \
      || die "$service did not stay running; see: docker compose logs $service"
    sleep 1
  done
fi

# --- run the check -----------------------------------------------------------
check_status=0
docker compose exec -T "$service" /usr/local/bin/px4-hitl-gz-check-model || check_status=$?

# The copy happens before the service stops: `docker compose cp` reads a running
# container. A failed check still copied its evidence, because the files that
# explain the failure are part of the record.
copy_status=0
docker compose cp "$service:$container_out/." "$out_dir" || copy_status=$?

if [ "$copy_status" -ne 0 ]; then
  printf '%s: could not copy the evidence from %s:%s\n' "$0" "$service" "$container_out" >&2
elif [ -f "$out_dir/summary.txt" ]; then
  printf 'evidence copied to %s\n' "$out_dir"
else
  printf '%s: the copied directory has no summary.txt: %s\n' "$0" "$out_dir" >&2
  copy_status=1
fi

# The check's exit code is the run's verdict to the caller; a broken copy is a
# failure of this script only when the check itself succeeded.
if [ "$check_status" -ne 0 ]; then
  exit "$check_status"
fi
exit "$copy_status"
