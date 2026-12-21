# Container for the px4_hitl_gz Gazebo demo.
#
# It carries Gazebo Harmonic and nothing from the hub: the demo world and its
# models are mounted from the source tree at run time (see docker-compose.yml),
# so an SDF edit needs no image rebuild. Built from a clean clone: `docker
# compose build` in this directory is all it needs.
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

COPY entrypoint.sh /usr/local/bin/px4-hitl-gz-entrypoint
RUN chmod +x /usr/local/bin/px4-hitl-gz-entrypoint

# The models and worlds are mounted here read-only; the entrypoint points
# GZ_SIM_RESOURCE_PATH at the models directory unless it is already set.
ENV GZ_RESOURCES_ROOT=/gazebo-resources

# Default: the `default` world, headless server, running.
ENTRYPOINT ["/usr/local/bin/px4-hitl-gz-entrypoint"]
CMD ["--headless"]
