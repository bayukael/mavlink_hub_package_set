# comm-only.cmake — the communications-only bundle
#
# Aggregates the mavlink_hub app with the real byte_transport plugins and the
# real MAVLink-traffic agents, WITHOUT Gazebo. This is the lean vehicle used to
# reproduce the transport/plugin plumbing for the integration test in test/:
#
#     byte_transport
#        ├──> mavlink_endpoint ──> mavlink_hub_sdk ──> mavlink_hub
#        ├──> udp_byte_transport
#        ├──> mavlink_hub_heartbeat_generator (agent plugin)
#        └──> mavlink_hub_presence_monitor   (agent plugin)
#     serial_device ──> serial_byte_transport
#
# Everything is built together, in dependency order, into the bundle's single
# install prefix. It deliberately omits everything Gazebo: no mavlink_hub_gz_agent
# and no Gazebo system packages. It is the comm-only subset of the px4_hitl bundle
# (bundles/px4_hitl.cmake), which additionally carries the gz_agent and the
# Gazebo/serial full bridge. The two bundles stay in lockstep: every plugin that
# comm-only carries is also carried by px4_hitl.
#
# Built artifacts that are only runtime-loadable plugins (the agent .so files and
# the transport libs) are installed into <prefix>/lib so that mavlink_hub can
# dlopen them; the app config in test/comm-only/resources/ (and the shipped
# resources/px4_hitl/) references them there.

include("${CMAKE_CURRENT_LIST_DIR}/common/MakeDependency.cmake")

# byte_transport — the base transport abstraction. No upstream dependencies.
add_mhp_dependency(byte_transport
    GIT_REPOSITORY https://github.com/bayukael/byte_transport.git
    GIT_TAG main
)

# serial_device — the serial device library (backend for the serial transport).
# No upstream dependencies.
add_mhp_dependency(serial_device
    GIT_REPOSITORY https://github.com/bayukael/serial_device.git
    GIT_TAG main
)

# mavlink_endpoint — MAVLink message send/receive over byte_transport.
# Depends on byte_transport's installed package (PendarlabByteTransport).
# Its external/mavlink submodule is declared over SSH upstream, so we override
# it to the public HTTPS URL so the bundle can be fetched and built anonymously.
add_mhp_dependency(mavlink_endpoint
    GIT_REPOSITORY https://github.com/bayukael/mavlink_endpoint.git
    # Pinned to the MHS-18 fix that makes removeListener() wait for in-flight
    # listener callbacks, removing the presence_monitor teardown crash.
    GIT_TAG 05dc472e1b93a789a9813800b1625cfc6fd4f37e
    DEPENDS byte_transport
    INIT_SUBMODULES "external/mavlink:https://github.com/mavlink/c_library_v2.git"
)

# mavlink_hub_sdk — the mavlink_hub Agent interface, built on mavlink_endpoint.
add_mhp_dependency(mavlink_hub_sdk
    GIT_REPOSITORY https://github.com/bayukael/mavlink_hub_sdk.git
    GIT_TAG main
    DEPENDS mavlink_endpoint
)

# udp_byte_transport — byte_transport over UDP (the PX4/QGC autopilot-ground link).
# Depends on byte_transport's installed package.
add_mhp_dependency(udp_byte_transport
    GIT_REPOSITORY https://github.com/bayukael/udp_byte_transport.git
    GIT_TAG main
    DEPENDS byte_transport
)

# serial_byte_transport — byte_transport over serial (the Pixhawk serial/USB link).
# Depends on byte_transport and serial_device's installed packages.
add_mhp_dependency(serial_byte_transport
    GIT_REPOSITORY https://github.com/bayukael/serial_byte_transport.git
    GIT_TAG main
    DEPENDS byte_transport serial_device
)

# mavlink_hub — the runnable mavlink_hub CLI application. It discovers the
# dependency libraries above through the shared install prefix
# (CMAKE_PREFIX_PATH), and builds the mavlink_hub executable via its activated
# main target. Its CLI11, FTXUI and jsoncons dependencies are vendored inside
# the repository, so no separate submodule handling is needed. The repository's
# CMakeLists.txt defines no install rules, so we disable the ExternalProject
# install step; the runnable executable is produced in the bundle's build tree
# and run from there.
add_mhp_dependency(mavlink_hub
    GIT_REPOSITORY https://github.com/bayukael/mavlink_hub.git
    GIT_TAG main
    DEPENDS mavlink_hub_sdk
    SKIP_INSTALL
)

# mavlink_hub_heartbeat_generator — an mavlink_hub Agent plugin that periodically
# emits MAVLink HEARTBEAT messages to the connected MAVLink endpoints (needed for
# PX4 to recognize a transport as carrying a MAVLink device, and the traffic
# source for the comm-only loopback test). It builds against the installed SDK and
# has no install rules, so INSTALL_COPY places the plugin .so into <prefix>/lib
# where mavlink_hub's app config can dlopen it.
add_mhp_dependency(mavlink_hub_heartbeat_generator
    GIT_REPOSITORY https://github.com/bayukael/mavlink_hub_heartbeat_generator.git
    GIT_TAG main
    DEPENDS mavlink_hub_sdk
    INSTALL_COPY libmavlink_hub_heartbeat_generator.so
)

# mavlink_hub_presence_monitor — an mavlink_hub Agent plugin that listens to a
# MAVLink endpoint and reports the per-SYS_ID incoming message frequency. It is
# the observer in the comm-only loopback test (it sees the heartbeat_generator's
# SYS_ID) and the real-hardware check (it sees the PX4's SYS_ID). It builds against
# the installed SDK and has no install rules, so INSTALL_COPY places the plugin
# .so into <prefix>/lib.
add_mhp_dependency(mavlink_hub_presence_monitor
    GIT_REPOSITORY https://github.com/bayukael/mavlink_hub_presence_monitor.git
    GIT_TAG main
    DEPENDS mavlink_hub_sdk
    INSTALL_COPY libmavlink_hub_presence_monitor.so
)
