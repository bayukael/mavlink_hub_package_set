# mavlink_hub_package_set

A multi-bundle CMake superbuild home for the **mavlink_hub** ecosystem.

`mavlink_hub` is built from several separate repositories. `mavlink_hub_package_set`
collects them into reusable **bundles**: each bundle groups a set of upstream
repositories and builds them together, in dependency order, into a single install
prefix. A user picks which bundle to build with `-DBUNDLE=<name>`.

## Layout

```
mavlink_hub_package_set/
├── CMakeLists.txt          # reads -DBUNDLE=<name>; includes bundles/<name>.cmake
├── bundles/
│   ├── deps.cmake          # the mavlink_hub dependencies bundle (-DBUNDLE=deps)
│   ├── minimal.cmake       # the minimal mavlink_hub bundle (-DBUNDLE=minimal)
│   ├── comm-only.cmake     # the communications-only bundle (-DBUNDLE=comm-only)
│   ├── px4_hitl_gz.cmake   # the PX4 HITL plugin bundle (-DBUNDLE=px4_hitl_gz)
│   └── common/             # helpers shared by bundles
│       ├── MakeDependency.cmake    # wraps a repo as an ExternalProject
│       └── init_submodules.cmake   # best-effort submodule init (HTTPS override)
├── cmake/
│   ├── make_runtime_package.cmake  # the one engine that assembles a bundle's package
│   └── packages/
│       ├── minimal.cmake   # package manifest of the minimal bundle
│       └── px4_hitl_gz.cmake  # package manifest of the PX4 HITL bundle
├── resources/
│   ├── minimal/            # default app config + user plan, launcher, package README
│   └── px4_hitl_gz/        # config/user-plan templates, launcher, gz-env.sh,
│       │                   # package README, and the demo Gazebo resources
│       └── gazebo-resources/  # the x500_gimbal model family + the default world
├── test/
│   ├── comm-only/          # integration test for the comm-only bundle
│   │   ├── README.md       # scenario/tag reference + how to run
│   │   ├── scripts/        # granular single-hub scenario runners (PTY & UDP)
│   │   └── resources/      # source-tree app-config + user-plan fixtures
│   └── px4_hitl_gz/        # Gazebo demo test kit: container, entrypoint, README
└── README.md
```

Each bundle's example resources are installed only for that bundle, under
`<prefix>/share/mavlink_hub_package_set/<bundle>/`; a bundle without a
`resources/<bundle>/` directory ships no examples. Bundles that ship a
self-contained runtime package describe it in `cmake/packages/<bundle>.cmake`, and
the package replaces the example resources for those bundles.

## Available bundles

| Bundle | Contents | Notes |
| ------ | -------- | ----- |
| `deps` | `byte_transport`, `mavlink_endpoint`, `mavlink_hub_sdk` | Dependency-only. No plugins, no Gazebo/serial pieces, no runnable app. |
| `minimal` | `byte_transport`, `mavlink_endpoint`, `mavlink_hub_sdk`, `mavlink_hub` | The runnable minimal `mavlink_hub` app (installed) plus a relocatable runtime package under `<prefix>/package/minimal/`. No plugins, no Gazebo/serial pieces. |
| `comm-only` | `byte_transport`, `serial_device`, `mavlink_endpoint`, `mavlink_hub_sdk`, `udp_byte_transport`, `serial_byte_transport`, `mavlink_hub`, `mavlink_hub_heartbeat_generator`, `mavlink_hub_presence_monitor` | The **communications-only** bundle: the runnable `mavlink_hub` plus the real serial/UDP transports and the two MAVLink-traffic agent plugins, **Gazebo-free** (no `mavlink_hub_gz_agent`). The vehicle for the `test/comm-only/` integration test. |
| `px4_hitl_gz` | `byte_transport`, `serial_device`, `mavlink_endpoint`, `mavlink_hub_sdk`, `udp_byte_transport`, `serial_byte_transport`, `mavlink_hub`, `mavlink_hub_heartbeat_generator`, `mavlink_hub_gz_agent`, `mavlink_hub_presence_monitor`, `gz_double_v_bridge` | The complete MAVLink/Gazebo bridge for PX4 HITL: everything `comm-only` ships plus the `gz_agent`, the Gazebo-side actuator converter (`gz_double_v_bridge`), plus a relocatable runtime package under `<prefix>/package/px4_hitl_gz/` that carries the hub, all five hub plugins, the converter under `gz-plugins/`, one config per HITL link (serial and UDP), a launcher, `gz-env.sh` for the shell that starts Gazebo, and the demo Gazebo resources (`share/gazebo-resources/`: the `x500_gimbal` model family and the `default` world). It also carries the `presence_monitor`, so it stays in lockstep with `comm-only`. Requires the Gazebo Harmonic-era system packages to build `mavlink_hub_gz_agent` and `gz_double_v_bridge`. |

## Requirements

- CMake >= 3.13
- A C++17 compiler and a build tool (Ninja or Make)
- Git (to fetch the upstream repositories)
- GoogleTest (`find_package(GTest CONFIG REQUIRED)` is used by the
  dependencies; on Debian/Ubuntu install the `libgtest-dev` package, providing
  `/usr/lib/x86_64-linux-gnu/cmake/GTest`)
- For `-DBUNDLE=px4_hitl_gz` only: the Gazebo Harmonic-era system packages that
  `mavlink_hub_gz_agent` and `gz_double_v_bridge` find with `find_package` —
  `gz-cmake3`, `gz-common5`, `gz-msgs10`, `gz-transport13`, `gz-plugin2` (with the
  `register` component) and `sdformat14` — plus `gz-sim8`, i.e. Gazebo Harmonic
  itself, on the machine that runs the package. Gazebo is a system dependency and
  is never bundled into the package.
- Network access to GitHub (repos are cloned at configure time)

## Building a bundle

Choose a bundle and an install prefix, then configure, build, and install:

```sh
cmake -S . -B build -DBUNDLE=deps -DCMAKE_INSTALL_PREFIX=<prefix>
cmake --build build -j
cmake --install build
```

For example:

```sh
cmake -S . -B build -DBUNDLE=deps -DCMAKE_INSTALL_PREFIX=$HOME/mavlink_hub_package/install
cmake --build build -j8
cmake --install build
```

After install, the bundle's packages (headers, libraries, and CMake package
configs) are available under `<prefix>`. Point `CMAKE_PREFIX_PATH` at
`<prefix>` when configuring downstream CMake projects that consume them, e.g.
`cmake -S <consumer> -B <consumer>/build -DCMAKE_PREFIX_PATH=<prefix>`.

### What the `deps` bundle installs

The `deps` bundle builds the three mavlink_hub dependencies in order and
installs their headers, libraries, and CMake package configs into the install
prefix:

- **byte_transport** — `PendarlabByteTransport` (target `pendarlab::ByteTransport`)
- **mavlink_endpoint** — `PendarlabMavlinkEndpoint` (target `pendarlab::MavlinkEndpoint`)
- **mavlink_hub_sdk** — `PendarlabMavlinkHubSdk` (target `pendarlab::MavlinkHubSdk`)

It is deliberately dependency-only: it does **not** build the mavlink_hub app
itself, nor any plugin (heartbeat generator, UDP transport), nor any
Gazebo/serial piece (`mavlink_hub_gz_agent`, `serial_byte_transport`,
`serial_device`). Those belong to later bundles.

### What the `minimal` bundle builds

The `minimal` bundle is a runnable minimal `mavlink_hub` with no plugins and no
Gazebo/serial pieces. Building and installing it gives you:

- the bundle's packages (headers, libraries, and CMake package configs) under the
  install prefix, for building other projects against them; and
- a **self-contained, relocatable runtime package** at
  `<prefix>/package/minimal/` that you can copy or move anywhere and run in
  place:

  ```text
  <prefix>/package/minimal/
  ├── mavlink_hub             launcher (run this)
  ├── bin/mavlink_hub         the hub executable
  ├── lib/                    the hub's runtime libraries
  ├── plugins/                empty for the minimal bundle
  ├── config/default.json     default app config
  ├── user-plan/default.json  default user plan
  └── README.md
  ```

  The package contains only what running the hub needs: the binary, its runtime
  libraries (with their versioned sonames and unversioned symlinks), the default
  config and user plan, an empty `plugins/`, the launcher, and a README. It has
  no headers, CMake package configs, static libraries, test/mock libraries, or
  example resources. See
  [`resources/minimal/README.md`](resources/minimal/README.md) for the full
  package documentation.

#### How to build

Set these cache variables when you configure the bundle:

- `CMAKE_INSTALL_PREFIX=<prefix>` — where the bundle installs its packages and
  where the runtime package is assembled from. Required.
- `MHP_PACKAGE_DIR=<dir>` — where the runtime package is written. Optional;
  defaults to `<prefix>/package/minimal/`.

```sh
cmake -S . -B build-minimal \
  -DBUNDLE=minimal \
  -DCMAKE_INSTALL_PREFIX=<prefix> \
  -DMHP_PACKAGE_DIR=<dir>
cmake --build build-minimal -j8
cmake --install build-minimal
```

Drop the `-DMHP_PACKAGE_DIR=<dir>` line to use the default location.
`cmake --install` assembles the runtime package, clearing and regenerating it, so
re-running install is safe and idempotent.

#### How to run the package

```sh
cd <prefix>/package/minimal
./mavlink_hub                     # config/default.json
./mavlink_hub --config other      # config/other.json (.json optional)
./mavlink_hub --config /abs/cfg.json
./mavlink_hub --help
```

The launcher derives the package root from its own path, runs the hub with the
package root as its working directory, sets `LD_LIBRARY_PATH` to the package's
`lib/` (and `plugins/`), and execs the binary. It therefore works from any
working directory and after the directory is copied or moved. `--config` (also
`-c` and `--config=`) selects another config under `config/`: the `.json` suffix
is optional, `..` is rejected, and an absolute path is used as-is.

### What the `comm-only` bundle builds

The `comm-only` bundle is the **communications-only** vehicle for the integration
test in [`test/comm-only/`](test/comm-only/README.md): the runnable `mavlink_hub`
plus the real byte transports and the two MAVLink-traffic agent plugins, with **no
Gazebo**. It builds, in dependency order, into one install prefix:

1. **byte_transport** — `PendarlabByteTransport` (target `pendarlab::ByteTransport`)
2. **serial_device** — `PendarlabSerialDevice` (target `pendarlab::SerialDevice`)
3. **mavlink_endpoint** — `PendarlabMavlinkEndpoint` (target `pendarlab::MavlinkEndpoint`)
4. **mavlink_hub_sdk** — `PendarlabMavlinkHubSdk` (target `pendarlab::MavlinkHubSdk`)
5. **udp_byte_transport** — `PendarlabUdpByteTransport` (target `pendarlab::UdpByteTransport`)
6. **serial_byte_transport** — `PendarlabSerialByteTransport` (target `pendarlab::SerialByteTransport`)
7. **mavlink_hub** — the runnable CLI application (`mavlink_hub` executable; not installed, runs from its build tree)
8. **mavlink_hub_heartbeat_generator** — the `heartbeat_generator` agent plugin (`libmavlink_hub_heartbeat_generator.so`)
9. **mavlink_hub_presence_monitor** — the `presence_monitor` agent plugin (`libmavlink_hub_presence_monitor.so`)

It deliberately omits the Gazebo pieces: no `mavlink_hub_gz_agent` and no Gazebo
system packages. The transport libs and the two agent plugins are installed into
`<prefix>/lib`. Build it with:

```sh
cmake -S . -B build-comm-only -DBUNDLE=comm-only -DCMAKE_INSTALL_PREFIX=<prefix>
cmake --build build-comm-only -j8
cmake --install build-comm-only
```

The `mavlink_hub` executable is produced in the bundle's build tree and run from
there. The integration test in `test/comm-only/` runs it against the real
transports/agents as granular, single-hub, hardware-free scenarios — one per
transport/agent combination (PTY and UDP) — each run in the foreground so the TUI
is observable. See `test/comm-only/README.md` for the full scenario table and
how to run it.

### What the `px4_hitl_gz` bundle builds

The `px4_hitl_gz` bundle is the **complete** MAVLink/Gazebo bridge for running PX4 in
HITL with Gazebo. On top of the minimal stack it adds the plugins and the
Gazebo/serial pieces:

1. **byte_transport** — `PendarlabByteTransport` (target `pendarlab::ByteTransport`)
2. **serial_device** — `PendarlabSerialDevice` (target `pendarlab::SerialDevice`)
3. **mavlink_endpoint** — `PendarlabMavlinkEndpoint` (target `pendarlab::MavlinkEndpoint`)
4. **mavlink_hub_sdk** — `PendarlabMavlinkHubSdk` (target `pendarlab::MavlinkHubSdk`)
5. **udp_byte_transport** — `PendarlabUdpByteTransport` (target `pendarlab::UdpByteTransport`)
6. **serial_byte_transport** — `PendarlabSerialByteTransport` (target `pendarlab::SerialByteTransport`)
7. **mavlink_hub** — the runnable CLI application (`mavlink_hub` executable, installed)
8. **mavlink_hub_heartbeat_generator** — the `heartbeat_generator` agent plugin (`libmavlink_hub_heartbeat_generator.so`)
9. **mavlink_hub_gz_agent** — the `gz_agent` agent plugin (`libmavlink_hub_gz_agent.so`)
10. **mavlink_hub_presence_monitor** — the `presence_monitor` agent plugin (`libmavlink_hub_presence_monitor.so`)
11. **gz_double_v_bridge** — the Gazebo system plugin (`libpendarlab-gz_double_v_bridge.so`, loaded as `pendarlab::plugin::gz::DoubleVBridge`) that converts the `gz_agent`'s `gz::msgs::Double_V` actuator output into rotor (`gz::msgs::Actuators`) and servo (`gz::msgs::Double`) commands

The transport libraries and agent plugins are installed into `<prefix>/lib`, and
`cmake --install` assembles the bundle's **self-contained, relocatable runtime
package** at `<prefix>/package/px4_hitl_gz/` from them (the converter also lands
in `<prefix>/lib`, and is copied under `gz-plugins/`):

```text
<prefix>/package/px4_hitl_gz/
├── mavlink_hub             launcher (run this to start the hub)
├── gz-env.sh               source this before starting Gazebo
├── bin/mavlink_hub         the hub executable
├── lib/                    the hub's runtime libraries
├── plugins/                the three agent plugins and the two transports
├── gz-plugins/             the actuator converter plugin
├── config/default.json     default app config — applies user-plan/serial.json
├── config/udp.json         the same for user-plan/udp.json
├── user-plan/serial.json   PX4 HITL over serial/USB
├── user-plan/udp.json      PX4 HITL over UDP
├── share/gazebo-resources/ the demo Gazebo model family and world
└── README.md
```

The configs and user plans are generated at install time from the templates in
`resources/px4_hitl_gz/`: they refer to `plugins/` and `user-plan/` relative to
the package root and contain no `<PREFIX>` placeholder and no absolute path, so
nothing has to be substituted by hand. The example resources this bundle used to
install under `<prefix>/share/mavlink_hub_package_set/px4_hitl_gz/` are gone; the
package replaces them.

`share/gazebo-resources/` holds the vendored public PX4 `x500_gimbal` model
family (`x500_gimbal`, `x500`, `x500_base`, `gimbal`) and the `default` world,
copied verbatim from `resources/px4_hitl_gz/gazebo-resources/`. Gazebo — not the
hub — reads them, and `gz-env.sh` is what points it at them (`source` it, then
`gz sim -r share/gazebo-resources/worlds/default.sdf` from the package root), so
the package itself neither loads nor configures them.

The tree's own README records its upstream (PX4-gazebo-models at `e5997f4`), the
licences it redistributes and every local deviation; the model and world carry
the sensor, actuator and gimbal topics the shipped plans' `gz_bridge` agent
(`vehicle_name` `x500_gimbal`) expects.

#### How to build

Set these cache variables when you configure the bundle:

- `CMAKE_INSTALL_PREFIX=<prefix>` — where the bundle installs its packages and
  where the runtime package is assembled from. Required.
- `MHP_PACKAGE_DIR=<dir>` — where the runtime package is written. Optional;
  defaults to `<prefix>/package/px4_hitl_gz/`.

```sh
cmake -S . -B build-px4-hitl-gz \
  -DBUNDLE=px4_hitl_gz \
  -DCMAKE_INSTALL_PREFIX=<prefix> \
  -DMHP_PACKAGE_DIR=<dir>
cmake --build build-px4-hitl-gz -j8
cmake --install build-px4-hitl-gz
```

Drop the `-DMHP_PACKAGE_DIR=<dir>` line to use the default location.
`cmake --install` assembles the runtime package, clearing and regenerating it, so
re-running install is safe and idempotent; it refuses to build the package in
`/`, in the install prefix itself, or in a parent of the prefix.

The prefix keeps its development content (headers, libraries, `lib/cmake/`
package configs), so downstream CMake projects can still consume the bundle.

#### How to run the package

```sh
cd <prefix>/package/px4_hitl_gz
./mavlink_hub                     # config/default.json, applies the serial plan
./mavlink_hub --config udp        # config/udp.json, applies the UDP plan
./mavlink_hub --help              # usage + the configs in config/
```

The launcher derives the package root from its own path, runs the hub with the
package root as its working directory, prepends the package's `lib/` and
`plugins/` to `LD_LIBRARY_PATH`, and execs the binary, so it works from any
working directory and after the directory is copied or moved. It sets nothing
Gazebo-side: the plugin and resource search paths belong to the process that
starts Gazebo, not to the hub.

Gazebo is prepared by `gz-env.sh`, which is sourced in the shell (or container
entrypoint, or service unit) that starts Gazebo:

```sh
cd <prefix>/package/px4_hitl_gz
source gz-env.sh
gz sim -r share/gazebo-resources/worlds/default.sdf
```

It resolves the package root from its own location and prepends
`GZ_SIM_SYSTEM_PLUGIN_PATH=<package>/gz-plugins` and
`GZ_SIM_RESOURCE_PATH=<package>/share/gazebo-resources/models` (the `models/`
directory, because Gazebo resolves `model://<name>` against the listed directory
itself), keeping any value the caller already had. The plugin is loaded only where a world's `<plugin>` element
names `libpendarlab-gz_double_v_bridge.so`; the search path alone loads nothing.
Source order relative to the hub does not matter. Executing `gz-env.sh` instead of
sourcing it prints how to source it and exits non-zero. See
[`resources/px4_hitl_gz/README.md`](resources/px4_hitl_gz/README.md) for the
package documentation: layout, config selection, the plans, the Gazebo side, how
to add plugins or configs, relocation, the Gazebo Harmonic runtime requirement and
the serial-link bandwidth caveat.

## Bundle mechanism

The top-level `CMakeLists.txt` requires `-DBUNDLE=<name>` and, if
`bundles/<name>.cmake` exists, includes it. Each bundle file defines its
`ExternalProject`s (via `bundles/common/MakeDependency.cmake`). Dependencies
are declared in dependency order with `DEPENDS`, so upstream projects configure,
build, and install first, and each downstream project discovers them through the
shared `CMAKE_PREFIX_PATH`.

Submodules: upstreams may declare submodules over SSH. Each bundle can pass
`INIT_SUBMODULES "rel/path:https-url"` to the helper, which overrides the
submodule URL to a public HTTPS URL and initializes it after checkout so the
bundle can be built anonymously.

## Adding a new bundle

Bundles are discovered automatically: any `bundles/<name>.cmake` file becomes a
`-DBUNDLE=<name>` option. To add a bundle:

1. **Create `bundles/<name>.cmake`.** It runs when the user passes
   `-DBUNDLE=<name>`. Define the bundle's external projects there, usually by
   calling `add_mhp_dependency(...)` from `bundles/common/MakeDependency.cmake`
   (which `deps.cmake` already includes).
2. **Declare the dependencies in order.** List upstream repositories with
   `add_mhp_dependency`, giving each a `GIT_REPOSITORY` and, when one depends on
   another already built by the bundle, a `DEPENDS <upstream-name>`. Order and
   `DEPENDS` together ensure upstream projects configure, build, and install
   first.
3. **Handle submodules.** If an upstream declares a submodule over SSH, pass
   `INIT_SUBMODULES "rel/path:https-url"` so it can be fetched anonymously.
4. **Update the README.** Add the bundle to the "Available bundles" table with
    its contents and notes.
5. **Verify.** Configure with `-DBUNDLE=<name>`, build and install, and confirm
    a consumer can discover the bundle's packages from the shared install prefix.

Notes on plugin-only upstreams (repos that produce runtime `.so` plugins but
define no `install()` rules): pass `INSTALL_COPY <rel-file...>` to
`add_mhp_dependency` to copy the built artifact(s) from the dependency's build tree
into `<prefix>/lib` (e.g. `INSTALL_COPY libmavlink_hub_gz_agent.so`); skip the
install step entirely with `SKIP_INSTALL` for runnable executables that run from
their build tree. If the bundle ships example UserPlan documents or an app config,
place them under `resources/<bundle>/` — the top-level `CMakeLists.txt` installs
only the selected bundle's resources into
`<prefix>/share/mavlink_hub_package_set/<bundle>/`.

### Adding a runtime package to a bundle

A bundle that should also produce a self-contained runtime package adds a
manifest `cmake/packages/<bundle>.cmake` and nothing else: it sets
`MHP_PACKAGE_ENABLED ON` and names the resource directory, the runtime library
allowlist (`MHP_PACKAGE_LIBRARY_PATTERNS`, glob patterns under `<prefix>/lib`), the
hub plugin files (`MHP_PACKAGE_PLUGIN_FILES`, exact names under `<prefix>/lib`,
shipped under `plugins/`), the Gazebo plugin files
(`MHP_PACKAGE_GZ_PLUGIN_FILES`, exact names under `<prefix>/lib`, shipped under
`gz-plugins/`; the directory is created only when the list is non-empty), the
configs and user plans to generate (`MHP_PACKAGE_CONFIGS`,
`MHP_PACKAGE_USER_PLANS`; `<name>.json.in` templates are substituted, plain
`<name>.json` files are copied), the launcher, the optional Gazebo environment
script (`MHP_PACKAGE_GZ_ENV`, copied as a program so it stays executable) and the
README. A bundle that ships Gazebo models or worlds also names their source tree
(`MHP_PACKAGE_GAZEBO_RESOURCES_DIR`), which the engine copies verbatim into
`share/gazebo-resources/`; it is the only content allowed under `share/`. The
engine `cmake/make_runtime_package.cmake` assembles `<prefix>/package/<bundle>/`
(default, overridable with `-DMHP_PACKAGE_DIR=<dir>`) at install time, clearing
and regenerating it, and it fails the install if a configured library or plugin
is missing or if a shipped text file still contains `<PREFIX>` or the install
prefix. Set `MHP_PACKAGE_INSTALL_EXAMPLES OFF` when the package replaces the
bundle's example resources, so nothing is installed under
`<prefix>/share/mavlink_hub_package_set/<bundle>/`.

The two plugin lists are deliberately separate: `plugins/` is what `mavlink_hub`
`dlopen`s by path from its config, while `gz-plugins/` is what a Gazebo process
discovers through `GZ_SIM_SYSTEM_PLUGIN_PATH`. A package that ships Gazebo plugins
therefore also ships a source-only environment script (the `MHP_PACKAGE_GZ_ENV`
file, e.g. `gz-env.sh`) that roots that variable, and the resource search path,
at the package directory resolved from the script's own location.

The package itself is documented by the README that the manifest names; keep it
prefix-free and describe the layout, the run and config selection, relocation,
the Gazebo side (how to source the environment script and what it exports) and any
external runtime requirement.

Example skeleton:

```cmake
# bundles/<name>.cmake
include("${CMAKE_CURRENT_LIST_DIR}/common/MakeDependency.cmake")

add_mhp_dependency(<comp-a>
    GIT_REPOSITORY https://github.com/<owner>/<comp-a>.git
    GIT_TAG main
)

add_mhp_dependency(<comp-b>
    GIT_REPOSITORY https://github.com/<owner>/<comp-b>.git
    GIT_TAG main
    DEPENDS <comp-a>
)
```

## License

This repository's own code is released under the BSD 3-Clause License (SPDX: `BSD-3-Clause`); the full terms are in [`LICENSE`](./LICENSE). The PX4/Rudis Gazebo models and world under `resources/px4_hitl_gz/gazebo-resources/` keep their own BSD-3-Clause notices and are not covered by this file.
