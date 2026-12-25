#!/bin/sh
#
# PX4 startup script for the px4_hitl_gz test kit's `px4_sitl` mode.
#
# PX4 runs it as `/bin/sh <this file> <instance>` from /opt/px4-sitl, with the
# image's bin/ on PATH, so `. px4-alias.sh` inside rcS resolves and ${R} is
# /opt/px4-sitl/. It runs PX4's own POSIX startup unchanged and only adds the
# parameter dump, because that script owns module start-up order and the
# airframe defaults, and duplicating any of it here would drift.
#
# The dump is taken once, after the airframe's defaults are applied and before
# the run starts moving, and lands in the report beside the console log: the
# loop's sensor and arming behaviour depends on parameters, so a later run has
# to be able to tell what this one used. QGC-side parameter changes stay the
# tester's note in observations.txt.
#
# This file is mounted read-only, not baked into the image: editing it needs no
# rebuild of the PX4 image.

# These files exist only inside PX4's install, not in this repository, so the
# checker cannot follow them; they are PX4's, not ours to change.
#
# rcS is sourced, not executed, so the aliases it defines stay in this shell and
# the modules it starts are this process's. It is given by path, relative to the
# working directory PX4 is started in (/opt/px4-sitl, the image's WORKDIR), and
# it sources px4-alias.sh itself; sourcing that first would map `set` to a
# function and break rcS's own `set +e`.
# shellcheck disable=SC1091
. etc/init.d-posix/rcS # PX4's own POSIX startup, unchanged

if [ -n "${PX4_HITL_GZ_REPORT_DIR:-}" ]; then
	param show -a > "${PX4_HITL_GZ_REPORT_DIR}/px4-params.txt" 2>&1
fi

exit 0
