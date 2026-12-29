# Gazebo resources — the demo `x500_gimbal` model family and the `default` world

This directory is the Gazebo half of the PX4 HITL demo shipped by the
`px4_hitl_gz` bundle: a public PX4 vehicle model with the four HIL sensors the
`gz_agent` reads, the four motor models it drives, a gimbal it can also drive,
and the world that hosts them.

`cmake --install -DBUNDLE=px4_hitl_gz` copies this tree verbatim to
`<package>/share/gazebo-resources/`; it is data for the process that starts
Gazebo, not something the hub or its launcher loads.

## Upstream and provenance

- **Source:** <https://github.com/PX4/PX4-gazebo-models>
- **Commit:** `e5997f4` ("fix(worlds): make the ground collision a 100 km box")
- **Vendored:** `models/x500_gimbal`, `models/x500`, `models/x500_base`,
  `models/gimbal`, and `worlds/default.sdf` (the world is extended, see below).

The models are third-party BSD-3-Clause content and are redistributed with their
notices intact, each notice next to the models it covers:

| Path | Licence |
| --- | --- |
| `models/x500/` | BSD-3-Clause, Copyright (c) 2022 Rudis Laboratories (`models/x500/LICENSE`) |
| `models/x500_base/` | BSD-3-Clause, Copyright (c) 2022 Rudis Laboratories (`models/x500_base/LICENSE`) |
| `models/gimbal/` | Repository-level BSD-3-Clause, Copyright (c) 2022 PX4 Autopilot for Drones (`models/gimbal/LICENSE`) |
| `models/x500_gimbal/` | Repository-level BSD-3-Clause, Copyright (c) 2022 PX4 Autopilot for Drones (`models/x500_gimbal/LICENSE`) |
| `worlds/default.sdf` | Adapted from the upstream repository-level BSD-3-Clause `worlds/default.sdf`; that notice ships with the two models above, and the changes are listed below |

The models' `model.config` authors are unchanged. The repository's own code
(bundles, CMake helpers and the test kit) is covered by the root
[`LICENSE`](../../LICENSE), which is not one of the notices below and does not
cover the models; each vendored model keeps carrying its own per-model notice.

**No ARRC content is included in this tree.** No file, mesh, texture, path or
team identifier from the private ARRC/FS models was copied; the only thing taken
from that reference is the sensor rate (250 Hz on all four sensors).

## Layout

```text
gazebo-resources/
├── README.md          this file
├── models/
│   ├── x500_gimbal/   merges x500 and gimbal, adds the pose publisher and
│   │                  the actuator converter; carries LICENSE
│   ├── x500/          the four MulticopterMotorModel rotors; carries LICENSE
│   ├── x500_base/     airframe, rotor geometry, meshes, the four HIL sensors;
│   │                  carries LICENSE
│   └── gimbal/        three-axis gimbal with camera, driven on servo_0..2;
│                      carries LICENSE (repository-level BSD-3-Clause)
└── worlds/
    └── default.sdf    `<world name="default">`, 250 Hz physics, the model, ground, sun
```

Every model directory carries the licence notice that covers it, so a model that
is copied out or reused on its own keeps its terms; there is no separate
tree-level licence file.

The four directories must stay together: `x500_gimbal` includes `model://x500`
and `model://gimbal` with `merge='true'`, and `x500` includes
`model://x500_base`, so the include URIs only resolve when all four are
reachable from the resource path.

## Deviations from upstream

Everything else is upstream content. A diff against `e5997f4` should show only
these changes:

1. **All four sensors at 250 Hz** (`models/x500_base/model.sdf`).
   `imu_sensor`, `air_pressure_sensor`, `magnetometer_sensor` and
   `navsat_sensor` are set to `update_rate` 250, from upstream's 250/50/100/30.
   The demo follows the PX4 HITL reference platform, which publishes all four at
   250 Hz, and the `gz_agent` emits `HIL_SENSOR` only once imu, baro and mag have
   all updated since its last tick. The sensor names, their `base_link` parent,
   the noise models and `<gz_frame_id>` are upstream's.
2. **`MotorFailurePlugin` removed** (`models/x500/model.sdf`). Upstream ends the
   model with `<plugin filename="MotorFailurePlugin"
   name="gz::sim::systems::MotorFailureSystem">`, a PX4-gazebo-models system that
   plain `gz-harmonic` does not ship; leaving it in makes every run log a failed
   plugin load. The four `MulticopterMotorModel` rotors are unchanged (motors
   0..3, `command/motor_speed`, `maxRotVelocity` 1000, ccw/ccw/cw/cw).
3. **`PosePublisher` added** (`models/x500_gimbal/model.sdf`).
   `gz::sim::systems::PosePublisher` with `publish_model_pose` and
   `use_pose_vector_msg` true and the link, sensor, collision and visual pose
   publications false, so it publishes `gz.msgs.Pose_V` on
   `/model/x500_gimbal/pose`. Harmonic's `PosePublisher` has no configurable rate:
   it publishes once per simulation step, so its observed rate equals the physics
   rate.
4. **The `gz_double_v_bridge` converter added** (`models/x500_gimbal/model.sdf`).
   A `<plugin filename="libpendarlab-gz_double_v_bridge.so"
   name="pendarlab::plugin::gz::DoubleVBridge">` block turns the agent's
   `gz.msgs.Double_V` on `/x500_gimbal/command/raw_actuators` into the
   `gz.msgs.Actuators` the four rotors consume and the `gz.msgs.Double` each
   gimbal joint consumes, with `scale 1000 1000 1000 1000`, `offset 0 0 0 0`,
   `vel_cmd_map 0 1 2 3` and `pos_cmd_map 4 5 6`. The agent publishes one value
   per `HIL_ACTUATOR_CONTROLS` output — channels 0..3 are the motors, the aux
   outputs follow — so the scale list covers the motors only and the converter's
   documented fallback (1.0/0.0) passes the aux channels through as the gimbal
   angle in radians. `pos_cmd_map` therefore takes the gimbal from channels 4, 5
   and 6, not from the motor channels. The library is not part of this
   tree: it ships in the bundle's runtime package under `gz-plugins/`, and Gazebo
   finds it through `GZ_SIM_SYSTEM_PLUGIN_PATH` (the package's `gz-env.sh`, or
   the test kit's entrypoint).
5. **Gimbal joints on `servo_0..2`** (`models/gimbal/model.sdf`). The three stock
   `JointPositionController`s keep their upstream PIDs, `cmd_min`/`cmd_max` and
   joint limits, but subscribe `servo_0` (roll, `cgo3_horizontal_arm_joint`),
   `servo_1` (pitch, `cgo3_camera_joint`) and `servo_2` (yaw,
   `cgo3_vertical_arm_joint`) instead of `command/gimbal_{roll,pitch,yaw}`. That
   is the positional convention the converter drives
   (`gz.msgs.Double` on `/model/x500_gimbal/servo_<i>`, index = `pos_cmd_map`
   entry).
6. **The camera sensor does not render automatically**
   (`models/gimbal/model.sdf`). The camera link, its joint, its geometry and
   `camera_imu` are upstream's, but the 1280x720 camera sensor has
   `<always_on>0</always_on>` and `<visualize>false</visualize>`: the camera
   pipeline is not part of the HITL loop and an always-on 30 Hz stream is wasted
   load in a headless run.
7. **`thumbnails/` dropped** from `models/x500` and `models/x500_base`. They are
   the resource browser's preview images and nothing in the tree references them.
8. **The repository-level `LICENSE` copied into `models/gimbal/` and
   `models/x500_gimbal/`.** Upstream keeps one notice at the repository root; here
   each model directory carries the notice that covers it so a model reused on its
   own keeps its terms, and no tree-level licence file is added on top of the
   upstream ones.

The world (`worlds/default.sdf`) is upstream's `worlds/default.sdf` plus:

9. `<include><uri>model://x500_gimbal</uri></include>`, so the demo starts with
   the vehicle in it;
10. the system plugins the world needs — `Physics`, `UserCommands`,
   `SceneBroadcaster`, `Sensors`, `Imu`, `AirPressure`, `Magnetometer`,
   `NavSat` — so it runs without PX4's `server.config`. This is required, not
   cosmetic: in Harmonic each of the four HIL sensor types is published by its
   own system, and `gz sim`'s default `server.config` loads none of them, so a
   world carrying only `Sensors` loads the model but publishes no sensor topic.

The rest of the world is upstream's: `<world name="default">`, 250 Hz physics
(`max_step_size` 0.004, `real_time_update_rate` 250), gravity, the
`<magnetic_field>` (a magnetometer reads zero without it), the adiabatic
`<atmosphere>` (a plausible barometer), the `<spherical_coordinates>` (NavSat
needs them for a fix), the ground plane and the sun.

## Running the world

Give Gazebo the `models/` directory as its resource path — that is how Gazebo
resolves `model://<name>` (its own `simulation-gazebo` exporter does the same),
and the `gazebo-resources/` root alone is not enough:

```sh
export GZ_SIM_RESOURCE_PATH=<package>/share/gazebo-resources/models
gz sim -r <package>/share/gazebo-resources/worlds/default.sdf
```

The model's converter plugin comes from the runtime package, not from this tree:
put `<package>/gz-plugins` on `GZ_SIM_SYSTEM_PLUGIN_PATH` as well, otherwise the
world logs a failed plugin load and nothing consumes `command/raw_actuators`.
The package's `gz-env.sh` exports both variables; source it instead of setting
them by hand.

`test/px4_hitl_gz/` ships a container and an entrypoint that do exactly this
against the source tree, headless or with a GUI; see its README for the topic
list and how to inspect it.

## What a consumer of this tree can rely on

With the world running, these names are stable because
`mavlink_hub_gz_agent` derives them from `world_name=default` and
`vehicle_name=x500_gimbal`:

| Topic | Type | Publisher |
| --- | --- | --- |
| `/world/default/model/x500_gimbal/link/base_link/sensor/imu_sensor/imu` | `gz.msgs.IMU` | `Imu` system, 250 Hz |
| `/world/default/model/x500_gimbal/link/base_link/sensor/air_pressure_sensor/air_pressure` | `gz.msgs.FluidPressure` | `AirPressure` system, 250 Hz |
| `/world/default/model/x500_gimbal/link/base_link/sensor/magnetometer_sensor/magnetometer` | `gz.msgs.Magnetometer` | `Magnetometer` system, 250 Hz |
| `/world/default/model/x500_gimbal/link/base_link/sensor/navsat_sensor/navsat` | `gz.msgs.NavSat` | `NavSat` system, 250 Hz |
| `/model/x500_gimbal/pose` | `gz.msgs.Pose_V` | `PosePublisher`, once per simulation step |

and the model is commanded on:

| Topic | Type | Consumer |
| --- | --- | --- |
| `/x500_gimbal/command/raw_actuators` | `gz.msgs.Double_V`, one value per actuator output (motors 0..3, gimbal aux 4..6) | `gz_double_v_bridge`, which converts it to the rows below |
| `/x500_gimbal/command/motor_speed` | `gz.msgs.Actuators` (4 velocities) | the four `MulticopterMotorModel` rotors |
| `/model/x500_gimbal/servo_0` | `gz.msgs.Double` | roll joint (`cgo3_horizontal_arm_joint`) |
| `/model/x500_gimbal/servo_1` | `gz.msgs.Double` | pitch joint (`cgo3_camera_joint`) |
| `/model/x500_gimbal/servo_2` | `gz.msgs.Double` | yaw joint (`cgo3_vertical_arm_joint`) |

`command/raw_actuators` is the path the `gz_agent` drives: one value per
`HIL_ACTUATOR_CONTROLS` output, where channels 0..3 are the four motors and the
aux outputs follow. The converter's `scale 1000` turns a motor channel into the
rotor's rad/s, so 0.1 on channels 0..3 is 100 on the four rotors; the four-entry
scale list leaves channels 4 and up at the documented 1.0 fallback, so an aux
channel carries the gimbal angle in radians. `servo_0`, `servo_1` and `servo_2`
are fed from channels 4, 5 and 6 through `pos_cmd_map` — list position, not the
mapped channel, names the servo — and the stock `JointPositionController` clamps
the value to its own `cmd_min`/`cmd_max`. The two paths into the model are not
independent: `command/motor_speed` is both the converter's output and the rotors'
input, so drive one path at a time.
