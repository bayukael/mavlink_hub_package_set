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
# Install the selected bundle's example resources (app config, UserPlan
# documents) so a bundle consumer can find them under
# <prefix>/share/mavlink_hub_package_set/<bundle>/ . Only the selected bundle's
# resources are installed: a prefix shared by several bundles must not receive
# another bundle's examples. A bundle without a resources/<bundle>/ directory
# ships no examples.
#
# resources/minimal/ doubles as the source of the minimal bundle's runtime
# package (see the package block below); its JSON files are also installed as
# example resources here.
#
# The px4_hitl_gz app config uses a <PREFIX> placeholder for the plugin .so paths
# and the plan path; substitute the real install prefix at runtime (see
# resources/px4_hitl_gz/README.md).
# ---------------------------------------------------------------------------
set(MHP_BUNDLE_RESOURCES_DIR "${CMAKE_CURRENT_SOURCE_DIR}/resources/${BUNDLE}")
if(EXISTS "${MHP_BUNDLE_RESOURCES_DIR}")
    install(DIRECTORY "${MHP_BUNDLE_RESOURCES_DIR}/"
        DESTINATION "share/mavlink_hub_package_set/${BUNDLE}"
        FILES_MATCHING
            PATTERN "*.json"
            PATTERN "*.md")
endif()

# ---------------------------------------------------------------------------
# Self-contained runtime package (minimal bundle only).
#
# The minimal bundle installs the real hub executable and its libraries into
# the prefix, and this step turns them into a small relocatable tree that can
# be copied and run in place: bin/, lib/, plugins/, config/, user-plan/, a root
# launcher, and a README. Set -DMHP_PACKAGE_DIR=<dir> to place it elsewhere
# (default: <prefix>/package/minimal).
# ---------------------------------------------------------------------------
if(BUNDLE STREQUAL "minimal")
    set(MHP_PACKAGE_DIR "${CMAKE_INSTALL_PREFIX}/package/minimal" CACHE PATH
        "Directory of the minimal-bundle runtime package (default: <prefix>/package/minimal)")
    get_filename_component(MHP_PACKAGE_DIR_ABS "${MHP_PACKAGE_DIR}" ABSOLUTE
        BASE_DIR "${CMAKE_INSTALL_PREFIX}")
    message(STATUS "Minimal-bundle runtime package directory: ${MHP_PACKAGE_DIR_ABS}")
    install(CODE "
        set(MHP_PREFIX \"${CMAKE_INSTALL_PREFIX}\")
        set(MHP_PACKAGE_DIR \"${MHP_PACKAGE_DIR_ABS}\")
        set(MHP_RESOURCES_DIR \"${CMAKE_CURRENT_SOURCE_DIR}/resources/minimal\")
        include(\"${CMAKE_CURRENT_SOURCE_DIR}/cmake/make_minimal_package.cmake\")
    ")
endif()
