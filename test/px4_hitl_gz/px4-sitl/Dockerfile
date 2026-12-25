# PX4 SITL for the px4_hitl_gz test kit's `px4_sitl` mode.
#
# It is a separate image on purpose: a PX4 build is large and slow, and the
# kit's runtime image (the bundle's package plus FakeAutopilot) must stay the
# same for `bridge` and `agent`. Only `px4_sitl` needs this one.
#
# PX4 is taken from the v1.16.2 tag - the immutable release, not the moving
# release/1.16 branch - so every run of the kit uses the same commit. It is
# built for the MAVLink simulator path (px4_sitl_default), which is what the
# kit's `socat` PTY bridge carries; no Gazebo, no PX4 simulator plugins and no
# px4-rc.gzsim are involved. The kit's demo world stays the only Gazebo.
#
# The build context is this directory (test/px4_hitl_gz/px4-sitl/) and it
# contains only this Dockerfile, so the PX4 build shares no layer with the
# kit's image and editing the kit never rebuilds PX4.

FROM ubuntu:22.04 AS builder

# The pinned release. Both the tag and the commit it resolves to are recorded in
# /px4-version.txt below, which every run copies into its report.
ARG PX4_TAG=v1.16.2
ARG PX4_COMMIT=54f0455ffcd755534539a7cf33a09a20bf71d29d

ENV DEBIAN_FRONTEND=noninteractive

# The build requirements: a C++ toolchain, CMake and Ninja, Git for the clone
# and the submodules, and the Python packages PX4's generators need (installed
# from PX4's own Tools/setup/requirements.txt below, so they follow the tag).
RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      build-essential \
      ca-certificates \
      cmake \
      git \
      libssl-dev \
      ninja-build \
      pkg-config \
      python3 \
      python3-dev \
      python3-pip \
      python3-setuptools \
      python3-wheel \
 && rm -rf /var/lib/apt/lists/*

# A shallow clone at the tag is enough to build and keeps the image small; the
# commit is checked below so a moved or wrong tag fails the build instead of
# producing a silently different PX4.
RUN git clone --depth 1 --branch "$PX4_TAG" \
      https://github.com/PX4/PX4-Autopilot.git /px4-src \
 && test "$(git -C /px4-src rev-parse HEAD)" = "$PX4_COMMIT" \
 || { printf 'PX4 %s did not resolve to %s\n' "$PX4_TAG" "$PX4_COMMIT" >&2; exit 1; }

WORKDIR /px4-src

RUN python3 -m pip install --no-cache-dir -r Tools/setup/requirements.txt

# px4_sitl_default is the build PX4's own SITL uses; -j 8 keeps a 16 GB machine
# from swapping while still finishing in a few minutes. The submodules the
# build needs (mavlink, libevents, the XRCE-DDS client) are fetched by PX4's
# build system.
RUN make px4_sitl_default -j 8

# Everything a run needs and nothing of the build tree: the single px4 binary
# with its module symlinks in bin/, and the ROMFS copy in etc/ that the startup
# script is read from. The build's obj/ and rootfs/ are not carried over.
RUN mkdir -p /opt/px4-sitl \
 && cp -a build/px4_sitl_default/bin build/px4_sitl_default/etc /opt/px4-sitl/ \
 && git rev-parse HEAD > /opt/px4-sitl/commit.txt \
 && printf '%s\n' \
      "tag: $PX4_TAG" \
      "commit: $(cat /opt/px4-sitl/commit.txt)" \
      "build: git clone --depth 1 --branch $PX4_TAG https://github.com/PX4/PX4-Autopilot.git" \
      "build: python3 -m pip install -r Tools/setup/requirements.txt" \
      "build: make px4_sitl_default -j 8" \
      "run: ./bin/px4 -d -s <startup script> (from /opt/px4-sitl)" \
      > /opt/px4-sitl/version.txt \
 && rm /opt/px4-sitl/commit.txt

# PX4 SITL links only against the base system's C++ runtime and OpenSSL; it
# needs no build tools, no Python and no Gazebo at run time. The entrypoint waits
# for the kit's listener by reading /proc/net/tcp, so no probe tool is installed:
# a connect probe would consume socat's single accept and leave PX4 nothing.
FROM ubuntu:22.04

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      ca-certificates \
      libssl3 \
 && rm -rf /var/lib/apt/lists/*

COPY --from=builder /opt/px4-sitl /opt/px4-sitl

WORKDIR /opt/px4-sitl

# The console is the run's record, so keep it unbuffered and in the foreground;
# the entrypoint mounts its own scripts and passes them as arguments.
ENTRYPOINT ["/px4-sitl/entrypoint.sh"]
