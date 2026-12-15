# make_minimal_package.cmake
#
# Assembles the self-contained runtime package of the `minimal` bundle. It runs
# at `cmake --install` time (the top-level CMakeLists.txt includes it only for
# -DBUNDLE=minimal) and turns the installed prefix into a small relocatable tree:
#
#     <package>/
#     ├── bin/mavlink_hub            the installed hub executable
#     ├── lib/                       the hub's runtime libraries, allowlisted
#     ├── plugins/                   empty for the minimal bundle
#     ├── config/default.json        default application config
#     ├── user-plan/default.json     default user plan
#     ├── mavlink_hub                launcher
#     └── README.md
#
# Expected input variables (provided by the including install(CODE) block):
#   MHP_PREFIX         install prefix the bundle installed into
#   MHP_PACKAGE_DIR    destination package directory
#   MHP_RESOURCES_DIR  resources/minimal in the package-set source tree
#
# The package directory is cleared first and nothing outside it is written, so
# re-running install produces the same tree. Development content from the prefix
# (headers, CMake package configs, static libraries, test/mock libraries, example
# resources) is deliberately not copied.

foreach(_required MHP_PREFIX MHP_PACKAGE_DIR MHP_RESOURCES_DIR)
  if(NOT ${_required})
    message(FATAL_ERROR "make_minimal_package.cmake: ${_required} is not set")
  endif()
endforeach()

get_filename_component(_prefix "${MHP_PREFIX}" ABSOLUTE)
get_filename_component(_package "${MHP_PACKAGE_DIR}" ABSOLUTE)

# Refuse to clear anything that could destroy the prefix (or a parent of it) or
# the filesystem root.
if(_package STREQUAL "/" OR _package STREQUAL "${_prefix}")
  message(FATAL_ERROR
    "Refusing to build the package in '${_package}': it is the filesystem root "
    "or the install prefix itself. Choose another MHP_PACKAGE_DIR.")
endif()
string(FIND "${_prefix}/" "${_package}/" _package_is_prefix_ancestor)
if(NOT _package_is_prefix_ancestor EQUAL -1)
  message(FATAL_ERROR
    "Refusing to build the package in '${_package}': it is a parent of the "
    "install prefix '${_prefix}'. Choose another MHP_PACKAGE_DIR.")
endif()

# ---------------------------------------------------------------------------
# The installed hub executable.
# ---------------------------------------------------------------------------
set(_hub "${_prefix}/bin/mavlink_hub")
if(NOT EXISTS "${_hub}")
  message(FATAL_ERROR
    "Cannot build the minimal package: '${_hub}' does not exist. Build the "
    "minimal bundle first (cmake --build), then install.")
endif()

# ---------------------------------------------------------------------------
# Runtime libraries: an explicit allowlist, never <prefix>/lib/*.so*. The
# version wildcards keep the versioned sonames and the unversioned symlinks;
# matching specific library families keeps a prefix shared with another bundle
# (plugins, transports) from leaking into the package.
# ---------------------------------------------------------------------------
set(_library_patterns
  "libpendarlab-mavlink_hub_*.so*"
  "libmavlink_hub_sdk.so*"
  "libpendarlab-mavlink_endpoint.so*"
  "libpendarlab-byte_transport.so*"
)

set(_libraries)
foreach(_pattern IN LISTS _library_patterns)
  file(GLOB _matches "${_prefix}/lib/${_pattern}")
  if(NOT _matches)
    message(FATAL_ERROR
      "Cannot build the minimal package: no library matches "
      "'${_prefix}/lib/${_pattern}'. Rebuild the minimal bundle.")
  endif()
  list(APPEND _libraries ${_matches})
endforeach()
list(REMOVE_DUPLICATES _libraries)

# ---------------------------------------------------------------------------
# Assemble the package. Clear it first so regeneration is idempotent.
# ---------------------------------------------------------------------------
file(REMOVE_RECURSE "${_package}")
foreach(_dir bin lib plugins config user-plan)
  file(MAKE_DIRECTORY "${_package}/${_dir}")
endforeach()

# The hub executable keeps its executable bit.
file(INSTALL DESTINATION "${_package}/bin" TYPE EXECUTABLE FILES "${_hub}")

# file(INSTALL) copies symlinks as symlinks (unlike `cmake -E copy`), so the
# soname chain lib<name>.so -> lib<name>.so.<major> -> lib<name>.so.<version>
# survives.
file(INSTALL DESTINATION "${_package}/lib" TYPE SHARED_LIBRARY FILES ${_libraries})

# Bundle resources: default config, default user plan, launcher, README.
file(INSTALL DESTINATION "${_package}/config" TYPE FILE
  FILES "${MHP_RESOURCES_DIR}/config/default.json")
file(INSTALL DESTINATION "${_package}/user-plan" TYPE FILE
  FILES "${MHP_RESOURCES_DIR}/user-plan/default.json")
file(INSTALL DESTINATION "${_package}" TYPE PROGRAM
  FILES "${MHP_RESOURCES_DIR}/mavlink_hub")
file(INSTALL DESTINATION "${_package}" TYPE FILE
  FILES "${MHP_RESOURCES_DIR}/README.md")

message(STATUS "Installed the minimal-bundle runtime package: ${_package}")
