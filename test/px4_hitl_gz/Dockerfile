# Container for the px4_hitl_gz test setup.
#
# Two stages, because the setup ships what a clean clone needs to run it:
#
#   builder  builds the bundle's runtime package and FakeAutopilot from source
#   runtime  Gazebo Harmonic plus those two build products, and nothing else
#
# The build context is the repository root (`context: ../..` in
# docker-compose.yml), because the package is built from the superbuild's own
# inputs. Only `CMakeLists.txt`, `bundles/`, `cmake/` and `resources/` are
# copied before the package build, and `test/px4_hitl_gz/fake-autopilot/` after
# it: an edit to the entrypoint, a script or the README does not invalidate the
# ten-dependency package layer, and an edit to FakeAutopilot invalidates only
# its own layer.
#
# The build needs network access to GitHub, because the superbuild clones the
# ten repositories of the px4_hitl_gz bundle at configure time (all `GIT_TAG
# main`). It also needs the OSRF apt repository, as the runtime stage does.
#
# The entrypoint and the two check scripts are not copied in: docker-compose.yml
# mounts them read-only, so editing them takes effect on the next `up` with no
# rebuild. The image is therefore not standalone - a hand-run `docker run` has
# to mount them too (see README.md).

# --- builder ----------------------------------------------------------------
FROM ubuntu:jammy AS builder

ENV DEBIAN_FRONTEND=noninteractive

# The build requirements of the repository's README: CMake, Ninja, a C++17
# compiler, Git and GoogleTest, plus the Gazebo Harmonic development packages
# that `mavlink_hub_gz_agent` and `gz_double_v_bridge` find with `find_package`
# (gz-cmake3, gz-common5, gz-msgs10, gz-transport13, gz-plugin2, gz-sim8,
# sdformat14). Gazebo itself is never bundled; only its headers and CMake
# packages are needed here.
RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      ca-certificates \
      curl \
      g++ \
      git \
      gnupg \
      libgtest-dev \
      lsb-release \
      cmake \
      ninja-build \
 && curl -sSL https://packages.osrfoundation.org/gazebo.gpg \
      -o /usr/share/keyrings/pkgs-osrf-archive-keyring.gpg \
 && echo "deb [arch=$(dpkg --print-architecture) signed-by=/usr/share/keyrings/pkgs-osrf-archive-keyring.gpg] http://packages.osrfoundation.org/gazebo/ubuntu-stable $(lsb_release -cs) main" \
      > /etc/apt/sources.list.d/gazebo-stable.list \
 && apt-get update \
 && apt-get install -y --no-install-recommends \
      libgz-cmake3-dev \
      libgz-common5-dev \
      libgz-msgs10-dev \
      libgz-plugin2-dev \
      libgz-sim8-dev \
      libgz-transport13-dev \
      libsdformat14-dev \
 && rm -rf /var/lib/apt/lists/*

WORKDIR /src

# `mavlink_endpoint` declares its `external/mavlink` submodule over SSH
# (git@github.com:mavlink/c_library_v2.git) upstream, and ExternalProject clones
# a repository's submodules during the download step, before the bundle's
# HTTPS-mapping patch can rewrite it. A clean clone must build without an SSH key,
# so rewrite that form to HTTPS for every git operation in this stage; the
# repository URLs in bundles/ are already HTTPS.
RUN git config --global url."https://github.com/".insteadOf "git@github.com:"

# The superbuild inputs only. This layer is the expensive one.
COPY CMakeLists.txt ./
COPY bundles/ bundles/
COPY cmake/ cmake/
COPY resources/ resources/

# The documented clean-clone recipe, with the install prefix the kit expects:
# `cmake --install` assembles the bundle's self-contained runtime package under
# <prefix>/package/px4_hitl_gz, and leaves the development files (headers,
# lib/cmake) beside it for FakeAutopilot's find_package calls below.
RUN cmake -S . -B build -G Ninja -DBUNDLE=px4_hitl_gz -DCMAKE_INSTALL_PREFIX=/opt/prefix \
 && cmake --build build \
 && cmake --install build

# FakeAutopilot is its own small CMake project, built against the development
# install prefix above. It is deliberately not part of the bundle build, so a
# FakeAutopilot edit does not rebuild the package.
COPY test/px4_hitl_gz/fake-autopilot/ fake-autopilot/
RUN cmake -S fake-autopilot -B fake-autopilot-build -G Ninja -DCMAKE_PREFIX_PATH=/opt/prefix \
 && cmake --build fake-autopilot-build

# --- runtime ----------------------------------------------------------------
FROM ubuntu:jammy

ENV DEBIAN_FRONTEND=noninteractive \
    LIBGL_ALWAYS_SOFTWARE=1

# Gazebo Harmonic from the OSRF apt repository. socat is for px4_sitl: it turns
# PX4's TCP simulator link into the PTY the hub's serial endpoint opens, and it
# has to run in this container because a PTY is not shared between containers.
RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      ca-certificates \
      curl \
      gnupg \
      lsb-release \
 && curl -sSL https://packages.osrfoundation.org/gazebo.gpg \
      -o /usr/share/keyrings/pkgs-osrf-archive-keyring.gpg \
 && echo "deb [arch=$(dpkg --print-architecture) signed-by=/usr/share/keyrings/pkgs-osrf-archive-keyring.gpg] http://packages.osrfoundation.org/gazebo/ubuntu-stable $(lsb_release -cs) main" \
      > /etc/apt/sources.list.d/gazebo-stable.list \
 && apt-get update \
 && apt-get install -y --no-install-recommends \
      gz-harmonic \
      libgl1-mesa-dri \
      socat \
      util-linux \
 && rm -rf /var/lib/apt/lists/*

# The delivered artifact: the bundle's runtime package, the way a consumer
# receives it (bin/, lib/, plugins/, gz-plugins/, config/, share/). It is the
# default package root, `/px4_hitl_gz`; a developer's local package is mounted
# beside it at `/px4_hitl_gz-override` and selected by the entrypoint.
COPY --from=builder /opt/prefix/package/px4_hitl_gz/ /px4_hitl_gz/
# FakeAutopilot has no RUNPATH (see its CMakeLists): the container supplies the
# package's lib/ through LD_LIBRARY_PATH when it starts the binary.
COPY --from=builder /src/fake-autopilot-build/fake-autopilot /usr/local/bin/fake-autopilot

# The `default` world, headless server, running.
ENTRYPOINT ["/usr/local/bin/px4-hitl-gz-entrypoint"]
CMD ["--headless"]
