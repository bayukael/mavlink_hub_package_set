cmake_minimum_required(VERSION 3.13)
project(mavlink_hub_package_set VERSION 0.1.0)

# mavlink_hub_package_set
#
# A multi-bundle CMake superbuild home for the mavlink_hub ecosystem. Each
# "bundle" collects a set of upstream repositories and builds them together,
# in dependency order, into a single install prefix. Pick which bundle to build
# with the -DBUNDLE=<name> cache variable (see README.md for the available
# bundles).

# ---------------------------------------------------------------------------
# Bundle selection
# ---------------------------------------------------------------------------
set(BUNDLE_DIR "${CMAKE_CURRENT_SOURCE_DIR}/bundles")

file(GLOB _bundle_files RELATIVE "${BUNDLE_DIR}" "${BUNDLE_DIR}/*.cmake")
set(AVAILABLE_BUNDLES)
foreach(_bf IN LISTS _bundle_files)
    if(_bf MATCHES "^([A-Za-z0-9_-]+)\.cmake$")
        list(APPEND AVAILABLE_BUNDLES "${CMAKE_MATCH_1}")
    endif()
endforeach()
list(SORT AVAILABLE_BUNDLES)

set(BUNDLE "" CACHE STRING "Which bundle to build (e.g. deps). See bundles/ and README.md.")

if(NOT BUNDLE)
    message(FATAL_ERROR
        "No bundle selected. Configure with: -DBUNDLE=<name>\n"
        "Available bundles: ${AVAILABLE_BUNDLES}")
endif()

if(NOT EXISTS "${BUNDLE_DIR}/${BUNDLE}.cmake")
    message(FATAL_ERROR
        "Unknown bundle '${BUNDLE}'. Expected a file ${BUNDLE_DIR}/${BUNDLE}.cmake.\n"
        "Available bundles: ${AVAILABLE_BUNDLES}")
endif()

message(STATUS "Configuring bundle: ${BUNDLE}")
include("${BUNDLE_DIR}/${BUNDLE}.cmake")

# ---------------------------------------------------------------------------
# Per-bundle package manifest.
#
# A bundle that ships a self-contained runtime package describes it in
# cmake/packages/<bundle>.cmake: the resource/template directory, the runtime
# library allowlist, the plugin list, the configs and user plans to generate,
# the launcher and the README. The one engine in cmake/make_runtime_package.cmake
# assembles the package from that manifest at install time, so `minimal` and
# `px4_hitl_gz` share the mechanism and only their manifests differ. A bundle
# without a manifest installs no package.
# ---------------------------------------------------------------------------
set(MHP_PACKAGE_ENABLED OFF)
set(MHP_PACKAGE_INSTALL_EXAMPLES ON)
set(MHP_PACKAGE_GAZEBO_RESOURCES_DIR "")
set(MHP_PACKAGE_GZ_ENV "")
set(MHP_PACKAGE_MANIFEST "${CMAKE_CURRENT_SOURCE_DIR}/cmake/packages/${BUNDLE}.cmake")
if(EXISTS "${MHP_PACKAGE_MANIFEST}")
    include("${MHP_PACKAGE_MANIFEST}")
endif()

# ---------------------------------------------------------------------------
# Install this repository's own license into the shared prefix, before the
# runtime package is assembled, so the package engine finds it in
# <prefix>/share/doc/mavlink_hub_package_set/LICENSE along with the licenses the
# bundle's dependencies install for themselves.
# ---------------------------------------------------------------------------
include(GNUInstallDirs)
install(FILES "${CMAKE_CURRENT_SOURCE_DIR}/LICENSE"
    DESTINATION "${CMAKE_INSTALL_DOCDIR}")

# ---------------------------------------------------------------------------
# Install the selected bundle's example resources (app config, UserPlan
# documents) so a bundle consumer can find them under
# <prefix>/share/mavlink_hub_package_set/<bundle>/ . Only the selected bundle's
# resources are installed: a prefix shared by several bundles must not receive
# another bundle's examples. A bundle without a resources/<bundle>/ directory
# ships no examples, and a bundle whose runtime package replaces the examples
# (MHP_PACKAGE_INSTALL_EXAMPLES OFF) installs none.
# ---------------------------------------------------------------------------
set(MHP_BUNDLE_RESOURCES_DIR "${CMAKE_CURRENT_SOURCE_DIR}/resources/${BUNDLE}")
if(MHP_PACKAGE_INSTALL_EXAMPLES AND EXISTS "${MHP_BUNDLE_RESOURCES_DIR}")
    install(DIRECTORY "${MHP_BUNDLE_RESOURCES_DIR}/"
        DESTINATION "share/mavlink_hub_package_set/${BUNDLE}"
        FILES_MATCHING
            PATTERN "*.json"
            PATTERN "*.md")
endif()

# ---------------------------------------------------------------------------
# Self-contained runtime package.
#
# When the bundle has a package manifest, `cmake --install` also assembles its
# runtime package: a small relocatable tree (bin/, lib/, plugins/, gz-plugins/
# when the bundle ships Gazebo plugins, config/, user-plan/, a root launcher, a
# Gazebo environment script when the bundle ships one, and a README) that can be
# copied and run in place. Set -DMHP_PACKAGE_DIR=<dir> to place it elsewhere
# (default: <prefix>/package/<bundle>).
# ---------------------------------------------------------------------------
if(MHP_PACKAGE_ENABLED)
    set(MHP_PACKAGE_DIR "${CMAKE_INSTALL_PREFIX}/package/${BUNDLE}" CACHE PATH
        "Directory of the ${BUNDLE}-bundle runtime package (default: <prefix>/package/${BUNDLE})")
    get_filename_component(MHP_PACKAGE_DIR_ABS "${MHP_PACKAGE_DIR}" ABSOLUTE
        BASE_DIR "${CMAKE_INSTALL_PREFIX}")
    message(STATUS "Runtime package directory (${BUNDLE}): ${MHP_PACKAGE_DIR_ABS}")
    install(CODE "
        set(MHP_PREFIX \"${CMAKE_INSTALL_PREFIX}\")
        set(MHP_PACKAGE_DIR \"${MHP_PACKAGE_DIR_ABS}\")
        set(MHP_PACKAGE_NAME \"${BUNDLE}\")
        set(MHP_PACKAGE_RESOURCES_DIR \"${MHP_PACKAGE_RESOURCES_DIR}\")
        set(MHP_PACKAGE_LIBRARY_PATTERNS \"${MHP_PACKAGE_LIBRARY_PATTERNS}\")
        set(MHP_PACKAGE_PLUGIN_FILES \"${MHP_PACKAGE_PLUGIN_FILES}\")
        set(MHP_PACKAGE_GZ_PLUGIN_FILES \"${MHP_PACKAGE_GZ_PLUGIN_FILES}\")
        set(MHP_PACKAGE_CONFIGS \"${MHP_PACKAGE_CONFIGS}\")
        set(MHP_PACKAGE_USER_PLANS \"${MHP_PACKAGE_USER_PLANS}\")
        set(MHP_PACKAGE_LAUNCHER \"${MHP_PACKAGE_LAUNCHER}\")
        set(MHP_PACKAGE_GAZEBO_RESOURCES_DIR \"${MHP_PACKAGE_GAZEBO_RESOURCES_DIR}\")
        set(MHP_PACKAGE_GZ_ENV \"${MHP_PACKAGE_GZ_ENV}\")
        set(MHP_PACKAGE_LICENSE_SPDX \"${MHP_PACKAGE_LICENSE_SPDX}\")
        set(MHP_PACKAGE_README \"${MHP_PACKAGE_README}\")
        include(\"${CMAKE_CURRENT_SOURCE_DIR}/cmake/make_runtime_package.cmake\")
    ")
endif()
