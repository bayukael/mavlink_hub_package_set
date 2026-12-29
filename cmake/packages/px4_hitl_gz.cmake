# Package manifest — the `px4_hitl_gz` bundle.
#
# Included by the top-level CMakeLists.txt when -DBUNDLE=px4_hitl_gz. It feeds
# cmake/make_runtime_package.cmake, the one engine every bundle's runtime package
# is assembled with; the bundle-specific choices live here.
#
#     <prefix>/package/px4_hitl_gz/
#     ├── mavlink_hub             launcher
#     ├── gz-env.sh               source this before starting Gazebo
#     ├── bin/mavlink_hub
#     ├── lib/                    the hub's runtime libraries
#     ├── plugins/                the three agent plugins and two transports
#     ├── gz-plugins/             the Gazebo actuator converter plugin
#     ├── config/default.json     applies user-plan/serial.json
#     ├── config/udp.json         applies user-plan/udp.json
#     ├── user-plan/serial.json   PX4 HITL over serial/USB
#     ├── user-plan/udp.json      PX4 HITL over UDP
#     ├── share/gazebo-resources/ the demo model family and the world
#     ├── LICENSES/               the bundled projects' notices and their map
#     └── README.md
#
# The Gazebo resources are the demo `x500_gimbal` model family and the `default`
# world; see resources/px4_hitl_gz/gazebo-resources/README.md for their upstream
# and for every local deviation. They are data that the process starting Gazebo
# points GZ_SIM_RESOURCE_PATH at (gz-env.sh does exactly that), not something
# either the hub or the launcher loads. The launcher is hub-only and does not set
# Gazebo's environment; gz-env.sh is what prepares the process that starts
# Gazebo.

set(MHP_PACKAGE_ENABLED ON)
set(MHP_PACKAGE_NAME "px4_hitl_gz")
set(MHP_PACKAGE_RESOURCES_DIR "${CMAKE_CURRENT_SOURCE_DIR}/resources/px4_hitl_gz")

# Runtime libraries: the hub's internal libraries, its SDK/endpoint/
# byte_transport dependencies, and libpendarlab-serial_device (the runtime
# dependency of the serial transport). The plugin .so files are not matched here;
# they are shipped under plugins/ (see below), so a prefix shared with another
# bundle cannot leak that bundle's plugins into lib/.
set(MHP_PACKAGE_LIBRARY_PATTERNS
  "libpendarlab-mavlink_hub_*.so*"
  "libmavlink_hub_sdk.so*"
  "libpendarlab-mavlink_endpoint.so*"
  "libpendarlab-byte_transport.so*"
  "libpendarlab-serial_device.so*"
)

# The bundle's agent plugins and transports, by exact file name. mavlink_hub
# dlopens these from plugins/ through its config, so they are not searchable by
# Gazebo.
set(MHP_PACKAGE_PLUGIN_FILES
  "libmavlink_hub_heartbeat_generator.so"
  "libmavlink_hub_gz_agent.so"
  "libmavlink_hub_presence_monitor.so"
  "libpendarlab-serial_byte_transport.so"
  "libpendarlab-udp_byte_transport.so"
)

# The Gazebo-side actuator converter, by exact file name, shipped under
# gz-plugins/. Gazebo discovers that directory through GZ_SIM_SYSTEM_PLUGIN_PATH
# (which gz-env.sh exports) and loads the library only where a world's <plugin>
# element names it. The repository installs a plain, unversioned
# libpendarlab-gz_double_v_bridge.so into <prefix>/lib, so the plain file is all
# that is shipped: no soname chain, and its headers stay in the prefix, not in
# the package.
set(MHP_PACKAGE_GZ_PLUGIN_FILES
  "libpendarlab-gz_double_v_bridge.so"
)

# The sourceable Gazebo environment script: it roots GZ_SIM_SYSTEM_PLUGIN_PATH at
# gz-plugins/ and GZ_SIM_RESOURCE_PATH at share/gazebo-resources/models (where the
# demo model family and world are installed) and is copied as a program so it
# stays executable.
set(MHP_PACKAGE_GZ_ENV "gz-env.sh")

# One config per plan. config/default.json applies the serial plan (the PX4 HITL
# link this bundle is built for); config/udp.json selects the UDP plan instead.
# The templates live under resources/px4_hitl_gz/ and are substituted at install
# time, so the shipped files refer to plugins/ and user-plan/ and to no absolute
# path.
set(MHP_PACKAGE_CONFIGS default udp)
set(MHP_PACKAGE_USER_PLANS serial udp)
set(MHP_PACKAGE_LAUNCHER "mavlink_hub")
set(MHP_PACKAGE_README "README.md")

# SPDX identifier of the license every project in this ecosystem carries. The
# engine names the texts it collects from <prefix>/share/doc/*/LICENSE after it,
# so the package's LICENSES/ directory is readable without opening the files.
set(MHP_PACKAGE_LICENSE_SPDX "BSD-3-Clause")

# The bundle's Gazebo models and worlds, copied verbatim into
# share/gazebo-resources/ in the package. This is the only content the package
# puts under share/: Gazebo resolves its `model://` includes from that directory
# (the models/ subdirectory, to be exact) through GZ_SIM_RESOURCE_PATH, and the
# engine's guard rejects any shipped text file that still names the install
# prefix.
set(MHP_PACKAGE_GAZEBO_RESOURCES_DIR
  "${CMAKE_CURRENT_SOURCE_DIR}/resources/px4_hitl_gz/gazebo-resources")

# The runtime package replaces the old placeholder examples that this bundle used
# to install under <prefix>/share/mavlink_hub_package_set/px4_hitl_gz/, so nothing
# is installed there any more.
set(MHP_PACKAGE_INSTALL_EXAMPLES OFF)
