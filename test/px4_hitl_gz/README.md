# px4_hitl_gz Gazebo demo test kit

This `test/px4_hitl_gz/` folder holds the **test kit** for the Gazebo half of the
`px4_hitl_gz` bundle: a container that runs the bundle's demo world, the
entrypoint that starts it, and the check that proves the model and its sensors.
It is not part of the runtime package and it changes nothing that is installed.

The demo is the public PX4 `x500_gimbal` model family (an x500 airframe with a
three-axis camera gimbal) in a world named `default`, shipped by the bundle under
`resources/px4_hitl_gz/gazebo-resources/` and installed to
`<package>/share/gazebo-resources/`. The kit **mounts that source tree read-only**
instead of baking it into the image, so an SDF edit needs no image rebuild and
the SDF stays the single source of truth.

The model's actuator converter, `gz_double_v_bridge`, is not part of that tree:
it ships in the bundle's runtime package under `gz-plugins/`, and the kit mounts
that directory read-only too. The converter is what turns the `gz.msgs.Double_V`
the `gz_agent` publishes into the rotor and gimbal commands the model consumes, so
a built package is a prerequisite of the kit (see [Build](#build)).

The kit still argues nothing about pass or fail: [`check-model.sh`](#model-check)
collects the fixture evidence (rates, the motion of both actuator paths, the
resolved Gazebo version) and a human reads it. What a run is expected to show is
listed below and in
[`resources/px4_hitl_gz/gazebo-resources/README.md`](../../resources/px4_hitl_gz/gazebo-resources/README.md).

## Layout

```
test/px4_hitl_gz/
├── README.md              # this file
├── Dockerfile             # ubuntu:jammy + gz-harmonic (OSRF apt repository)
├── entrypoint.sh          # prepares Gazebo's environment, runs `gz sim -r` on the world
├── check-model.sh         # the fixture check: actuate the model, capture rates and pose
├── run-model-check.sh     # host wrapper: up, exec the check, copy the evidence, down
├── docker-compose.yml     # four run modes; see "How to run"
└── fake-autopilot/        # the MAVLink HIL test double (a separate CMake project)
```

`entrypoint.sh` and `check-model.sh` are mounted into the container at run time,
never copied into the image; `run-model-check.sh` runs on the host. Four things
are mounted read-only, and every service mounts all four: the resource tree at
`/gazebo-resources`, the entrypoint, the check, and the built runtime package's
`gz-plugins/` at `/gazebo-plugins` (the converter; see [Build](#build)).
`fake-autopilot/` is not used by this kit: it is the HIL test double, built
separately against a bundle install prefix, and it needs the hub, not Gazebo.

## Requirements

- Docker (with the compose plugin) on the machine that runs the demo.
- Network access while the image is built (the OSRF apt repository).
- **A built `px4_hitl_gz` runtime package** (`<prefix>/package/px4_hitl_gz/`), for
  the actuator converter. See [Build](#build); the kit mounts
  `<package>/gz-plugins` and does not ship the converter in the image.
- **An NVIDIA GPU**, with the
  [NVIDIA Container Toolkit](https://docs.nvidia.com/datacenter/cloud-native/container-toolkit/latest/install-guide.html),
  for the two GPU modes (`gazebo`, `gazebo-headless`). "GPU" in this kit always
  means an NVIDIA GPU: the GPU request, the driver capabilities and the EGL/GLX
  vendor pins are all NVIDIA-specific, and neither AMD nor Intel GPUs are wired
  up. Use the two no-gpu modes on those machines. See [Rendering](#rendering).
- A display, `DISPLAY` and **`XAUTHORITY` set** for the two GUI modes (`gazebo`,
  `gazebo-gui-no-gpu`): they mount the file that variable names as the
  container's X cookie. See [GUI](#gui).
- Nothing beyond Docker for `gazebo-headless-no-gpu`, which renders on software
  OpenGL. That is the mode the follow-up checks use.
- No autopilot, no hub and no hardware. The kit runs Gazebo alone; the `gz_agent`
  runs on the host side when the full loop is assembled.

## Build

Two builds: the image, which contains Gazebo and no repository content, and the
bundle's runtime package, which carries the actuator converter the model loads.

```sh
# 1. the runtime package, from the repository root (once; rebuild when the
#    converter or the model's plugin block changes)
cmake -S . -B build-px4-hitl-gz -DBUNDLE=px4_hitl_gz -DCMAKE_INSTALL_PREFIX=install
cmake --build build-px4-hitl-gz -j8
cmake --install build-px4-hitl-gz

# 2. the kit image
cd test/px4_hitl_gz
docker compose build
```

The install prefix matters only for where the kit looks: by default
`docker-compose.yml` mounts `../../install/package/px4_hitl_gz/gz-plugins` at
`/gazebo-plugins` (the repo ignores `install/`), and `run-model-check.sh`
accepts `--package <dir>` for a package installed elsewhere. The path the
container gets is always `/gazebo-plugins`, exported by the entrypoint as
`GZ_SIM_SYSTEM_PLUGIN_PATH`: no build tree and no install prefix is on Gazebo's
search path at run time.

That is the whole image build: it contains Gazebo Harmonic and no repository
content. The world, the models, their meshes, `entrypoint.sh` and
`check-model.sh` are mounted at run time read-only, so an SDF, entrypoint or
check edit takes effect on the next `up` with no rebuild, and the build works
from a clean clone.

## How to run

Four services in one file, one per mode. `docker compose up` is the GUI on the
GPU; the other three sit behind compose profiles, so they never join a bare `up`.

| Command | Service | Window | Rendering |
| --- | --- | --- | --- |
| `docker compose up` | `gazebo` | yes | NVIDIA GPU |
| `docker compose up gazebo-headless` | `gazebo-headless` | no | NVIDIA GPU |
| `docker compose up gazebo-gui-no-gpu` | `gazebo-gui-no-gpu` | yes | software (llvmpipe) |
| `docker compose up gazebo-headless-no-gpu` | `gazebo-headless-no-gpu` | no | software (llvmpipe) |

All four run `gz sim -r` on `worlds/default.sdf`, with `GZ_SIM_RESOURCE_PATH`
pointing at the mounted `models/` directory, and all five topics publish. They
differ only in how the camera's frames are produced and whether a window exists.
Ctrl-C stops a run; Gazebo's unclean shutdown message is expected (see
[Cautions](#cautions)).

All four also mount the built package's `gz-plugins/` at `/gazebo-plugins`, which
the entrypoint exports as `GZ_SIM_SYSTEM_PLUGIN_PATH`, so the model's converter
loads in every mode. When the package was installed somewhere other than the
default `install/` prefix, name it for every command:

```sh
export PX4_HITL_GZ_PACKAGE=/path/to/package/px4_hitl_gz
SVC=gazebo-headless-no-gpu
docker compose up -d "$SVC"
```

Always **name the service**: naming it enables its profile implicitly, so no
`--profile` flag is ever needed, and it is what keeps the unprofiled `gazebo`
service out of the other modes. `docker compose --profile headless up` *without*
a service name would start `gazebo` as well — two Gazebos on one world.

Every command that inspects a run takes the same service name, e.g.

```sh
SVC=gazebo-headless-no-gpu
docker compose up -d "$SVC"
docker compose exec "$SVC" gz topic -l
docker compose down "$SVC"
```

`down` takes the name too: a bare `docker compose down` only knows the services
of the enabled profiles, so it would leave a profiled service running.

`gazebo` and `gazebo-gui-no-gpu` need an X display; the headless modes need none.
`docker compose run --rm <service>` works too, and returns when the process ends.

### GUI

The two GUI services carry the display wiring that the headless ones deliberately
lack: compose has no conditional mounts, and a bind source that does not exist is
silently created as an empty root-owned directory on the host.

```sh
cd test/px4_hitl_gz
docker compose up                    # window, rendered on the GPU
docker compose up gazebo-gui-no-gpu  # window, rendered on the CPU
```

Either needs three things from the host, and all three are environment, not
configuration:

- **`DISPLAY`** — the entrypoint refuses `--gui` without it and says so, instead
  of leaving Qt to abort with a stack trace that names no cause.
- **`XAUTHORITY` must be set** — the path of the session's X cookie. Both
  services mount that file at `/root/.Xauthority`, because the container runs as
  root and that is where Xlib looks. A GDM/Xorg session has something like
  `/run/user/<uid>/gdm/Xauthority`. Confirm both with:
  ```sh
  echo "DISPLAY=$DISPLAY"; echo "XAUTHORITY=$XAUTHORITY"
  ```
- A reachable X server — both services mount `/tmp/.X11-unix`.

If the run still prints

```text
Authorization required, but no authorization protocol specified
qt.qpa.xcb: could not connect to display :1
```

then the mounted cookie is not the one that display accepts: `XAUTHORITY` is
empty, or it points at another session's file. Either point it at the right file

```sh
XAUTHORITY=/path/to/cookie docker compose up
```

or authorize the container's root user on the display and skip the cookie:

```sh
xhost +SI:localuser:root     # local connections for uid 0 only, once per X session
docker compose up
xhost -SI:localuser:root     # revoke when done
```

`xhost +` is deliberately not the recipe here: it opens the display to every
local user and to remote hosts.

`QT_X11_NO_MITSHM=1` with `shm_size: 1gb` keeps Qt off the shared-memory image
path, and `gazebo-gui-no-gpu` pins `LIBGL_ALWAYS_SOFTWARE=1` so Mesa does not
probe for a device it will not find. The GPU services add
`__GLX_VENDOR_LIBRARY_NAME=nvidia` with `__NV_PRIME_RENDER_OFFLOAD=1` so the
window itself is drawn on the GPU: GLX is the half the EGL vendor pin does not
cover, and on a PRIME/Optimus host the vendor name alone fails to create the
context.

The GUI adds nothing to the sensor topics. On software OpenGL the window costs
roughly two to three CPU cores, and the camera streams at about 5 fps at the
world's resolution — enough for looking around and checking poses, not for
judging camera behaviour.

### Entrypoint options

```
px4-hitl-gz-entrypoint [--gui | --headless | --help]
```

- `--headless` (default) — server only, offscreen rendering.
- `--gui` — start the GUI too.
- `--help` — print the usage text.
- `GZ_SIM_EXTRA_ARGS` — extra `gz sim` arguments, word-split on purpose (e.g.
  `GZ_SIM_EXTRA_ARGS="--iterations 250 --verbose 4"`), useful for a bounded run.

The world and the resource path are not options: the entrypoint always runs
`/gazebo-resources/worlds/default.sdf` with
`GZ_SIM_RESOURCE_PATH=/gazebo-resources/models`, which is why `docker-compose.yml`
mounts the resource tree at exactly `/gazebo-resources`. The converter's search
path is fixed the same way — `GZ_SIM_SYSTEM_PLUGIN_PATH=/gazebo-plugins`, the
mount target of the package's `gz-plugins/` — so no `GZ_*` variable is set in
`docker-compose.yml` and no mode can point Gazebo somewhere else.

`entrypoint.sh` is mounted into the container from this directory, not baked into
the image, so edit it and the next `docker compose up` uses the change with no
build. A hand-run `docker run` therefore has to mount it too — see
[Cautions](#cautions).

Example: a fixed-length run instead of an unattended one:

```sh
docker compose run --rm -e GZ_SIM_EXTRA_ARGS="--iterations 1000" \
  gazebo-headless-no-gpu
```

## Inspecting a running world

Everything is done with the Gazebo CLI inside the same container. Set `SVC` to
the service you started (`gazebo`, `gazebo-headless`, `gazebo-gui-no-gpu` or
`gazebo-headless-no-gpu`):

```sh
SVC=gazebo-headless-no-gpu
docker compose exec "$SVC" gz topic -l                  # every topic
docker compose exec "$SVC" gz topic -i -t <topic>       # type, publishers, subscribers
docker compose exec "$SVC" gz topic -f -t <topic>       # inter-message period (seconds)
docker compose exec "$SVC" gz topic -e -n 1 -t <topic>  # one sample message
docker compose exec "$SVC" gz model --list              # entities in the world
docker compose exec "$SVC" gz model -m x500_gimbal --pose
docker compose exec "$SVC" gz model -m x500_gimbal -l   # links and their sensors
```

`gz topic -f` prints the **period**, not the rate: 0.004 s per message is 250 Hz.
For a bounded, reproducible run, `docker compose run --rm -e
GZ_SIM_EXTRA_ARGS="--iterations 1000" gazebo-headless-no-gpu` stops after 4 s of
simulated time instead of running until Ctrl-C.

## What a run publishes

With `world_name=default` and `vehicle_name=x500_gimbal` — the names the shipped
plans use and `mavlink_hub_gz_agent` derives its topics from — a running world
publishes:

| Topic | Type | Rate |
| --- | --- | --- |
| `/world/default/model/x500_gimbal/link/base_link/sensor/imu_sensor/imu` | `gz.msgs.IMU` | 250 Hz |
| `/world/default/model/x500_gimbal/link/base_link/sensor/air_pressure_sensor/air_pressure` | `gz.msgs.FluidPressure` | 250 Hz |
| `/world/default/model/x500_gimbal/link/base_link/sensor/magnetometer_sensor/magnetometer` | `gz.msgs.Magnetometer` | 250 Hz |
| `/world/default/model/x500_gimbal/link/base_link/sensor/navsat_sensor/navsat` | `gz.msgs.NavSat` | 250 Hz |
| `/model/x500_gimbal/pose` | `gz.msgs.Pose_V` | per simulation step |

The four sensor rates come from the models' `update_rate` (all 250 Hz, which is
the reference platform's rate, not upstream's 250/50/100/30). The pose rate has
no `update_rate` to agree with: Harmonic's `PosePublisher` publishes once per
simulation step, so at the world's 250 Hz physics it is observed at about the
same rate as the sensors. It is a consequence of the step size, not a configured
sensor rate.

The model is commanded on:

| Topic | Type | Consumer |
| --- | --- | --- |
| `/x500_gimbal/command/raw_actuators` | `gz.msgs.Double_V`, one value per actuator output (motors 0..3, gimbal aux 4..6) | `gz_double_v_bridge`, which converts it into the two rows below |
| `/x500_gimbal/command/motor_speed` | `gz.msgs.Actuators`, four velocities | the four stock `MulticopterMotorModel` rotors |
| `/model/x500_gimbal/servo_0` | `gz.msgs.Double` | roll joint (`cgo3_horizontal_arm_joint`) |
| `/model/x500_gimbal/servo_1` | `gz.msgs.Double` | pitch joint (`cgo3_camera_joint`) |
| `/model/x500_gimbal/servo_2` | `gz.msgs.Double` | yaw joint (`cgo3_vertical_arm_joint`) |

There are two ways in, and they are not independent: `command/raw_actuators` is
the `gz_agent`'s output and the converter's input, while `command/motor_speed` is
both the converter's output and the rotors' input. Drive one path at a time.

- **Direct.** `gz.msgs.Actuators` on `command/motor_speed` and `gz.msgs.Double`
  on `servo_<i>`, which is what the converter produces.
- **Converted.** `gz.msgs.Double_V` on `command/raw_actuators`, carrying the
  values of a `HIL_ACTUATOR_CONTROLS` message: the four motor channels (0..3)
  first, then the aux outputs. The model's plugin block applies
  `scale 1000 1000 1000 1000`, `offset 0 0 0 0`, `vel_cmd_map 0 1 2 3` and
  `pos_cmd_map 4 5 6`, so a motor value arrives on the rotors multiplied by 1000
  (0.1 → 100, the same level as the direct example below), while `servo_0`,
  `servo_1` and `servo_2` read channels 4, 5 and 6 — the gimbal aux outputs, not
  the motors. The four-entry scale list covers the motors only, so those channels
  keep the converter's documented 1.0 fallback and carry the gimbal angle in
  radians (0.4 → 0.4). The stock `JointPositionController` then clamps to its own
  `cmd_min`/`cmd_max` (±0.3), which is why a direct 0.4 and a converted 0.4 move
  the joints to the same place.

For a hand check, publishing a value on one of them is enough to see a reaction
(100 spins the rotors without lifting the model; 900 lifts it):

```sh
docker compose exec "$SVC" gz topic -t /model/x500_gimbal/servo_0 \
  -m gz.msgs.Double -p "data: 0.2"
docker compose exec "$SVC" gz topic -t /x500_gimbal/command/motor_speed \
  -m gz.msgs.Actuators -p "velocity: 100 velocity: 100 velocity: 100 velocity: 100"
docker compose exec "$SVC" gz topic -t /x500_gimbal/command/raw_actuators \
  -m gz.msgs.Double_V \
  -p "data: 0.1 data: 0.1 data: 0.1 data: 0.1 data: 0.4 data: 0.4 data: 0.4"
```

The third command is the converted path: watch
`gz topic -e -t /x500_gimbal/command/motor_speed` and
`gz topic -e -t /model/x500_gimbal/servo_0` in other shells — the four velocities
read 100 and the joint reads 0.4 (which the controller clamps to 0.3). If nothing
appears on the motor topic, the converter did not load: check that the package's
`gz-plugins/` is mounted and that the run's log has no
`Failed to load system plugin [libpendarlab-gz_double_v_bridge.so]` line.

## Model check

`check-model.sh` is the kit's fixture check: it proves the shipped model and its
world on their own, before the hub is involved. It runs beside Gazebo in the
same container and drives **both** actuator paths through the model — the direct
`Actuators`/`servo_<i>` inputs and the converter's `Double_V` input — one at a
time, capturing the pose around each so the two responses can be compared, and
captures each of the five HIL topics' publish rate into its own file. It
**attaches** to a world that is already running: it starts nothing, stops
nothing, and knows no resource or world path.

One command does the whole procedure from the host:

```sh
cd test/px4_hitl_gz
./run-model-check.sh                                   # the default: `gazebo` (GUI + GPU)
./run-model-check.sh --service gazebo-headless-no-gpu  # or another of the four modes
./run-model-check.sh /path/to/run/dir                  # or a directory of your own
./run-model-check.sh --package /path/to/package/px4_hitl_gz  # a package installed elsewhere
```

It starts the chosen service — `gazebo`, the kit's default mode, unless
`--service` names another of the four (`gazebo-headless`, `gazebo-gui-no-gpu`,
`gazebo-headless-no-gpu`) — runs the check with `docker compose exec`, copies the
check's output directory out with `docker compose cp`, and stops the service
again, but only if it started it, so a world you started yourself is left alone.
An unknown service name is refused with the list of the kit's services.

`--package` (or `PX4_HITL_GZ_PACKAGE`) names the runtime package whose
`gz-plugins/` is mounted; it defaults to `<repo>/install/package/px4_hitl_gz`,
the package the [Build](#build) recipe produces. A relative value is read from
the directory you invoke the script in (the wrapper converts it to an absolute
path before compose sees it). Give an absolute path when you run
`docker compose` by hand instead: compose resolves a relative bind source
against the kit directory. The wrapper refuses to start a
world when the package's `gz-plugins/` is missing, with the build commands in the
message, because a missing bind source would otherwise be created empty and
root-owned on the host.

The default is the GUI + GPU mode, so it needs what that mode needs:
`DISPLAY`, `XAUTHORITY` and an NVIDIA GPU (see [Requirements](#requirements)). On
a machine without them, name the zero-dependency mode:
`./run-model-check.sh --service gazebo-headless-no-gpu`. The check itself never
needs a display in any of the four.

Give it a directory that does not exist yet or is empty: an earlier run's files
are never merged into or overwritten. The copy is the only collection mechanism
(there is no output mount, volume or compose variable), so the files land owned
by you, in one fresh directory per run.

The default is `<timestamp>`d under `${TMPDIR:-/tmp}`, so a normal run writes
nothing into the repository. A **relative** destination is read from the
directory you invoke the script in, like any other path on the command line: run
`./run-model-check.sh runs/run-1` from the kit directory and the evidence lands
in `test/px4_hitl_gz/runs/run-1`. That is allowed on purpose — if you are
working in a checkout, you asked for it — but such a directory is uncommitted
working-tree content, not part of the change, so keep it out of commits.

The manual two-step is the same thing without the wrapper:

```sh
SVC=gazebo-headless-no-gpu   # any of the four modes
docker compose up -d "$SVC"
docker compose exec "$SVC" /usr/local/bin/px4-hitl-gz-check-model
docker compose down "$SVC"
```

(Set `PX4_HITL_GZ_PACKAGE` first if the package is not in the default location.)

`check-model.sh` is mounted read-only at `/usr/local/bin/px4-hitl-gz-check-model`
on every service, exactly like `entrypoint.sh`, so editing it needs no rebuild.
`docker compose exec <service> /usr/local/bin/px4-hitl-gz-check-model --help`
prints the script's own contract.

### What it does

- Waits (bounded) for the five topics above plus `/x500_gimbal/command/motor_speed`,
  and fails naming the missing topic when no world is running. A world that is
  still loading gets a little longer, but the wait is always bounded.
- Waits out the start-up transient, returns the model to rest, and captures
  `/world/default/pose/info` once.
- **Direct path.** Publishes `gz.msgs.Actuators` **100** on all four channels of
  `/x500_gimbal/command/motor_speed` and `gz.msgs.Double` **0.4** on
  `/model/x500_gimbal/servo_{0,1,2}`, echoes the actuator message to show it
  arrived, captures the pose again and reports what moved. 100 spins the rotors
  without lifting the model — a take-off is not what this check wants, and an
  unchanged altitude is correct. (The manual inspection this check grew out of
  used 900, which does lift; do not reuse it.)
- **Converted path.** Returns the model to rest (both paths write
  `command/motor_speed`, so one would otherwise be mistaken for the other), then
  publishes `gz.msgs.Double_V` on `/x500_gimbal/command/raw_actuators` — **0.1**
  on the four motor channels and **0.4** on the three gimbal aux channels, the
  shape a `HIL_ACTUATOR_CONTROLS` message has — after starting subscribers on
  `command/motor_speed` and `servo_{0,1,2}`. It reports the `Actuators` the
  converter produced next to the `Double_V` that was commanded (0.1 × scale 1000
  is `velocity: 100`, the direct path's level), the three `servo_<i>` values the
  `pos_cmd_map` positions produced (0.4 from the unscaled aux channels, the direct
  path's target), and the second pose report. It also records the subscriber count
  of `command/raw_actuators`, which is the converter.
  If no `Actuators` message appears on `command/motor_speed` after that publish,
  the converter is not consuming the raw command (not built, not mounted, or not
  loaded) and the check stops non-zero saying so, instead of reporting a healthy
  run in which nothing moved.
- Captures `gz topic -f` for 5 s per topic and reports the observed rate.

### What it writes

| File | Content |
| --- | --- |
| `summary.txt` | what the check printed, in the same words |
| `imu.rate`, `air_pressure.rate`, `magnetometer.rate`, `navsat.rate`, `pose.rate` | the `gz topic -f` output of each topic |
| `pose-before-direct.txt`, `pose-after-direct.txt` | one `/world/default/pose/info` sample each, around the direct commands |
| `pose-before-converted.txt`, `pose-after-converted.txt` | the same pair around the `Double_V` command |
| `motor-speed-echo-direct.txt` | the `Actuators` message the direct command produced |
| `motor-speed-echo-converted.txt` | the `Actuators` message the converter produced |
| `servo_0-echo-converted.txt`, `servo_1-echo-converted.txt`, `servo_2-echo-converted.txt` | the `Double` each joint received through `pos_cmd_map` |
| `motor-speed-info.txt` | `gz topic -i` for the motor topic: type and subscribers (four expected) |
| `raw-actuators-info.txt` | `gz topic -i` for the converter's input: type and subscriber (one expected) |
| `topics.txt`, `topics-available.txt` | the expected topics and what `gz topic -l` listed |
| `gazebo-version.txt` | `gz sim --versions`, the resolved version for the run record |

### How to read it

- **The rates.** The four sensors are 250 Hz each, from the models'
  `update_rate`; ±20% of that (200–300 Hz) is the tolerance. `gz topic -f` prints
  the inter-message **period** in seconds, not a rate: 0.004 s is 250 Hz. The
  check converts it and reports the median of the per-window averages after
  dropping the first window, because a fresh subscriber's first interval is
  measured from subscription time and always reads fast.
- **The pose topic.** `/model/x500_gimbal/pose` has no `update_rate` to agree
  with: `PosePublisher` emits once per simulation step, so at the world's 250 Hz
  physics it looks like 250 Hz. The rate is recorded, never compared.
- **The motion, per path.** Each path has its own before/after pair and its own
  section. The rotors turn (their orientations change, and the ccw/cw pair turns
  the other way) and the three gimbal links travel on both paths; `base_link`
  keeps its altitude. Same links, same direction — that is what shows the
  converted path reaches the same actuators, not merely that something published.
- **The arithmetic.** The converted section prints the commanded `Double_V` and
  the `Actuators` it produced: `0.1` on the four motor channels must read as four
  `velocity: 100`. It is evidence of a conversion, not only of a publish, because
  `command/motor_speed` is the direct path's input and nothing else here writes
  it. The `servo_<i>-echo-converted.txt` files show the `pos_cmd_map` positions:
  `servo_0/1/2` must read **0.4**, the value of aux channels 4/5/6 rather than the
  0.1 the motors received, which is what proves the joints are taken from the aux
  outputs and not from the motor channels. The joint controllers clamp both paths
  to `cmd_max` 0.3, so the same clamped travel appears on both.
- **What is not judged.** The start-up transient, rate jitter, and Gazebo's
  shutdown message (see [Cautions](#cautions)) are recorded deviations, not
  failures. The check exits 0 when it produced its evidence even if a rate is
  outside tolerance, and non-zero only for a mechanical failure: no running
  world, a required topic or link that never appears, a rejected publish, no
  converted output after the `Double_V` publish, an unwritable output directory,
  a bad argument. Pass or fail for the observations is the reader's call.
- **A converter that is not there.** Point `PX4_HITL_GZ_PACKAGE` at a package
  whose `gz-plugins/` is empty (for example a copy with the library removed) and
  the world still runs: Gazebo logs a failed plugin load, the direct path still
  moves the model, and the check exits non-zero at the converted path, naming the
  missing `Actuators` on `command/motor_speed`. That is the fail-loudly case for a
  bundle that ships no usable converter. (A package directory with no
  `gz-plugins/` at all is refused earlier by `run-model-check.sh`, because compose
  would create the missing bind source as an empty root-owned directory.)

## What the model should show

An x500 airframe — one body, four arms with `5010` motor bases, propellers
`1345`, and the HFD/CF body material — resting on the ground plane with the
three-axis gimbal under it: the mount, vertical arm, horizontal arm and the camera
body, hanging from `base_link` through `GimbalAttachJoint`. The pose publisher is
attached at the model level, so `/model/x500_gimbal/pose` carries the model's own
pose, not the links'.

The gimbal camera is present but does not render automatically: it is out of the
HITL path and a 1280x720 stream at 30 Hz is wasted load in a headless run. Its
`camera_info`/`image` topics exist (the `Sensors` system advertises them), but it
only produces images if something subscribes and requests them.

In the GUI the model is at the world origin, upright, sitting on the ground with
no motors turning; without motor commands it stays there.

## Rendering

"Headless" means no window, not no rendering: `gz sim -s --headless-rendering`
still creates an offscreen context, because the gimbal camera is a sensor like
any other. The four HIL sensors (IMU, air pressure, magnetometer, NavSat) do not
render at all, so the two no-gpu services run the whole demo on llvmpipe.
`gazebo` and `gazebo-headless` ask for the host's NVIDIA GPU instead.

The GPU modes are **NVIDIA-only by construction**, not merely tested on NVIDIA:
`gpus: all` becomes an NVIDIA device request, `NVIDIA_DRIVER_CAPABILITIES`
selects which driver libraries are mounted, and the two vendor variables name
NVIDIA's EGL and GLX implementations by file. On an AMD or Intel machine the GPU
modes fail rather than fall back, and the supported answer is the matching
no-gpu mode, which needs no GPU at all. Making the GPU modes vendor-neutral would
mean a second set of services (Mesa's `dri` drivers plus `/dev/dri`), which this
kit deliberately does not carry.

```yaml
gpus: all
environment:
  NVIDIA_DRIVER_CAPABILITIES: all
  __EGL_VENDOR_LIBRARY_FILENAMES: /usr/share/glvnd/egl_vendor.d/10_nvidia.json
  __GLX_VENDOR_LIBRARY_NAME: nvidia
  __NV_PRIME_RENDER_OFFLOAD: "1"
  LIBGL_ALWAYS_SOFTWARE: "0"
```

Each line has a job:

- `gpus: all` — the Compose form of `docker run --gpus all`. It needs the
  [NVIDIA Container Toolkit](https://docs.nvidia.com/datacenter/cloud-native/container-toolkit/latest/install-guide.html)
  on the host and nothing in `/etc/docker/daemon.json`. (`runtime: nvidia` would
  be the literal `--runtime=nvidia` equivalent, but it also requires the runtime
  to be registered in the daemon, which needs a Docker restart.)
- `NVIDIA_DRIVER_CAPABILITIES: all` — the default is `compute,utility`, which
  carries no GL/EGL libraries; `all` adds `graphics`, which ogre2 needs.
- `__EGL_VENDOR_LIBRARY_FILENAMES` — the fix for
  `libEGL warning: egl: failed to create dri2 screen`, and it is what the
  **offscreen** path uses. Both Mesa (`50_mesa.json`) and the NVIDIA driver
  (`10_nvidia.json`) register a GLVND EGL vendor, and GLVND picks Mesa's, which
  tries to open a DRI2/DRM screen and fails in a container. Naming only the
  NVIDIA file makes the EGL context the GPU one.
- `__GLX_VENDOR_LIBRARY_NAME` + `__NV_PRIME_RENDER_OFFLOAD` — GLX is the other
  half, and it is what Qt and the GUI's render engine use for a window. Without
  them the window is drawn by Mesa on the integrated GPU even though the NVIDIA
  GPU is present; on a PRIME/Optimus host the vendor name alone fails to create
  the context. Inert in `gazebo-headless`, where no GLX is opened.
- `LIBGL_ALWAYS_SOFTWARE: "0"` — the image sets it to `1`, so `"0"` is what
  stops llvmpipe from being forced in the GPU modes.

The `dri2` warning appears on the host too whenever Mesa is the EGL vendor; it is
not specific to the container and not a fault of the world.

To check what a run actually got, look at which library the Gazebo process
mapped — that is the ground truth, not the absence of warnings:

```sh
docker compose up -d gazebo-headless
docker compose exec gazebo-headless sh -c \
  'for p in $(pgrep -f "gz sim"); do grep -oE "lib(EGL|GLX)_(nvidia|mesa)[^ ]*" /proc/$p/maps; done | sort -u'
```

`libEGL_nvidia.so.*` / `libGLX_nvidia.so.*` alone means hardware; a `_mesa` line
means it fell back to software. `nvidia-smi pmon -c 1` on the host is the
independent check: it lists the Gazebo process (as `G`, graphics) only when a GPU
context exists. The camera can be checked from inside as well:

```sh
docker compose exec gazebo-headless gz topic -e -n 3 \
  -t /world/default/model/x500_gimbal/link/camera_link/sensor/camera/image
```

Nothing has to be edited to run without a GPU or without the toolkit: that is
what `gazebo-gui-no-gpu` and `gazebo-headless-no-gpu` are for. Everything except
the camera's frame rate is unchanged.

## Cautions

- **The resources, the entrypoint, the check and the converter must be mounted,
  not copied.** Every service in `docker-compose.yml` mounts
  `../../resources/px4_hitl_gz/gazebo-resources` at `/gazebo-resources:ro`,
  `./entrypoint.sh` at `/usr/local/bin/px4-hitl-gz-entrypoint:ro`,
  `./check-model.sh` at `/usr/local/bin/px4-hitl-gz-check-model:ro` and the
  runtime package's `gz-plugins/` at `/gazebo-plugins:ro`. A hand-run
  `docker run` has to mount all four, because none of them is in the image and
  the entrypoint hardcodes `/gazebo-resources` as the resource root and
  `/gazebo-plugins` as the plugin search path:

  ```sh
  PKG=${PX4_HITL_GZ_PACKAGE:-$PWD/../../install/package/px4_hitl_gz}
  docker run --rm \
    -v "$PWD/../../resources/px4_hitl_gz/gazebo-resources:/gazebo-resources:ro" \
    -v "$PWD/entrypoint.sh:/usr/local/bin/px4-hitl-gz-entrypoint:ro" \
    -v "$PWD/check-model.sh:/usr/local/bin/px4-hitl-gz-check-model:ro" \
    -v "$PKG/gz-plugins:/gazebo-plugins:ro" \
    px4_hitl_gz-gazebo:local --headless
  ```

  The entrypoint sets `GZ_SIM_RESOURCE_PATH` to the mount's `models/` directory
  itself, because Gazebo resolves `model://<name>` against the listed directory;
  pointing it at `gazebo-resources` alone makes every include fail. It sets
  `GZ_SIM_SYSTEM_PLUGIN_PATH` to `/gazebo-plugins` for the same reason: that is
  the one directory the converter can come from, and it warns at start-up when
  the library is not there. Without the check mount,
  `px4-hitl-gz-check-model` simply is not there; the check itself needs nothing
  else.
- **Gazebo's unclean shutdown is not a model fault.** Gazebo sometimes reports
  `corrupted size vs. prev_size` (or a similar allocator message) while it tears
  down, and may exit non-zero on Ctrl-C. That is recorded as environment risk
  R-03 in `artifacts/MHS-22-px4-hitl-gz-test-path.md`; treat it as an environment
  deviation, not as a failure of this world or model. The model check does not
  shut Gazebo down, so it never sees this; `run-model-check.sh` owns the teardown
  and ignores its status, so the message cannot become a check failure.
- **Rendering falls back to software silently.** Choosing `gazebo` or
  `gazebo-headless` is the only thing that turns hardware rendering on; if the
  toolkit is missing, Compose fails loudly (`could not select device driver ""
  with capabilities: [[gpu]]`), but a misconfigured vendor list degrades to
  llvmpipe with only a `libEGL` warning. [`Rendering`](#rendering) says how to
  check which one you got.
- **`gz_frame_id` warnings are expected.** The models carry Gazebo's
  `<gz_frame_id>` extension, which plain SDF parsing reports as an unknown
  element; Gazebo itself reads it and stamps the sensor messages' `frame_id` with
  `base_link`.
- **Version drift.** The image installs the current `gz-harmonic` from the OSRF
  repository, not a pinned patch release. Record `gz sim --versions` per run
  (the artifact's §7.1 asks for it) so a behaviour change can be attributed.

## Provenance

The model family and the world are vendored third-party BSD-3-Clause content from
[PX4/PX4-gazebo-models](https://github.com/PX4/PX4-gazebo-models) at `e5997f4`.
`resources/px4_hitl_gz/gazebo-resources/README.md` records the exact upstream
paths, the licence of each model directory, the no-ARRC statement and every local
deviation from upstream. The kit needs no private image, repository or
credentials: the image is `ubuntu:jammy` plus the public OSRF Gazebo packages, and
the resources come from this repository.
