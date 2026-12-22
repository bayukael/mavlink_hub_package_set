#!/bin/sh
#
# Run the px4_hitl_gz model check end to end on the host: start a kit service,
# run the check beside Gazebo, copy the check's evidence out, and stop what this
# script started.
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
# Usage: run-model-check.sh [--service <name>] [--package <dir>] [--help] [<host-output-directory>]

set -eu

# The kit's every-day mode, so the wrapper runs the demo the way the README's
# first row runs it. A machine without a display or an NVIDIA GPU has to name its
# mode instead: --service gazebo-headless-no-gpu.
service=gazebo
# Empty means "the kit's default": the package a repo-root
# `-DCMAKE_INSTALL_PREFIX=install` build produces. The directory is resolved
# below, because the default is relative to the kit.
package_dir=${PX4_HITL_GZ_PACKAGE:-}
container_out=/tmp/px4-hitl-gz-check

usage() {
  cat <<'EOF'
Usage: run-model-check.sh [--service <name>] [--package <dir>] [--help] [<host-output-directory>]

Starts a kit service, runs the model check in it, copies the check's evidence to
the host, and stops the service again (only if this script started it). One
command, one run directory.

  --service <name>         which of the kit's four services to run the check in:
                           gazebo, gazebo-headless, gazebo-gui-no-gpu or
                           gazebo-headless-no-gpu. Default: gazebo (GUI + GPU,
                           the mode a bare `docker compose up` starts); pass
                           gazebo-headless-no-gpu on a machine without a display
                           or an NVIDIA GPU.
  --package <dir>          the px4_hitl_gz runtime package whose gz-plugins/ holds
                           the actuator converter. It must already be built: the
                           kit mounts <dir>/gz-plugins at /gazebo-plugins, so the
                           model's converter loads without a build tree or an
                           install prefix at run time. Default:
                           <repo>/install/package/px4_hitl_gz, the package a
                           repo-root `-DCMAKE_INSTALL_PREFIX=install` build
                           produces (also read from PX4_HITL_GZ_PACKAGE). A
                           relative <dir> is read from the directory the script
                           is invoked in.
  <host-output-directory>  where the evidence is copied to. It must not exist or
                           be empty. Default:
                           ${TMPDIR:-/tmp}/px4-hitl-gz-check-<timestamp>, which
                           is outside the repository; a relative directory is
                           read from the directory the script is invoked in, so
                           one given from inside the checkout lands there.
  --help                   print this message.

The check itself is /usr/local/bin/px4-hitl-gz-check-model in the container, so
the manual two-step is:
  docker compose up -d <service>
  docker compose exec <service> /usr/local/bin/px4-hitl-gz-check-model

Exit status: the check's (0 when it produced its evidence, non-zero on a
mechanical failure), or non-zero when the copy of the evidence failed.
EOF
}

die() {
  printf '%s: %s\n' "$0" "$*" >&2
  exit 1
}

# A bad argument is the caller's mistake, not a mechanical failure of the run, so
# it gets its own status - the same split the container-side check uses.
usage_error() {
  printf '%s: %s\n' "$0" "$*" >&2
  printf "Try '%s --help'.\n" "$0" >&2
  exit 2
}

out_dir=
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) usage; exit 0 ;;
    --service)
      [ $# -ge 2 ] || usage_error "--service needs a service name (one of the four modes in docker-compose.yml)"
      service=$2
      shift 2 ;;
    --service=*)
      service=${1#--service=}
      shift ;;
    --package)
      [ $# -ge 2 ] || usage_error "--package needs the px4_hitl_gz runtime package directory"
      package_dir=$2
      shift 2 ;;
    --package=*)
      package_dir=${1#--package=}
      shift ;;
    -*) usage_error "unexpected option: $1" ;;
    *)
      [ -z "$out_dir" ] || usage_error "only one output directory may be given"
      out_dir=$1
      shift ;;
  esac
done
[ -n "$service" ] || usage_error "--service needs a service name (one of the four modes in docker-compose.yml)"

# docker compose reads the file from the current directory, so run from the kit
# directory wherever the caller invoked the script. A path the caller gives
# (`<host-output-directory>`, `--package`, `PX4_HITL_GZ_PACKAGE`) is meant relative
# to where they ran this script, not to the kit, so remember that directory before
# moving.
invocation_dir=$(CDPATH='' cd -- . && pwd)
cd "$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)"

command -v docker > /dev/null 2>&1 || die "docker is not on PATH"

# The service is checked against the compose file rather than against a copy of
# the four names, so the list in the message cannot drift from the kit. It is
# sorted because compose's own order is not stable.
available_services=$(docker compose --profile '*' config --services 2>/dev/null) \
  || die "cannot read the services from docker-compose.yml: $(pwd)"
printf '%s\n' "$available_services" | grep -qx "$service" \
  || usage_error "unknown service: $service (the kit's services are: $(printf '%s\n' "$available_services" | sort | paste -sd ' '))"

# --- the converter's package -------------------------------------------------
# The kit mounts the package's gz-plugins/ instead of shipping the converter in
# the image, so the package must exist before the world starts: a missing bind
# source would be created empty and root-owned on the host, and the check would
# then report the missing converted output rather than the real cause. The
# default is the same directory as the compose anchor's default, resolved here so
# the existence check and compose cannot disagree.
case $package_dir in
  "") ;;
  /*) ;;
  *) package_dir="$invocation_dir/$package_dir" ;;
esac
[ -n "$package_dir" ] || package_dir="$(pwd)/../../install/package/px4_hitl_gz"
[ -d "$package_dir/gz-plugins" ] \
  || die "no $package_dir/gz-plugins: build the runtime package first from the repository root (cmake -S . -B build-px4-hitl-gz -DBUNDLE=px4_hitl_gz -DCMAKE_INSTALL_PREFIX=install, then cmake --build build-px4-hitl-gz -j and cmake --install build-px4-hitl-gz), or point --package / PX4_HITL_GZ_PACKAGE at another package"
package_dir=$(CDPATH='' cd -- "$package_dir" && pwd)
# compose takes the mount source from this variable, so the run uses exactly the
# directory whose gz-plugins/ was just checked.
PX4_HITL_GZ_PACKAGE=$package_dir
export PX4_HITL_GZ_PACKAGE
printf 'using the runtime package %s for the actuator converter\n' "$package_dir"

# --- output directory --------------------------------------------------------
# A fresh directory per run is the point: two runs never share evidence, and a
# half-written run from earlier can never be read as this run's. The default is
# absolute and outside the repository; a relative destination is read from the
# directory the script was invoked in, like any other path on the command line,
# so a caller working inside the checkout can put evidence there if they mean to.
case $out_dir in
  "") ;;
  /*) ;;
  *) out_dir="$invocation_dir/$out_dir" ;;
esac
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
service_is_running() {
  docker compose ps --status running --services 2>/dev/null | grep -qx "$service"
}

if service_is_running; then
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
    # The service is named because three of the four modes live behind a compose
    # profile: a bare `docker compose down` only knows the enabled profiles'
    # services and would leave them running. R-03: Gazebo may exit uncleanly
    # here. That belongs to teardown, not to the run under test, so its status is
    # deliberately not inspected.
    docker compose down "$service" > /dev/null 2>&1 \
      || printf 'warning: docker compose down %s failed\n' "$service" >&2
  fi
  exit "$status"
}
trap cleanup EXIT INT TERM

# --- start the world ---------------------------------------------------------
# What a service needs beyond Docker, for the message a refused start produces.
mode_hint='a GUI mode needs DISPLAY and XAUTHORITY, a GPU mode an NVIDIA GPU; see README.md'

if [ "$started_here" = 1 ]; then
  printf 'starting %s\n' "$service"
  docker compose up -d "$service"
  # The check polls for its topics itself, so this only waits for the container
  # to be up at all; a container that dies immediately has to fail here with its
  # own log rather than as a topic timeout.
  waited=0
  until service_is_running; do
    waited=$((waited + 1))
    [ "$waited" -lt 15 ] \
      || die "$service did not stay running; see: docker compose logs $service ($mode_hint)"
    sleep 1
  done
  # A container whose entrypoint refuses to start (a GUI mode with no DISPLAY,
  # for example) can be listed as running for a moment before it exits, so give
  # it a beat and confirm it survived before the check is exec'd into it.
  sleep 1
  service_is_running \
    || die "$service exited right after start; see: docker compose logs $service ($mode_hint)"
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
