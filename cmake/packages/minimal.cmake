# Package manifest — the `minimal` bundle.
#
# Included by the top-level CMakeLists.txt when -DBUNDLE=minimal. It feeds
# cmake/make_runtime_package.cmake, the one engine every bundle's runtime package
# is assembled with; the bundle-specific choices live here.
#
# The minimal package keeps exactly the tree and behaviour MHS-19 introduced:
#
#     <prefix>/package/minimal/
#     ├── mavlink_hub             launcher
#     ├── bin/mavlink_hub
#     ├── lib/                    the hub's runtime libraries
#     ├── plugins/                empty (the minimal bundle ships no plugins)
#     ├── config/default.json
#     ├── user-plan/default.json
#     ├── LICENSES/               the bundled projects' notices and their map
#     └── README.md

set(MHP_PACKAGE_ENABLED ON)
set(MHP_PACKAGE_NAME "minimal")
set(MHP_PACKAGE_RESOURCES_DIR "${CMAKE_CURRENT_SOURCE_DIR}/resources/minimal")

# Runtime libraries: the hub's internal libraries plus its SDK/endpoint/
# byte_transport dependencies.
set(MHP_PACKAGE_LIBRARY_PATTERNS
  "libpendarlab-mavlink_hub_*.so*"
  "libmavlink_hub_sdk.so*"
  "libpendarlab-mavlink_endpoint.so*"
  "libpendarlab-byte_transport.so*"
)

# No agent or transport plugins in this bundle; plugins/ is created empty.
set(MHP_PACKAGE_PLUGIN_FILES "")

# The default config and default user plan are plain files (not templates) that
# carry no paths, so the engine copies them verbatim.
set(MHP_PACKAGE_CONFIGS default)
set(MHP_PACKAGE_USER_PLANS default)
set(MHP_PACKAGE_LAUNCHER "mavlink_hub")
set(MHP_PACKAGE_README "README.md")

# SPDX identifier of the license every project in this ecosystem carries; the
# engine names the texts it collects from <prefix>/share/doc/*/LICENSE after it.
set(MHP_PACKAGE_LICENSE_SPDX "BSD-3-Clause")

# The minimal bundle's resources are also installed as examples under
# <prefix>/share/mavlink_hub_package_set/minimal/ (unchanged since MHS-19).
set(MHP_PACKAGE_INSTALL_EXAMPLES ON)
