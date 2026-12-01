#!/usr/bin/env bash
#
# common.sh — shared helpers for the test/comm-only runner scripts.
#
# These scripts run the mavlink_hub application (from the `comm-only` bundle)
# with the real byte_transport plugins and the two MAVLink-traffic agents
# (heartbeat_generator + presence_monitor) through the scenarios described in
# ../README.md. This file is *sourced*, not executed; it defines the shared
# helpers used by every runner script.
#
# Fixtures are resolved relative to the SOURCE TREE (test/comm-only/resources/),
# never relative to an install prefix: the same checkout runs identically from
# any install prefix or build directory.

# Absolute path to this file's directory (test/comm-only/scripts/).
readonly _MHP_TEST_SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# Repository root: test/comm-only/scripts/ -> ../../../ is the repo root.
readonly MHP_TEST_REPO_ROOT="$(cd "$_MHP_TEST_SCRIPT_DIR/../../.." && pwd)"
# test fixtures live in the source tree, NOT the install prefix.
readonly MHP_TEST_RESOURCES_DIR="$MHP_TEST_REPO_ROOT/test/comm-only/resources"

# Where each runner deposits its temporary rendered configs/plans. Created lazily;
# cleaned up on exit. Set MHP_TEST_TMPDIR to override (then it is NOT cleaned up).
MHP_TEST_TMPDIR="${MHP_TEST_TMPDIR:-}"

usage_common() {
  cat <<'EOF'
    --prefix <dir>  Install prefix of the comm-only bundle. <prefix>/lib must
                    hold the plugin .so files (from -DBUNDLE=comm-only).
    --hub <file>    Absolute path to the mavlink_hub executable built by the
                    bundle, e.g.
                    build-comm-only/_deps/mavlink_hub/src/mavlink_hub-build/mavlink_hub
EOF
}

# Create (once, in the CURRENT shell) the shared temp dir. MUST be called as a
# plain command (`mhp_init_tmpdir`), NOT via `$()` — a command substitution runs
# in a subshell where the assignment would be lost. Callers read the path with
# `"$(mhp_test_tmpdir)"`, which only echoes the global.
mhp_init_tmpdir() {
  if [ -z "${MHP_TEST_TMPDIR:-}" ]; then
    MHP_TEST_TMPDIR="$(mktemp -d "${TMPDIR:-/tmp}/mhp-comm-only.XXXXXX")"
  fi
}

# Print the shared temp dir (requires mhp_init_tmpdir to have run in the parent).
mhp_test_tmpdir() {
  printf '%s\n' "${MHP_TEST_TMPDIR:-}"
}

# Install an EXIT cleanup trap that removes the temp dir this runner created
# (unless MHP_TEST_TMPDIR was set by the caller, in which case it is left alone).
# If MHP_TEST_EXTRA_TEARDOWN names a function, it is run first — runners use it
# to kill their socat/hub children on every exit path (including Ctrl-C).
mhp_test_cleanup_on_exit() {
  local override=""
  [ -n "${MHP_TEST_TMPDIR:-}" ] && override=1
  mhp_init_tmpdir
  local tmpdir="$MHP_TEST_TMPDIR"
  local pre=""
  if [ -n "${MHP_TEST_EXTRA_TEARDOWN:-}" ]; then
    pre="${MHP_TEST_EXTRA_TEARDOWN}; "
  fi
  if [ -n "$override" ]; then
    trap "${pre}exit \$?" EXIT
  else
    trap "${pre}rm -rf \"$tmpdir\"; exit \$?" EXIT
  fi
}

# Render a template by substituting <KEY> placeholders.
# mhp_render_template <template-file> <out-file> KEY=value [KEY=value...]
mhp_render_template() {
  local template="$1"; shift
  local out="$1"; shift
  local kv key value sed_expr=""
  for kv in "$@"; do
    key="${kv%%=*}"
    value="${kv#*=}"
    # Escape backslashes and ampersands for use in a sed replacement.
    value=$(printf '%s' "$value" | sed 's/[&|]/\\&/g')
    sed_expr="${sed_expr}s|<${key}>|${value}|g;"
  done
  sed "$sed_expr" "$template" > "$out"
}

# Build a runnable app config for one hub role. Writes to $MHP_APP_CONFIG
# (in the temp dir) pointing at the rendered $PLAN. Sets the MHP_APP_CONFIG var.
# Requires PREFIX (for plugin paths) and a rendered plan path.
# mhp_write_app_config <rendered-plan-path>
mhp_write_app_config() {
  local plan_path="$1"
  mhp_init_tmpdir
  MHP_APP_CONFIG="$MHP_TEST_TMPDIR/app_config.json"
  mhp_render_template \
    "$MHP_TEST_RESOURCES_DIR/app_config.json" \
    "$MHP_APP_CONFIG" \
    "PREFIX=$PREFIX" \
    "PLAN=$plan_path"
}

# Launch one mavlink_hub instance in the foreground (its TUI is observable) with
# the given rendered plan. Set MHP_APP_BACKGROUND=1 to run it in the background
# instead (its TUI is not observed). Prints instructions as it goes.
# mhp_launch_hub "role label" <rendered-plan-path>
mhp_launch_hub() {
  local label="$1"
  local plan_path="$2"
  local log
  mhp_init_tmpdir
  log="$MHP_TEST_TMPDIR/$label.log"
  mhp_write_app_config "$plan_path"
  echo "  * [$label] rendering app config -> $MHP_APP_CONFIG"

  if [ -n "${MHP_APP_BACKGROUND:-}" ]; then
    echo "  * [$label] launching mavlink_hub in the background (sending role)."
    env "LD_LIBRARY_PATH=$PREFIX/lib" "$HUB" -c "$MHP_APP_CONFIG" >"$log" 2>&1 &
    MHP_HUB_PID=$!
    echo "  * [$label] pid $MHP_HUB_PID (log: $log)"
  else
    echo "  * [$label] launching mavlink_hub in the foreground (observing role)."
    echo "  * [$label] Ctrl-C in this terminal to stop everything when done."
    env "LD_LIBRARY_PATH=$PREFIX/lib" "$HUB" -c "$MHP_APP_CONFIG"
  fi
}

# Wait until a regular path / symlink exists, up to N seconds. Used to wait for
# socat's pty links to appear before launching the serial hubs.
# wait_for_path <path> [seconds=10]
wait_for_path() {
  local path="$1"
  local seconds="${2:-10}"
  local i=0
  while [ ! -e "$path" ]; do
    i=$((i + 1))
    if [ "$i" -ge "$((seconds * 5))" ]; then
      echo "ERROR: timed out waiting for '$path' to appear." >&2
      return 1
    fi
    sleep 0.2
  done
  return 0
}
