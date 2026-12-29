# make_runtime_package.cmake
#
# Assembles the self-contained runtime package of one bundle. It runs at
# `cmake --install` time and turns the installed prefix into a small relocatable
# tree that can be copied anywhere and run in place:
#
#     <package>/
#     ├── bin/mavlink_hub            the installed hub executable
#     ├── lib/                       the hub's runtime libraries, allowlisted
#     ├── plugins/                   the bundle's agent and transport plugins
#     ├── gz-plugins/                the bundle's Gazebo system plugins (when any)
#     ├── config/                    generated application configs
#     ├── user-plan/                 generated user plans
#     ├── share/gazebo-resources/    the bundle's Gazebo models and worlds (when
#     │                              the manifest names a resource directory)
#     ├── mavlink_hub                launcher
#     ├── gz-env.sh                  Gazebo environment script (when the manifest
#     │                              names one); sourced, never executed
#     ├── LICENSES/                  the notices of the bundled projects, one file
#     │                              per distinct text, plus the project map
#     └── README.md
#
# One engine serves every bundle: the bundle-specific input comes from a package
# manifest (`cmake/packages/<bundle>.cmake`), which the top-level CMakeLists.txt
# includes and passes on through the `install(CODE)` block. The manifest names the
# source resource directory, the library allowlist, the hub plugin list, the
# Gazebo plugin list, the configs and user plans to generate, the launcher, the
# Gazebo environment script, the Gazebo resource tree when the bundle ships
# models or worlds, and the README.
#
# Expected input variables (passed by the including install(CODE) block):
#   MHP_PREFIX                   install prefix the bundle installed into
#   MHP_PACKAGE_DIR              destination package directory
#   MHP_PACKAGE_NAME             bundle name, for messages only
#   MHP_PACKAGE_RESOURCES_DIR    resources/<bundle> in the package-set source
#   MHP_PACKAGE_LIBRARY_PATTERNS glob patterns, relative to <prefix>/lib
#   MHP_PACKAGE_PLUGIN_FILES     hub plugin file names, relative to <prefix>/lib
#   MHP_PACKAGE_GZ_PLUGIN_FILES  Gazebo plugin file names, relative to <prefix>/lib
#   MHP_PACKAGE_CONFIGS          config names (<name>.json[.in] under config/)
#   MHP_PACKAGE_USER_PLANS       user-plan names (<name>.json[.in] under user-plan/)
#   MHP_PACKAGE_GAZEBO_RESOURCES_DIR
#                                Gazebo resource tree to copy into
#                                share/gazebo-resources/ (optional)
#   MHP_PACKAGE_LAUNCHER         launcher file name in the resources directory
#   MHP_PACKAGE_GZ_ENV           Gazebo environment script name in the resources
#                                directory (optional)
#   MHP_PACKAGE_LICENSE_SPDX     SPDX identifier of the ecosystem's own license,
#                                used to name the collected texts
#   MHP_PACKAGE_README           README file name in the resources directory
#
# The package directory is cleared first and nothing outside it is written, so
# re-running install produces the same tree. Development content from the prefix
# (headers, CMake package configs, static libraries, test/mock libraries, example
# resources) is deliberately not copied, and only the manifest's allowlists are:
# a prefix shared with another bundle cannot leak that bundle's plugins or
# transports into this package.

foreach(_required MHP_PREFIX MHP_PACKAGE_DIR MHP_PACKAGE_RESOURCES_DIR
    MHP_PACKAGE_LAUNCHER MHP_PACKAGE_README)
  if(NOT ${_required})
    message(FATAL_ERROR "make_runtime_package.cmake: ${_required} is not set")
  endif()
endforeach()

get_filename_component(_prefix "${MHP_PREFIX}" ABSOLUTE)
get_filename_component(_package "${MHP_PACKAGE_DIR}" ABSOLUTE)
if(NOT MHP_PACKAGE_NAME)
  set(MHP_PACKAGE_NAME "${_package}")
endif()

# Refuse to clear anything that could destroy the prefix (or a parent of it) or
# the filesystem root.
if(_package STREQUAL "/" OR _package STREQUAL "${_prefix}")
  message(FATAL_ERROR
    "Refusing to build the ${MHP_PACKAGE_NAME} package in '${_package}': it is "
    "the filesystem root or the install prefix itself. Choose another "
    "MHP_PACKAGE_DIR.")
endif()
string(FIND "${_prefix}/" "${_package}/" _package_is_prefix_ancestor)
if(NOT _package_is_prefix_ancestor EQUAL -1)
  message(FATAL_ERROR
    "Refusing to build the ${MHP_PACKAGE_NAME} package in '${_package}': it is a "
    "parent of the install prefix '${_prefix}'. Choose another MHP_PACKAGE_DIR.")
endif()

# ---------------------------------------------------------------------------
# The installed hub executable.
# ---------------------------------------------------------------------------
set(_hub "${_prefix}/bin/mavlink_hub")
if(NOT EXISTS "${_hub}")
  message(FATAL_ERROR
    "Cannot build the ${MHP_PACKAGE_NAME} package: '${_hub}' does not exist. "
    "Build the ${MHP_PACKAGE_NAME} bundle first (cmake --build), then install.")
endif()

# ---------------------------------------------------------------------------
# Runtime libraries: an explicit allowlist, never <prefix>/lib/*.so*. The
# version wildcards keep the versioned sonames and the unversioned symlinks;
# matching specific library families keeps a prefix shared with another bundle
# (plugins, transports) from leaking into the package.
# ---------------------------------------------------------------------------
set(_libraries)
foreach(_pattern IN LISTS MHP_PACKAGE_LIBRARY_PATTERNS)
  file(GLOB _matches "${_prefix}/lib/${_pattern}")
  if(NOT _matches)
    message(FATAL_ERROR
      "Cannot build the ${MHP_PACKAGE_NAME} package: no library matches "
      "'${_prefix}/lib/${_pattern}'. Rebuild the ${MHP_PACKAGE_NAME} bundle.")
  endif()
  list(APPEND _libraries ${_matches})
endforeach()
list(REMOVE_DUPLICATES _libraries)

# ---------------------------------------------------------------------------
# Assemble the package. Clear it first so regeneration is idempotent, and create
# the layout before anything is copied into it.
# ---------------------------------------------------------------------------
file(REMOVE_RECURSE "${_package}")
foreach(_dir bin lib plugins config user-plan)
  file(MAKE_DIRECTORY "${_package}/${_dir}")
endforeach()
set(_package_plugins "${_package}/plugins")

# ---------------------------------------------------------------------------
# Plugin libraries: exact file names, again never a <prefix>/lib/*.so* glob, and
# required to be present so a manifest typo fails the install instead of silently
# shipping an incomplete package.
#
# Plugins are copied by content (`cmake -E copy` follows symlinks), not through
# `file(INSTALL)`: a transport whose `<name>.so` in the prefix is a versioned
# soname symlink would otherwise be reproduced as a dangling link, because its
# target is not part of the plugin set. The hub dlopens a plugin by path, so the
# plain file name is all that is needed.
# ---------------------------------------------------------------------------
foreach(_plugin IN LISTS MHP_PACKAGE_PLUGIN_FILES)
  if(NOT EXISTS "${_prefix}/lib/${_plugin}")
    message(FATAL_ERROR
      "Cannot build the ${MHP_PACKAGE_NAME} package: '${_prefix}/lib/${_plugin}' "
      "does not exist. Rebuild the ${MHP_PACKAGE_NAME} bundle.")
  endif()
  execute_process(
    COMMAND "${CMAKE_COMMAND}" -E copy
      "${_prefix}/lib/${_plugin}" "${_package_plugins}/${_plugin}"
    RESULT_VARIABLE _plugin_copy_result)
  if(NOT _plugin_copy_result EQUAL 0)
    message(FATAL_ERROR
      "Cannot build the ${MHP_PACKAGE_NAME} package: copying "
      "'${_prefix}/lib/${_plugin}' failed (${_plugin_copy_result}).")
  endif()
endforeach()

# ---------------------------------------------------------------------------
# Gazebo system plugins, in their own directory and from their own list. Two
# lists, because the two loaders are not interchangeable: mavlink_hub dlopens
# plugins/ by path from its config, while Gazebo discovers gz-plugins/ itself
# through GZ_SIM_SYSTEM_PLUGIN_PATH (exported by the package's gz-env.sh). A
# separate destination keeps a hub plugin and a Gazebo plugin that one side must
# not load out of the other's directory. The same hygiene as plugins/ applies:
# exact file names, required, copied by content, idempotent regeneration. The
# directory exists only when the bundle ships plugins for it, so a bundle without
# Gazebo plugins keeps exactly the layout it had.
# ---------------------------------------------------------------------------
if(MHP_PACKAGE_GZ_PLUGIN_FILES)
  set(_package_gz_plugins "${_package}/gz-plugins")
  file(MAKE_DIRECTORY "${_package_gz_plugins}")
  foreach(_gz_plugin IN LISTS MHP_PACKAGE_GZ_PLUGIN_FILES)
    if(NOT EXISTS "${_prefix}/lib/${_gz_plugin}")
      message(FATAL_ERROR
        "Cannot build the ${MHP_PACKAGE_NAME} package: '${_prefix}/lib/${_gz_plugin}' "
        "does not exist. Rebuild the ${MHP_PACKAGE_NAME} bundle.")
    endif()
    execute_process(
      COMMAND "${CMAKE_COMMAND}" -E copy
        "${_prefix}/lib/${_gz_plugin}" "${_package_gz_plugins}/${_gz_plugin}"
      RESULT_VARIABLE _gz_plugin_copy_result)
    if(NOT _gz_plugin_copy_result EQUAL 0)
      message(FATAL_ERROR
        "Cannot build the ${MHP_PACKAGE_NAME} package: copying "
        "'${_prefix}/lib/${_gz_plugin}' failed (${_gz_plugin_copy_result}).")
    endif()
  endforeach()
endif()

# ---------------------------------------------------------------------------
# Gazebo resources: the bundle's models and worlds, when its manifest names a
# tree. Gazebo reads them through GZ_SIM_RESOURCE_PATH, i.e. as data, so the
# tree is a declared copy of a source-tree directory rather than an
# install(DIRECTORY) of something the bundle installed into the prefix. The copy
# runs after the package has been cleared, so regeneration stays idempotent, and
# `cmake -E copy_directory` keeps the mesh/texture layout and the licence files
# exactly as they are in resources/<bundle>/gazebo-resources/.
# ---------------------------------------------------------------------------
if(MHP_PACKAGE_GAZEBO_RESOURCES_DIR)
  if(NOT IS_DIRECTORY "${MHP_PACKAGE_GAZEBO_RESOURCES_DIR}")
    message(FATAL_ERROR
      "Cannot build the ${MHP_PACKAGE_NAME} package: "
      "'${MHP_PACKAGE_GAZEBO_RESOURCES_DIR}' is not a directory.")
  endif()
  execute_process(
    COMMAND "${CMAKE_COMMAND}" -E copy_directory
      "${MHP_PACKAGE_GAZEBO_RESOURCES_DIR}" "${_package}/share/gazebo-resources"
    RESULT_VARIABLE _gazebo_resources_result)
  if(NOT _gazebo_resources_result EQUAL 0)
    message(FATAL_ERROR
      "Cannot build the ${MHP_PACKAGE_NAME} package: copying "
      "'${MHP_PACKAGE_GAZEBO_RESOURCES_DIR}' failed "
      "(${_gazebo_resources_result}).")
  endif()
endif()

# The hub executable keeps its executable bit.
file(INSTALL DESTINATION "${_package}/bin" TYPE EXECUTABLE FILES "${_hub}")
# file(INSTALL) copies symlinks as symlinks (unlike `cmake -E copy`), so the
# soname chain lib<name>.so -> lib<name>.so.<major> -> lib<name>.so.<version>
# survives.
file(INSTALL DESTINATION "${_package}/lib" TYPE SHARED_LIBRARY FILES ${_libraries})

# ---------------------------------------------------------------------------
# Generated files. Each config and user plan comes from the bundle's resources
# directory. A `<name>.json.in` template is substituted; a plain `<name>.json` is
# copied as-is. The substitution injects the package-relative directories, so the
# generated file refers to "plugins/..." and "user-plan/..." and to no absolute
# path or install prefix.
# ---------------------------------------------------------------------------
function(_mhp_generate_file _source_base _destination)
  if(EXISTS "${_source_base}.in")
    set(_template "${_source_base}.in")
  elseif(EXISTS "${_source_base}")
    set(_template "${_source_base}")
  else()
    message(FATAL_ERROR
      "Cannot build the ${MHP_PACKAGE_NAME} package: '${_source_base}.in' or "
      "'${_source_base}' does not exist.")
  endif()
  file(READ "${_template}" _content)
  string(REPLACE "@MHP_PLUGIN_DIR@" "plugins" _content "${_content}")
  string(REPLACE "@MHP_CONFIG_DIR@" "config" _content "${_content}")
  string(REPLACE "@MHP_USER_PLAN_DIR@" "user-plan" _content "${_content}")
  if(_content MATCHES "@MHP_[A-Z_]+@")
    message(FATAL_ERROR
      "Cannot build the ${MHP_PACKAGE_NAME} package: '${_template}' still "
      "contains an unsubstituted placeholder (${CMAKE_MATCH_0}).")
  endif()
  file(WRITE "${_destination}" "${_content}")
endfunction()

set(_generated)
foreach(_config IN LISTS MHP_PACKAGE_CONFIGS)
  set(_destination "${_package}/config/${_config}.json")
  _mhp_generate_file("${MHP_PACKAGE_RESOURCES_DIR}/config/${_config}.json"
    "${_destination}")
  list(APPEND _generated "${_destination}")
endforeach()

foreach(_plan IN LISTS MHP_PACKAGE_USER_PLANS)
  set(_destination "${_package}/user-plan/${_plan}.json")
  _mhp_generate_file("${MHP_PACKAGE_RESOURCES_DIR}/user-plan/${_plan}.json"
    "${_destination}")
  list(APPEND _generated "${_destination}")
endforeach()

# Launcher, Gazebo environment script and README are copied verbatim; they are
# written prefix-free. The launcher and gz-env.sh are programs, so their
# executable bit survives the copy.
file(INSTALL DESTINATION "${_package}" TYPE PROGRAM
  FILES "${MHP_PACKAGE_RESOURCES_DIR}/${MHP_PACKAGE_LAUNCHER}")
if(MHP_PACKAGE_GZ_ENV)
  file(INSTALL DESTINATION "${_package}" TYPE PROGRAM
    FILES "${MHP_PACKAGE_RESOURCES_DIR}/${MHP_PACKAGE_GZ_ENV}")
endif()
file(INSTALL DESTINATION "${_package}" TYPE FILE
  FILES "${MHP_PACKAGE_RESOURCES_DIR}/${MHP_PACKAGE_README}")

# ---------------------------------------------------------------------------
# Licenses. Clause 2 of BSD-3-Clause requires a binary redistribution to
# reproduce the notice, and a package is one: every project the bundle installed
# into the prefix carries its own text at <prefix>/share/doc/<project>/LICENSE
# (each repository's `install(FILES LICENSE DESTINATION ${CMAKE_INSTALL_DOCDIR})`).
# Those directories are also the only component list this engine has, so the same
# glob produces both the notices and their per-project attribution.
#
# One file per distinct text: the ecosystem's repositories ship one byte-identical
# BSD-3-Clause file, so hashing deduplicates them into a single BSD-3-Clause.txt
# instead of twelve copies, while the map in LICENSES/README.md keeps every
# project's attribution. If the texts ever diverge, the hashes split and each
# distinct text keeps its own file, named by SPDX identifier plus a short content
# hash so one text never overwrites another.
# ---------------------------------------------------------------------------
if(NOT MHP_PACKAGE_LICENSE_SPDX)
  message(FATAL_ERROR
    "Cannot build the ${MHP_PACKAGE_NAME} package: MHP_PACKAGE_LICENSE_SPDX is "
    "not set. The manifest must name the SPDX identifier of the license the "
    "bundle's own projects carry.")
endif()

file(GLOB _doc_dirs LIST_DIRECTORIES true "${_prefix}/share/doc/*")
set(_license_hashes)
set(_license_projects)
set(_projects_without_license)
foreach(_doc_dir IN LISTS _doc_dirs)
  if(NOT IS_DIRECTORY "${_doc_dir}")
    continue()
  endif()
  get_filename_component(_project "${_doc_dir}" NAME)
  if(EXISTS "${_doc_dir}/LICENSE")
    file(SHA256 "${_doc_dir}/LICENSE" _hash)
    if(NOT DEFINED _license_source_${_hash})
      set(_license_source_${_hash} "${_doc_dir}/LICENSE")
      list(APPEND _license_hashes "${_hash}")
    endif()
    set(_license_file_of_${_project} "${_hash}")
    list(APPEND _license_projects "${_project}")
  else()
    list(APPEND _projects_without_license "${_project}")
  endif()
endforeach()

# A package that ships binaries without a notice must not be produced at all:
# a dependency that stops installing its license is a distribution defect, not a
# cosmetic gap.
list(LENGTH _license_hashes _license_hash_count)
if(_license_hash_count EQUAL 0)
  message(FATAL_ERROR
    "Cannot build the ${MHP_PACKAGE_NAME} package: no license file found under "
    "'${_prefix}/share/doc/*/LICENSE', so the package would redistribute "
    "binaries without reproducing the notice. Every bundled project must install "
    "its LICENSE into the install prefix "
    "(install(FILES LICENSE DESTINATION \${CMAKE_INSTALL_DOCDIR})).")
endif()

set(_package_licenses "${_package}/LICENSES")
file(MAKE_DIRECTORY "${_package_licenses}")
set(_license_files)
set(_license_single_file)
foreach(_hash IN LISTS _license_hashes)
  if(_license_hash_count EQUAL 1)
    set(_license_filename "${MHP_PACKAGE_LICENSE_SPDX}.txt")
  else()
    string(SUBSTRING "${_hash}" 0 8 _hash_short)
    set(_license_filename "${MHP_PACKAGE_LICENSE_SPDX}-${_hash_short}.txt")
  endif()
  set(_license_filename_of_${_hash} "${_license_filename}")
  file(INSTALL DESTINATION "${_package_licenses}" TYPE FILE
    FILES "${_license_source_${_hash}}"
    RENAME "${_license_filename}")
  set(_license_single_file "${_license_filename}")
  list(APPEND _license_files "${_package_licenses}/${_license_filename}")
endforeach()

# The map is what preserves attribution: a reader needs to know whose terms each
# text is, and which of the bundled projects carries which notice.
list(SORT _license_projects)
set(_licenses_readme "# Licenses

This package reproduces the license notices of the projects the
`${MHP_PACKAGE_NAME}` bundle installed into its build prefix. Each of them installs
its own notice, and the notices are shipped here unchanged, once per distinct
license text.

| Bundled project | License file |
| --- | --- |
")
foreach(_project IN LISTS _license_projects)
  set(_hash "${_license_file_of_${_project}}")
  set(_filename "${_license_filename_of_${_hash}}")
  string(APPEND _licenses_readme
    "| `${_project}` | `${_filename}` |\n")
endforeach()

if(_license_hash_count EQUAL 1)
  string(APPEND _licenses_readme "
Every project in the table installs the same text, so it is shipped once as
`${_license_single_file}`; the table is what records which bundled project it
came from.
")
else()
  string(APPEND _licenses_readme "
Projects that share a file install byte-identical texts; a project with its own
row points at the text it actually installs.
")
endif()

string(APPEND _licenses_readme "
The map is derived from the `share/doc/<project>/LICENSE` files present in the
install prefix, the only component list the package is assembled from. A bundled
project that installs documentation but no license file is therefore listed below
instead of being dropped silently, and one that installs no documentation
directory at all cannot appear. Third-party code vendored into this package
keeps its own notices beside it and is not listed here.
")

if(_projects_without_license)
  list(SORT _projects_without_license)
  set(_without "")
  foreach(_project IN LISTS _projects_without_license)
    if(_without)
      string(APPEND _without ", ")
    endif()
    string(APPEND _without "`${_project}`")
  endforeach()
  string(APPEND _licenses_readme "
These bundled projects installed a documentation directory but no license file,
so no notice of theirs is reproduced here: ${_without}.
")
endif()

set(_licenses_readme_file "${_package_licenses}/README.md")
file(WRITE "${_licenses_readme_file}" "${_licenses_readme}")
list(APPEND _license_files "${_licenses_readme_file}")

# ---------------------------------------------------------------------------
# Guard: no text file in the package may refer to the install prefix, a
# <PREFIX> placeholder, or the build tree. The files checked here are every
# text file the package carries (the launcher, the Gazebo environment script,
# the README, the generated configs and user plans, and -- when the bundle
# ships Gazebo resources -- its SDFs, model configs, README and licence files);
# the binary and library files are not text.
# ---------------------------------------------------------------------------
set(_text_files
  "${_package}/${MHP_PACKAGE_LAUNCHER}"
  "${_package}/${MHP_PACKAGE_README}"
  ${_generated}
  ${_license_files}
)
if(MHP_PACKAGE_GZ_ENV)
  list(APPEND _text_files "${_package}/${MHP_PACKAGE_GZ_ENV}")
endif()
if(MHP_PACKAGE_GAZEBO_RESOURCES_DIR)
  file(GLOB_RECURSE _gazebo_text_files
    "${_package}/share/gazebo-resources/*.sdf"
    "${_package}/share/gazebo-resources/*.config"
    "${_package}/share/gazebo-resources/*.md"
    "${_package}/share/gazebo-resources/LICENSE*")
  list(APPEND _text_files ${_gazebo_text_files})
endif()
foreach(_text_file IN LISTS _text_files)
  file(READ "${_text_file}" _text)
  if(_text MATCHES "<PREFIX>")
    message(FATAL_ERROR
      "Refusing to finish the ${MHP_PACKAGE_NAME} package: '${_text_file}' "
      "contains a <PREFIX> placeholder.")
  endif()
  string(FIND "${_text}" "${_prefix}" _prefix_position)
  if(NOT _prefix_position EQUAL -1)
    message(FATAL_ERROR
      "Refusing to finish the ${MHP_PACKAGE_NAME} package: '${_text_file}' "
      "contains the install prefix '${_prefix}'.")
  endif()
endforeach()

message(STATUS
  "Installed the ${MHP_PACKAGE_NAME}-bundle runtime package: ${_package}")
