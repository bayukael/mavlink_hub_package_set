# px4_hitl_gz Gazebo demo test kit

This `test/px4_hitl_gz/` folder holds the **test kit** for the Gazebo half of the
`px4_hitl_gz` bundle: a container that runs the bundle's demo world, and the
entrypoint that starts it. It is not part of the runtime package and it changes
nothing that is installed.

The demo is the public PX4 `x500_gimbal` model family (an x500 airframe with a
three-axis camera gimbal) in a world named `default`, shipped by the bundle under
`resources/px4_hitl_gz/gazebo-resources/` and installed to
`<package>/share/gazebo-resources/`. The kit **mounts that source tree read-only**
instead of baking it into the image, so an SDF edit needs no image rebuild and
the SDF stays the single source of truth.

Nothing here argues about pass or fail: this kit runs the world and leaves the
observation to a human or to a later check script. What a run is expected to show
is listed below and in
[`resources/px4_hitl_gz/gazebo-resources/README.md`](../../resources/px4_hitl_gz/gazebo-resources/README.md).

## Layout

```
test/px4_hitl_gz/
├── README.md            # this file
├── Dockerfile           # ubuntu:jammy + gz-harmonic (OSRF apt repository)
├── entrypoint.sh        # prepares Gazebo's environment, runs `gz sim -r` on the world
├── docker-compose.yml   # mounts the resource tree read-only, sets GZ_SIM_RESOURCE_PATH
├── docker-compose.gui.yml  # GUI overlay: X socket, X cookie, /dev/dri, --gui
└── fake-autopilot/      # the MAVLink HIL test double (a separate CMake project)
```

`fake-autopilot/` is not used by this kit: it is the HIL test double, built
separately against a bundle install prefix, and it needs the hub, not Gazebo.

## Requirements

- Docker (with the compose plugin) on the machine that runs the demo.
- Network access while the image is built (the OSRF apt repository).
- A display only for the GUI mode; the headless mode needs none. The GUI overlay
  additionally needs `DISPLAY` and **`XAUTHORITY` set**: it mounts the file that
  variable names as the container's X cookie. See [GUI](#gui).
- An NVIDIA GPU with the
  [NVIDIA Container Toolkit](https://docs.nvidia.com/datacenter/cloud-native/container-toolkit/latest/install-guide.html)
  for the hardware-rendering default in `docker-compose.yml`. Without one, the
  demo still runs: see [Rendering](#rendering).
- No autopilot, no hub and no hardware. The kit runs Gazebo alone; the `gz_agent`
  runs on the host side when the full loop is assembled.

## Build

```sh
cd test/px4_hitl_gz
docker compose build
```

That is the whole build: the image contains Gazebo Harmonic and no repository
content. The world, the models and their meshes are mounted at run time, and the
build works from a clean clone.

## How to run

Headless (the default, and the unattended path):

```sh
cd test/px4_hitl_gz
docker compose up --build      # Ctrl-C to stop
```

The container starts `gz sim -r -s --headless-rendering` on `worlds/default.sdf`
with `GZ_SIM_RESOURCE_PATH` pointing at the mounted `models/` directory. All five
topics publish, but there is no GUI window: inspect them from a shell in the same
container (below) or from the host with the same `GZ_PARTITION`.

### GUI

The base compose file deliberately has no display wiring, so it runs unattended
anywhere. The GUI is an overlay on top of it:

```sh
cd test/px4_hitl_gz
docker compose -f docker-compose.yml -f docker-compose.gui.yml run --rm gazebo
```

`up` works too (the overlay sets the service command to `--gui`); `run` returns
to the shell when the window closes.

The overlay needs three things from the host, and all three are environment, not
configuration:

- **`DISPLAY`** — the overlay refuses to start without it. A GUI with no display
  fails deep inside Qt instead, with a stack trace that says nothing useful.
- **`XAUTHORITY` must be set** — it is the path of the session's X cookie, and
  the overlay mounts that file at `/root/.Xauthority` (the container runs as
  root, so that is where Xlib looks). A GDM/Xorg session has something like
  `/run/user/1000/gdm/Xauthority`. Confirm both with:
  ```sh
  echo "DISPLAY=$DISPLAY"; echo "XAUTHORITY=$XAUTHORITY"
  ```
- A reachable X server — the overlay mounts `/tmp/.X11-unix`.

If the run still prints

```text
Authorization required, but no authorization protocol specified
qt.qpa.xcb: could not connect to display :1
```

then the mounted cookie is not the one that display accepts: `XAUTHORITY` is
empty, or it points at another session's file. Either point it at the right file

```sh
XAUTHORITY=/path/to/cookie \
  docker compose -f docker-compose.yml -f docker-compose.gui.yml run --rm gazebo
```

or authorize the container's root user on the display and skip the cookie:

```sh
xhost +SI:localuser:root     # local connections for uid 0 only, once per X session
docker compose -f docker-compose.yml -f docker-compose.gui.yml up
xhost -SI:localuser:root     # revoke when done
```

`xhost +` is deliberately not the recipe here: it opens the display to every
local user and to remote hosts.

Two overlay details worth knowing: `QT_X11_NO_MITSHM=1` with `shm_size: 1gb`
keeps Qt off the shared-memory image path, and `/dev/dri` is mounted because Qt
draws its window through **GLX**, which is Mesa on this image and needs the DRM
device — independent of the NVIDIA EGL vendor that the headless path pins (see
[Rendering](#rendering)). Forcing `__GLX_VENDOR_LIBRARY_NAME=nvidia` instead
fails to create the context on a PRIME/Xorg session.

GUI rendering is a convenience; the headless path is what the follow-up checks
use, and the GUI adds nothing to the sensor topics.

### Entrypoint options

```
px4-hitl-gz-entrypoint [--gui | --headless] [--world <name|path>]
```

- `--headless` (default) — server only, offscreen rendering.
- `--gui` — start the GUI too.
- `--world <name|path>` — another world under `worlds/` (name, `.sdf` optional)
  or a path to an `.sdf`. Defaults to `$GZ_WORLD`, then `default`.
- `GZ_SIM_EXTRA_ARGS` — extra `gz sim` arguments, word-split on purpose (e.g.
  `GZ_SIM_EXTRA_ARGS="--iterations 250 --verbose 4"`), useful for a bounded run.
- `GZ_RESOURCES_ROOT` — where the resource tree is mounted (default
  `/gazebo-resources`).

Example: a fixed-length run instead of an unattended one:

```sh
docker compose run --rm -e GZ_SIM_EXTRA_ARGS="--iterations 1000" gazebo --headless
```

## Inspecting a running world

Everything is done with the Gazebo CLI inside the same container:

```sh
docker compose exec gazebo gz topic -l                  # every topic
docker compose exec gazebo gz topic -i -t <topic>       # type, publishers, subscribers
docker compose exec gazebo gz topic -f -t <topic>       # inter-message period (seconds)
docker compose exec gazebo gz topic -e -n 1 -t <topic>  # one sample message
docker compose exec gazebo gz model --list              # entities in the world
docker compose exec gazebo gz model -m x500_gimbal --pose
docker compose exec gazebo gz model -m x500_gimbal -l   # links and their sensors
```

`gz topic -f` prints the **period**, not the rate: 0.004 s per message is 250 Hz.
For a bounded, reproducible run, `docker compose run --rm -e
GZ_SIM_EXTRA_ARGS="--iterations 1000" gazebo --headless` stops after 4 s of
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
| `/x500_gimbal/command/motor_speed` | `gz.msgs.Actuators`, four velocities | the four stock `MulticopterMotorModel` rotors |
| `/model/x500_gimbal/servo_0` | `gz.msgs.Double` | roll joint (`cgo3_horizontal_arm_joint`) |
| `/model/x500_gimbal/servo_1` | `gz.msgs.Double` | pitch joint (`cgo3_camera_joint`) |
| `/model/x500_gimbal/servo_2` | `gz.msgs.Double` | yaw joint (`cgo3_vertical_arm_joint`) |

For a hand check, publishing a value on one of them is enough to see a reaction:

```sh
docker compose exec gazebo gz topic -t /model/x500_gimbal/servo_0 \
  -m gz.msgs.Double -p "data: 0.2"
docker compose exec gazebo gz topic -t /x500_gimbal/command/motor_speed \
  -m gz.msgs.Actuators -p "velocity: 900 velocity: 900 velocity: 900 velocity: 900"
```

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

The four HIL sensors (IMU, air pressure, magnetometer, NavSat) do not render
anything, so the demo passes with no GPU at all. The gimbal camera does render,
and `docker-compose.yml` asks for the host's NVIDIA GPU so that it renders in
hardware:

```yaml
gpus: all
environment:
  NVIDIA_DRIVER_CAPABILITIES: all
  __EGL_VENDOR_LIBRARY_FILENAMES: /usr/share/glvnd/egl_vendor.d/10_nvidia.json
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
- `__EGL_VENDOR_LIBRARY_FILENAMES` — the actual fix for
  `libEGL warning: egl: failed to create dri2 screen`. Both Mesa
  (`50_mesa.json`) and the NVIDIA driver (`10_nvidia.json`) register a GLVND EGL
  vendor, and GLVND picks Mesa's, which tries to open a DRI2/DRM screen and fails
  in a container. Naming only the NVIDIA vendor file makes the offscreen EGL
  context the GPU one.
- `LIBGL_ALWAYS_SOFTWARE: "0"` — the image sets it to `1` and the entrypoint
  defaults it to `1` (`${LIBGL_ALWAYS_SOFTWARE:-1}`), so `"0"` is what stops
  llvmpipe from being forced.

The `dri2` warning shows up on the host too whenever Mesa is the EGL vendor; it
is not specific to the container and not a fault of the world.

To check what a run actually got, look at which EGL library the Gazebo process
mapped — this is the ground truth, not the absence of warnings:

```sh
docker compose up -d
docker compose exec gazebo sh -c \
  'for p in $(pgrep -f "gz sim"); do grep -oE "libEGL_(nvidia|mesa)[^ ]*" /proc/$p/maps; done | sort -u'
```

`libEGL_nvidia.so.*` alone means hardware; a `libEGL_mesa.so.*` line means it fell
back to software. The camera can be checked from the outside as well:

```sh
docker compose exec gazebo gz topic -e -n 3 \
  -t /world/default/model/x500_gimbal/link/camera_link/sensor/camera/image
```

To run on software rendering instead (no NVIDIA GPU, or a machine where the
toolkit is not installed), remove the `gpus: all` line and the
`__EGL_VENDOR_LIBRARY_FILENAMES` and `NVIDIA_DRIVER_CAPABILITIES` variables, and
set `LIBGL_ALWAYS_SOFTWARE: "1"`. Everything except the camera's frame rate is
unchanged.

All of the above is the **headless** path: `gz sim -s` renders offscreen through
EGL, which is what the vendor-list line steers. The GUI overlay is a different
path — Qt draws its window through GLX, which this image serves from Mesa, so
the GUI needs `/dev/dri` and is unaffected by `__EGL_VENDOR_LIBRARY_FILENAMES`.
See [GUI](#gui).

## Cautions

- **The resources must be mounted, not copied.** `docker-compose.yml` mounts
  `../../resources/px4_hitl_gz/gazebo-resources` at `/gazebo-resources:ro`. If you
  run the image by hand, mount it yourself and set `GZ_SIM_RESOURCE_PATH` to its
  `models/` directory: Gazebo resolves `model://<name>` against the listed
  directory itself, not its `models/` subdirectory, so pointing at
  `gazebo-resources` alone makes every include fail.
- **Gazebo's unclean shutdown is not a model fault.** Gazebo sometimes reports
  `corrupted size vs. prev_size` (or a similar allocator message) while it tears
  down, and may exit non-zero on Ctrl-C. That is recorded as environment risk
  R-03 in `artifacts/MHS-22-px4-hitl-gz-test-path.md`; treat it as an environment
  deviation, not as a failure of this world or model.
- **Rendering falls back to software silently.** The GPU lines in
  `docker-compose.yml` are the only thing that turns hardware rendering on; if
  the toolkit is missing, Compose fails loudly (`could not select device driver
  "" with capabilities: [[gpu]]`), but a misconfigured EGL vendor list degrades to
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
