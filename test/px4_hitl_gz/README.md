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
├── docker-compose.yml   # four run modes; see "How to run"
└── fake-autopilot/      # the MAVLink HIL test double (a separate CMake project)
```

`fake-autopilot/` is not used by this kit: it is the HIL test double, built
separately against a bundle install prefix, and it needs the hub, not Gazebo.

## Requirements

- Docker (with the compose plugin) on the machine that runs the demo.
- Network access while the image is built (the OSRF apt repository).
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

```sh
cd test/px4_hitl_gz
docker compose build
```

That is the whole build: the image contains Gazebo Harmonic and no repository
content. The world, the models, their meshes and `entrypoint.sh` are mounted at
run time read-only, so an SDF or entrypoint edit takes effect on the next `up`
with no rebuild, and the build works from a clean clone.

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

Always **name the service**: naming it enables its profile implicitly, so no
`--profile` flag is ever needed, and it is what keeps the unprofiled `gazebo`
service out of the other modes. `docker compose --profile headless up` *without*
a service name would start `gazebo` as well — two Gazebos on one world.

Every command that inspects a run takes the same service name, e.g.

```sh
SVC=gazebo-headless-no-gpu
docker compose up -d "$SVC"
docker compose exec "$SVC" gz topic -l
docker compose down
```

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
mounts the resource tree at exactly `/gazebo-resources`.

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
| `/x500_gimbal/command/motor_speed` | `gz.msgs.Actuators`, four velocities | the four stock `MulticopterMotorModel` rotors |
| `/model/x500_gimbal/servo_0` | `gz.msgs.Double` | roll joint (`cgo3_horizontal_arm_joint`) |
| `/model/x500_gimbal/servo_1` | `gz.msgs.Double` | pitch joint (`cgo3_camera_joint`) |
| `/model/x500_gimbal/servo_2` | `gz.msgs.Double` | yaw joint (`cgo3_vertical_arm_joint`) |

For a hand check, publishing a value on one of them is enough to see a reaction:

```sh
docker compose exec "$SVC" gz topic -t /model/x500_gimbal/servo_0 \
  -m gz.msgs.Double -p "data: 0.2"
docker compose exec "$SVC" gz topic -t /x500_gimbal/command/motor_speed \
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

- **The resources and the entrypoint must be mounted, not copied.** Every service
  in `docker-compose.yml` mounts `../../resources/px4_hitl_gz/gazebo-resources` at
  `/gazebo-resources:ro` and `./entrypoint.sh` at
  `/usr/local/bin/px4-hitl-gz-entrypoint:ro`. A hand-run `docker run` has to mount
  both, because the entrypoint is not in the image and it hardcodes
  `/gazebo-resources` as the resource root:

  ```sh
  docker run --rm \
    -v "$PWD/../../resources/px4_hitl_gz/gazebo-resources:/gazebo-resources:ro" \
    -v "$PWD/entrypoint.sh:/usr/local/bin/px4-hitl-gz-entrypoint:ro" \
    px4_hitl_gz-gazebo:local --headless
  ```

  The entrypoint sets `GZ_SIM_RESOURCE_PATH` to the mount's `models/` directory
  itself, because Gazebo resolves `model://<name>` against the listed directory;
  pointing it at `gazebo-resources` alone makes every include fail.
- **Gazebo's unclean shutdown is not a model fault.** Gazebo sometimes reports
  `corrupted size vs. prev_size` (or a similar allocator message) while it tears
  down, and may exit non-zero on Ctrl-C. That is recorded as environment risk
  R-03 in `artifacts/MHS-22-px4-hitl-gz-test-path.md`; treat it as an environment
  deviation, not as a failure of this world or model.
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
