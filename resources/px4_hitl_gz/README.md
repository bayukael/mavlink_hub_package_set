# mavlink_hub (px4_hitl_gz bundle runtime package)

A self-contained mavlink_hub runtime produced by `mavlink_hub_package_set` from
the `px4_hitl_gz` bundle. The whole directory is relocatable: copy it anywhere
and run it in place. It does not use the build tree or the install prefix it was
generated from, and it needs no `LD_LIBRARY_PATH` or other setup from the caller.

It carries the hub, its runtime libraries, the three agent plugins
(`heartbeat_generator`, `gz_agent`, `presence_monitor`), the two transports
(serial and UDP), one config per PX4 HITL link, a launcher, and the Gazebo demo
resources (the `x500_gimbal` model family and the `default` world).

## Layout

```text
mavlink_hub             launcher — run this
bin/mavlink_hub         the real mavlink_hub executable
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
README.md               this file
```

`config/` holds application configs, `user-plan/` holds the user plans a config
points at, and `plugins/` holds the loadable agent and transport libraries. The
launcher puts `lib/` and `plugins/` on the runtime library path for you.
`share/gazebo-resources/` is not consumed by the hub: it is data for the Gazebo
process on the other side of the bridge.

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

The Gazebo side is **not** bundled: `mavlink_hub_gz_agent` links the Gazebo
Harmonic-era system libraries, so they must be present on the machine that runs
the package:

- `gz-msgs10`
- `gz-transport13`
- `sdformat14`
- `gz-sim8` (the Gazebo Simulator itself, when the other side of the bridge runs)

The Gazebo plugin and resource search paths (`GZ_SIM_SYSTEM_PLUGIN_PATH`,
`GZ_SIM_RESOURCE_PATH`) are Gazebo's environment, not the hub's. Neither the
launcher nor `mavlink_hub` nor any of its agents reads or sets them, and nothing
in this package loads a Gazebo plugin: the model/world are resolved by Gazebo
itself, in the Gazebo process. They must therefore be set in the shell or service
that starts Gazebo. The launcher leaves them alone, so a value the caller exported
before starting the hub passes through unchanged.

The demo resources this package ships are pointed at with
`GZ_SIM_RESOURCE_PATH`, using the `models/` directory (Gazebo resolves
`model://<name>` against the listed directory itself, not its `models/`
subdirectory):

```sh
export GZ_SIM_RESOURCE_PATH=<package>/share/gazebo-resources/models
gz sim -r <package>/share/gazebo-resources/worlds/default.sdf
```

`share/gazebo-resources/README.md` describes the model, the world, the upstream
they come from and every local deviation, and lists the resulting topic names.
The package itself starts Gazebo for nothing and configures nothing: it only
carries the tree, so the world keeps working after the package is copied or
moved.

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
- Add configs under `config/`; they appear in `--help`.
- Add user plans under `user-plan/` and point a config's
  `path_to_startup_user_plan` at them.

## Relocating

Copy or move the whole directory, including `lib/`, `plugins/` and
`share/gazebo-resources/`, and run the launcher from the new location. Nothing
inside the package refers to its original location, so the original can be
removed; Gazebo finds the demo model and world under the new location as long as
`GZ_SIM_RESOURCE_PATH` is set from the new one.

This package is assembled by `cmake --install` for `-DBUNDLE=px4_hitl_gz`; see the
`mavlink_hub_package_set` README for how to build and install the bundle.
