# Container for the px4_hitl_gz Gazebo demo.
#
# It carries Gazebo Harmonic and nothing from the hub: the demo world, its models
# and the entrypoint are mounted from the source tree at run time (see
# docker-compose.yml), so an SDF or entrypoint edit needs no image rebuild. Built
# from a clean clone: `docker compose build` in this directory is all it needs.
FROM ubuntu:jammy

ENV DEBIAN_FRONTEND=noninteractive \
    LIBGL_ALWAYS_SOFTWARE=1

# Gazebo Harmonic from the OSRF apt repository.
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
 && rm -rf /var/lib/apt/lists/*

# The entrypoint is not copied in: docker-compose.yml mounts it read-only at the
# path below, so editing it takes effect on the next `up` with no rebuild. The
# image is therefore not standalone - a hand-run `docker run` must mount it too.

# Default: the `default` world, headless server, running.
ENTRYPOINT ["/usr/local/bin/px4-hitl-gz-entrypoint"]
CMD ["--headless"]
