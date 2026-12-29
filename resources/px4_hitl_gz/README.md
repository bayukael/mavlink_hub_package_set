# mavlink_hub (px4_hitl_gz bundle runtime package)

A self-contained mavlink_hub runtime produced by `mavlink_hub_package_set` from
the `px4_hitl_gz` bundle. The whole directory is relocatable: copy it anywhere
and run it in place. It does not use the build tree or the install prefix it was
generated from, and it needs no `LD_LIBRARY_PATH` or other setup from the caller.

It carries the hub, its runtime libraries, the three agent plugins
(`heartbeat_generator`, `gz_agent`, `presence_monitor`), the two transports
(serial and UDP), one config per PX4 HITL link, a launcher, and the Gazebo side
of the bridge: the `DoubleVBridge` actuator converter plugin, the demo
`x500_gimbal` model family and `default` world, and `gz-env.sh`, the script that
points Gazebo at them.

## Layout

```text
mavlink_hub             launcher — run this to start the hub
gz-env.sh               source this before starting Gazebo
bin/mavlink_hub         the real mavlink_hub executable
gz-plugins/             the Gazebo system plugin: the actuator converter
                        (libpendarlab-gz_double_v_bridge.so)
lib/                    runtime libraries (the hub's internal libraries and its
                        mavlink_hub_sdk / mavlink_endpoint / byte_transport /
                        serial_device dependencies)
plugins/                the agent plugins and the serial/UDP transport plugins
config/default.json     default application config — applies the serial plan
config/udp.json         the same, applying the UDP plan
user-plan/serial.json   PX4 HITL over serial/USB
user-plan/udp.json      PX4 HITL over UDP
share/gazebo-resources/ the demo Gazebo models and the demo world:
                        models/{x500_gimbal,x500,x500_base,gimbal} and
                        worlds/default.sdf, with their licences and a README
                        describing their upstream and local deviations
LICENSES/               the notices of the bundled mavlink_hub ecosystem
                        projects, one file per distinct text, and the map of
                        which project each text came from
README.md               this file
```

`config/` holds application configs, `user-plan/` holds the user plans a config
points at, and `plugins/` holds the loadable agent and transport libraries. The
launcher puts `lib/` and `plugins/` on the runtime library path for you.
`LICENSES/` holds the notices of the projects this package redistributes: read
`LICENSES/README.md` for which bundled project each license file came from.
`share/gazebo-resources/` is not consumed by the hub either: it is data for the
Gazebo process on the other side of the bridge. `gz-plugins/` is not a hub
directory: nothing in the hub loads it. It holds the Gazebo plugin, and
`gz-env.sh` is what points Gazebo at both directories.

## Running

```sh
./mavlink_hub
```

With no arguments the launcher uses `config/default.json`, which loads all five
plugins and applies `user-plan/serial.json`: one serial endpoint (`px4_serial`)
plus the `heartbeat` and `gz_bridge` agents, with the 1 Hz heartbeat and the
250 Hz sensor send-loop. Quit with `Ctrl-C` (exit code 0).

The package starts without an autopilot and without Gazebo running. On a machine
with no `/dev/ttyUSB0` the serial endpoint is still registered but its connect
fails; because the plans use the `best_effort` policy, the remaining entries are
still applied and the agents still come up. Pick another config for the UDP link:

```sh
./mavlink_hub --config udp
```

The launcher resolves this directory from its own path, so it works from any
working directory and also when it is invoked as `./mavlink_hub`, by absolute
path, or through a symlink. It runs the hub with this directory as the working
directory (the hub resolves the paths inside a config relative to its working
directory) and `exec`s the binary, so signals and exit codes pass straight
through.

## Selecting another config

```sh
./mavlink_hub --config <ref>      # also: -c <ref> and --config=<ref>
```

- The `.json` suffix is optional: `--config udp` and `--config udp.json` are the
  same file.
- A relative `<ref>` is resolved under `config/`; it may not escape that
  directory (`..` is rejected).
- An absolute `<ref>` is used as-is, so a config stored outside this package can
  be loaded by pointing at it directly.

`./mavlink_hub --help` prints the launcher usage and the configs available in
`config/`, without starting the hub.

## The Gazebo side

The other end of the bridge is a Gazebo system plugin in `gz-plugins/`:
`libpendarlab-gz_double_v_bridge.so`, loaded as
`pendarlab::plugin::gz::DoubleVBridge`. It converts what `gz_agent` publishes —
`gz::msgs::Double_V` on `<model>/command/raw_actuators` — into the commands a
model consumes: `gz::msgs::Actuators` (rotor velocities) on
`<model>/command/motor_speed` and `gz::msgs::Double` (servo positions) on
`/model/<model>/servo_<i>`, applying the per-channel `scale`, `offset`,
`vel_cmd_map` and `pos_cmd_map` of the model's SDF.

Gazebo resolves its plugins and resources in its own process, so source
`gz-env.sh` in the shell (or container entrypoint, or service unit) that starts
it:

```sh
source gz-env.sh
gz sim -r share/gazebo-resources/worlds/default.sdf
```

`gz-env.sh` takes no argument and needs no placeholder substitution: it derives
this package's directory from its own location, so it works from any working
directory and after the package is copied or moved. It prepends two variables and
leaves the rest alone:

| Variable | Value | Consumed by |
| --- | --- | --- |
| `GZ_SIM_SYSTEM_PLUGIN_PATH` | `<package>/gz-plugins` | Gazebo's system-plugin loader: makes `libpendarlab-gz_double_v_bridge.so` resolvable |
| `GZ_SIM_RESOURCE_PATH` | `<package>/share/gazebo-resources/models` | Gazebo's `model://` lookup: makes the demo model family's `model://` URIs resolvable |

A value the caller already exported is kept after the package's directory, so
`gz-env.sh` can be sourced on top of an existing Gazebo setup. It sets nothing
else: `GZ_PLUGIN_PATH`, `LD_LIBRARY_PATH` and every hub-side variable are out of
its scope, and the launcher remains the hub's business.

The search path only makes the plugin *resolvable*; nothing is loaded until a
world's `<plugin>` element names it:

```xml
<plugin filename="libpendarlab-gz_double_v_bridge.so"
        name="pendarlab::plugin::gz::DoubleVBridge">
  <input_subtopic>command/raw_actuators</input_subtopic>
  <output_subtopic>command/motor_speed</output_subtopic>
  <!-- scale, offset, vel_cmd_map, pos_cmd_map -->
</plugin>
```

Start order does not matter: source `gz-env.sh`, start Gazebo, then start the hub
whenever — or not at all. The hub reads nothing the script sets, and the script
reads nothing the hub sets.

**Source it, do not run it.** Executing `./gz-env.sh` cannot change the
environment of the shell that later starts Gazebo, so the script prints how to
source it and exits with status 1.

The converter is built against Gazebo Harmonic (`gz-sim8`, with `gz-msgs10` and
`gz-transport13`), so the Gazebo that loads it must be Harmonic. The model the
converter drives and the world it runs in ship in `share/gazebo-resources/`: the
public PX4 `x500_gimbal` family (`models/x500_gimbal`, `x500`, `x500_base`,
`gimbal`) and `worlds/default.sdf`. Gazebo resolves each `model://` URI from the
`models/` directory that `gz-env.sh` puts on `GZ_SIM_RESOURCE_PATH`, and the
resources' own README records their upstream, their licences and every local
deviation.

## What the shipped plans declare

Both plans load the same two agents and one endpoint; they differ only in the
transport and in the endpoint name the `gz_bridge` agent attaches to.

`user-plan/serial.json` — the PX4 HITL serial/USB path:

- endpoint `px4_serial` of type `SerialByteTransport`
  (`device_path` `/dev/ttyUSB0`, `baud_rate` `115200`), connected on create;
- agent `heartbeat` of type `heartbeat_generator`, sending a MAVLink `HEARTBEAT`
  every second so PX4 recognises a MAVLink device;
- agent `gz_bridge` of type `gz_agent`, bridging `px4_serial` to the `x500_gimbal`
  model in the `default` Gazebo world (topic names auto-generated), sensor
  send-loop at 250 Hz.

`user-plan/udp.json` — the PX4 HITL over UDP path: endpoint `px4_udp` of type
`UdpByteTransport` (local port 14550, remote `127.0.0.1:14540`), the same
`heartbeat` agent, and `gz_bridge` bridging `px4_udp`.

Both plans use the `best_effort` policy: an invalid or missing entry is skipped
while the remaining valid entries are still applied (use `discard` for strict
behaviour). All `config` values are JSON strings, as `mavlink_hub`'s plan parser
requires.

The serial plan's `/dev/ttyUSB0` is machine-specific: change `device_path` to the
port the flight controller actually enumerates as (USB CDC devices usually appear
as `/dev/ttyACM*`).

## External requirements

The Gazebo side is **not** bundled: `mavlink_hub_gz_agent` and the
`gz_double_v_bridge` converter link the Gazebo Harmonic-era system libraries, so
they must be present on the machine that runs the package:

- `gz-common5` — by the converter (a direct link; Gazebo Harmonic also brings it)
- `gz-msgs10` — by the `gz_agent` and the converter
- `gz-transport13` — by the `gz_agent` and the converter
- `sdformat14` — by the `gz_agent`
- `gz-sim8` (the Gazebo Simulator itself, which also hosts and loads the converter
  plugin when the other side of the bridge runs)

The Gazebo plugin and resource search paths (`GZ_SIM_SYSTEM_PLUGIN_PATH`,
`GZ_SIM_RESOURCE_PATH`) are Gazebo's environment, not the hub's. Neither the
launcher nor `mavlink_hub` nor any of its agents reads or sets them. The
converter and the demo model/world are resolved by Gazebo itself, in the Gazebo
process, so the package ships `gz-env.sh` for exactly that process to be sourced
in. The launcher leaves those variables alone, so whatever the caller exported
before starting the hub passes through unchanged.

Source it, then start the world it makes resolvable:

```sh
source gz-env.sh
gz sim -r share/gazebo-resources/worlds/default.sdf
```

`gz-env.sh` prepends `GZ_SIM_SYSTEM_PLUGIN_PATH=<package>/gz-plugins` and
`GZ_SIM_RESOURCE_PATH=<package>/share/gazebo-resources/models`, keeping a value
the caller already exported after the package's own. It points at the `models/`
directory rather than at `share/gazebo-resources` because Gazebo resolves
`model://<name>` against the listed directory itself, not its `models/`
subdirectory. `share/gazebo-resources/README.md` describes the model, the world,
the upstream they come from and every local deviation, and lists the resulting
topic names.

### Serial link bandwidth

PX4 enables its HIL streams only on a link that it estimates above 5000 B/s, and
for a UART it derives that rate as baud/20. Therefore:

- 57600 baud gives an estimated 2880 B/s and **silently disables**
  `HIL_ACTUATOR_CONTROLS` — the actuator path is dead even though the link looks
  alive;
- 115200 baud gives 5760 B/s, which is marginal for the ~32 kB/s
  autopilot-to-hub and ~19 kB/s hub-to-autopilot HIL message set at 250 Hz;
- USB CDC (`/dev/ttyACM*`) is treated by PX4 as a 100000 B/s link and is exempt
  from both gates, so it is the safe choice for HITL.

Raise the baud rate or use the USB port when the actuator path does not appear.

## Adding plugins, configs or plans

- Put agent or transport plugin libraries in `plugins/` (or anywhere else) and
  reference them from an `agent_lib_list` / `transport_lib_list` entry in a
  config; `path` values are passed to `dlopen`, so a path relative to this
  directory is resolved while the launcher's working directory is the package
  root.
- `gz-plugins/` is for Gazebo system plugins only, and is on Gazebo's search path
  once `gz-env.sh` is sourced; the hub never loads anything from it.
- Add configs under `config/`; they appear in `--help`.
- Add user plans under `user-plan/` and point a config's
  `path_to_startup_user_plan` at them.

## Relocating

Copy or move the whole directory, including `lib/`, `plugins/`, `gz-plugins/`
and `share/gazebo-resources/`, then run the launcher from the new location and
source the moved `gz-env.sh` before starting Gazebo. Nothing inside the package
refers to its original location — the launcher and `gz-env.sh` both derive the
package root from their own path — so the original can be removed, and the world
keeps resolving from the new location.

This package is assembled by `cmake --install` for `-DBUNDLE=px4_hitl_gz`; see the
`mavlink_hub_package_set` README for how to build and install the bundle.
