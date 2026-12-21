# Package manifest — the `px4_hitl_gz` bundle.
#
# Included by the top-level CMakeLists.txt when -DBUNDLE=px4_hitl_gz. It feeds
# cmake/make_runtime_package.cmake, the one engine every bundle's runtime package
# is assembled with; the bundle-specific choices live here.
#
#     <prefix>/package/px4_hitl_gz/
#     ├── mavlink_hub             launcher
#     ├── bin/mavlink_hub
#     ├── lib/                    the hub's runtime libraries
#     ├── plugins/                the three agent plugins and two transports
#     ├── config/default.json     applies user-plan/serial.json
#     ├── config/udp.json         applies user-plan/udp.json
#     ├── user-plan/serial.json   PX4 HITL over serial/USB
#     ├── user-plan/udp.json      PX4 HITL over UDP
#     └── README.md
#
# No gz-plugins/ and no model or world yet: those arrive with the Gazebo converter
# and the demo world, which install into gz-plugins/ and share/gazebo-resources/.
# The launcher is hub-only and does not set Gazebo's environment; those variables
# are set in the process that starts Gazebo.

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

# The bundle's agent plugins and transports, by exact file name.
set(MHP_PACKAGE_PLUGIN_FILES
  "libmavlink_hub_heartbeat_generator.so"
  "libmavlink_hub_gz_agent.so"
  "libmavlink_hub_presence_monitor.so"
  "libpendarlab-serial_byte_transport.so"
  "libpendarlab-udp_byte_transport.so"
)

# One config per plan. config/default.json applies the serial plan (the PX4 HITL
# link this bundle is built for); config/udp.json selects the UDP plan instead.
# The templates live under resources/px4_hitl_gz/ and are substituted at install
# time, so the shipped files refer to plugins/ and user-plan/ and to no absolute
# path.
set(MHP_PACKAGE_CONFIGS default udp)
set(MHP_PACKAGE_USER_PLANS serial udp)
set(MHP_PACKAGE_LAUNCHER "mavlink_hub")
set(MHP_PACKAGE_README "README.md")

# The runtime package replaces the old placeholder examples that this bundle used
# to install under <prefix>/share/mavlink_hub_package_set/px4_hitl_gz/, so nothing
# is installed there any more.
set(MHP_PACKAGE_INSTALL_EXAMPLES OFF)
