# px4_hitl_gz observation setup

This `test/px4_hitl_gz/` folder holds the **observation setup** for the Gazebo
half of the `px4_hitl_gz` bundle: a container that builds and runs the bundle's
runtime package with the shipped demo world, plus the four ways of looking at
what that package does. It is not part of the runtime package and it changes
nothing that the package installs.

It is an aid for a human, not an acceptance test. A run **records** what the
package does and writes it into a per-run report directory; it asserts no
thresholds and no PASS/FAIL verdict. The exit status is non-zero only for a
mechanical failure (an unset or unknown mode, a missing report directory, a
world that never published its topics, a rejected publish, no converter, a bad
argument). What the observations mean is the tester's call.

The demo is the public PX4 `x500_gimbal` model family (an x500 airframe with a
three-axis camera gimbal) in a world named `default`, shipped by the bundle under
`resources/px4_hitl_gz/gazebo-resources/` and installed to
`<package>/share/gazebo-resources/`. The setup **mounts that source tree
read-only** instead of using the package's copy, so an SDF edit needs no image
rebuild, the SDF stays the single source of truth, and every mode always runs the
same world.

The model's actuator converter, `gz_double_v_bridge`, and the hub with its
`gz_agent` come from the bundle's runtime package. The image builds that package
and FakeAutopilot, so a clean clone is enough: no host package, no host
FakeAutopilot and no host toolchain are needed for the default path. The
`px4_sitl` mode additionally needs PX4 SITL, which its own image builds from the
upstream tag; see [Building PX4 SITL](#building-px4-sitl). The `hitl` mode
additionally needs a real autopilot on a USB serial link; see
[`hitl`](#hitl).

## Layout

```
test/px4_hitl_gz/
├── README.md                        # this file
├── Dockerfile                       # multi-stage: builds the package + FakeAutopilot, runs gz-harmonic
├── entrypoint.sh                    # owns a run: mode, report directory, Gazebo, the selected check
├── check-gz-double-v-bridge.sh      # bridge mode: the model and its converter, both actuator paths
├── check-mavlink-hub-gz-agent.sh    # agent mode: the packaged hub + gz_agent + FakeAutopilot
├── check-px4-sitl.sh                # px4_sitl mode: the packaged hub + gz_agent + PX4 over a socat PTY
├── check-hitl.sh                    # hitl mode: the packaged hub + gz_agent + the real autopilot on USB
├── start-test.sh                    # host starter: up -d, then attach for the TUI
├── config/
│   ├── hub.json                     # app config (same library lists as the package's udp config)
│   ├── user-plan.json               # one UDP endpoint + one gz_agent
│   ├── hub-px4-sitl.json            # the same app config, pointing at the plan below
│   ├── user-plan-px4-sitl.json      # one serial endpoint on the socat PTY + heartbeat + gz_agent
│   ├── hub-hitl.json                # the same app config, pointing at the plan below
│   └── user-plan-hitl.json          # one serial endpoint on the USB device + heartbeat (SYS_ID 203) + gz_agent
├── override-placeholder/README      # inert mount source when PX4_HITL_GZ_PACKAGE is unset
├── px4-sitl/                        # PX4 SITL: its own image, its entrypoint and its startup script
│   ├── Dockerfile                   # builds px4_sitl_default from the v1.16.2 tag
│   ├── entrypoint.sh                # waits for the kit's socket, runs PX4, records its identity
│   └── startup.sh                   # PX4's own rcS, then a full parameter dump into the report
├── docker-compose.yml               # four rendering services, four observation modes, the px4-sitl service
├── docker-compose.hitl.yml          # hitl only: the host's USB serial device
└── fake-autopilot/                  # the MAVLink HIL test double (a separate CMake project)
```

The entrypoint and the four check scripts are mounted into the container at run
time, never copied into the image, so editing them needs no rebuild. The same is
true of `config/` and the resource tree. All of those mounts are read-only; the
report directory is the only writable mount. `start-test.sh` is the exception: it
runs on the host and calls compose, so it is not mounted into the container. The
two files in `px4-sitl/` are mounted the same way, so editing PX4's start-up or
entrypoint needs no rebuild of the PX4 image either. `docker-compose.hitl.yml` is
a host-side compose file like `start-test.sh`: it is added with `-f` for the
`hitl` mode and never enters a container.

## Requirements

- Docker (with the compose plugin) on the machine that runs the setup.
- Network access while the image is built: the OSRF apt repository for Gazebo,
  and GitHub for the ten repositories the bundle's superbuild clones.
- **An NVIDIA GPU**, with the
  [NVIDIA Container Toolkit](https://docs.nvidia.com/datacenter/cloud-native/container-toolkit/latest/install-guide.html),
  for the two GPU services (`gazebo`, `gazebo-headless`). "GPU" here always means
  an NVIDIA GPU: the GPU request, the driver capabilities and the EGL/GLX vendor
  pins are all NVIDIA-specific, and neither AMD nor Intel GPUs are wired up. Use
  the two no-gpu services on those machines. See [Rendering](#rendering).
- A display, `DISPLAY` and **`XAUTHORITY` set** for the two GUI services
  (`gazebo`, `gazebo-gui-no-gpu`): they mount the file that variable names as the
  container's X cookie. See [GUI](#gui).
- Nothing beyond Docker for `gazebo-headless-no-gpu`, which renders on software
  OpenGL. That is the service the verification runs use.
- No autopilot, no PX4, no QGC and no hardware for `bridge` and `agent`:
  FakeAutopilot stands in for the autopilot and the hub is part of the run.
  Everything else is built and installed inside Docker; nothing has to be built
  or installed on the host.
- For `px4_sitl` only: the PX4 image is built once (inside Docker, from the
  upstream tag), and a QGroundControl is the instrument the tester connects. QGC
  runs on the host in the verification runs; the kit never carries a QGC binary
  or a path to one. The mode needs host networking for its PX4 container, so it
  is Linux-only like the rest of the kit.
- For `hitl` only: a PX4 autopilot on a USB serial link, plugged in **before** the
  run. The device is the one thing the image cannot supply: `docker-compose.hitl.yml`
  maps it into the container, and there is no hotplug support. The default is
  `/dev/ttyACM0`; see [`hitl`](#hitl) for the mapping, the device override and the
  host permission requirement. The autopilot also has to be built and configured
  for HITL (a firmware with `pwm_out_sim`, and `SYS_HITL` set to 1); that is the
  board's side and the [`hitl`](#hitl) section says what it needs. No host
  toolchain is needed.

## Build

One build, from a clean clone, with no host toolchain:

```sh
cd test/px4_hitl_gz
docker compose build
```

The image is a two-stage build whose context is the repository root
(`context: ../..` in `docker-compose.yml`; the root `.dockerignore` keeps `.git`,
`install/`, `build*/` and `test/px4_hitl_gz/fake-autopilot/build/` out of it):

- The **builder** stage installs the bundle's build requirements (CMake, Ninja, a
  C++17 compiler, Git, `libgtest-dev`, and the Harmonic development packages the
  bundle's `find_package` calls need: `gz-cmake3`, `gz-common5`, `gz-msgs10`,
  `gz-transport13`, `gz-plugin2`, `gz-sim8`, `sdformat14`), copies only
  `CMakeLists.txt`, `bundles/`, `cmake/` and `resources/`, runs the documented
  `-DBUNDLE=px4_hitl_gz` configure/build/install into `/opt/prefix`, then builds
  `fake-autopilot/` against that prefix.
- The **runtime** stage is the Gazebo Harmonic image and receives only
  `/opt/prefix/package/px4_hitl_gz` (at `/px4_hitl_gz`) and the `fake-autopilot`
  binary (at `/usr/local/bin/fake-autopilot`).

The first build is **minutes, not seconds**: it clones and compiles all ten
dependencies. It needs GitHub for those clones, and a slow first build is the
package build, not a hang. One dependency declares its submodule over SSH
upstream, so the builder rewrites `git@github.com:` to `https://` for its git
operations: a clean clone builds without an SSH key or a GitHub account. The
split is deliberate: an edit to the entrypoint, a script, the README or a model
never rebuilds the package layer, and an edit to FakeAutopilot rebuilds only that
binary's layer.

The package that ships in the image is the delivered artifact - the hub, its
plugins and their libraries, and the converter under `gz-plugins/` - not a host
side effect. To iterate on a component without rebuilding the image, see
[Development](#development).

### Building PX4 SITL

`px4_sitl` is the only mode with a second image. It is separate on purpose: a PX4
build is large and slow, and the runtime image that `bridge` and `agent` use must
stay exactly as it is. Building it adds nothing to those layers, and editing the
kit never invalidates the PX4 layers:

```sh
cd test/px4_hitl_gz
docker compose build px4-sitl
```

`start-test.sh` builds it too, so a first `PX4_HITL_GZ_TEST_MODE=px4_sitl` run
does it for you and is slow because of it. The build context is `px4-sitl/`
alone; nothing from this repository is copied into it.

The image is built from the **`v1.16.2` tag** of `PX4/PX4-Autopilot`, which
resolves to commit `54f0455ffcd755534539a7cf33a09a20bf71d29d`; the Dockerfile
checks that the tag still resolves there and fails the build otherwise. A tag is
used, never the moving `release/1.16` branch, and PX4 is not forked or patched.
The target is `px4_sitl_default`, the same build PX4's own SITL uses, which
carries the MAVLink simulator link (`px4-rc.mavlinksim`) and no Gazebo: the kit's
demo world is the only Gazebo in the run.

The image keeps only what a run needs - `bin/` (the `px4` binary and its module
symlinks) and `etc/` (`rcS`, the airframes and the generated `px4-alias.sh`) -
plus `version.txt` with the tag, the commit and the exact build commands. Every
run copies that file into its report, so a result can be attributed to a commit.

The first PX4 build takes several minutes and needs GitHub for the clone and the
submodules PX4 fetches during the build. It needs no host toolchain.

## How to run

The starter script starts the chosen service detached and attaches to its
container immediately, so the agent TUI gets a terminal of the right size with
working keyboard and mouse. It stops a previous run of this project first, and
returns the container's exit status.

```sh
cd test/px4_hitl_gz
mkdir -p ~/px4-hitl-gz/reports          # the report directory must exist
./start-test.sh
```

The variables are optional and can be set on the command line:

| Variable | Default | Meaning |
| --- | --- | --- |
| `PX4_HITL_GZ_OUTPUT` | `$HOME/px4-hitl-gz/reports` | host report directory; must already exist |
| `PX4_HITL_GZ_TEST_MODE` | `agent` | `bridge`, `agent`, `px4_sitl` or `hitl` |
| `PX4_HITL_GZ_SERVICE` | `gazebo-headless-no-gpu` | one of the four services below |
| `PX4_HITL_GZ_CONFIG` | the kit's `config/` | config directory to mount; must carry the selected mode's files |
| `PX4_HITL_GZ_DEVICE` | `/dev/ttyACM0` | `hitl` only: the host's serial device |

```sh
PX4_HITL_GZ_OUTPUT=~/runs PX4_HITL_GZ_TEST_MODE=bridge \
  PX4_HITL_GZ_SERVICE=gazebo-headless ./start-test.sh

PX4_HITL_GZ_TEST_MODE=px4_sitl ./start-test.sh   # PX4 SITL + QGC on UDP 14550

PX4_HITL_GZ_OUTPUT=~/runs PX4_HITL_GZ_TEST_MODE=hitl \
  PX4_HITL_GZ_SERVICE=gazebo ./start-test.sh     # real autopilot on /dev/ttyACM0
```

`PX4_HITL_GZ_OUTPUT` is a host directory the run may write into; it has to exist
beforehand. Each run creates `<PX4_HITL_GZ_OUTPUT>/<timestamp>/` and writes
everything there (see [The report](#the-report)). A directory that does not exist
is an error, not something the run creates: the compose mount uses
`create_host_path: false` so a missing directory can never appear owned by root,
and the script refuses it before starting anything. A relative path means the
directory you call the script from, not the kit directory.

`PX4_HITL_GZ_CONFIG` names the directory mounted at `/px4_hitl_gz-config`, for
every mode. Unset, that is the kit's own `config/`; set, it replaces the mount
source, and it must carry the files of whichever mode runs - for `hitl`,
`hub-hitl.json` and `user-plan-hitl.json`. The starter resolves and checks it
before compose starts, because a missing bind source is silently created as an
empty root-owned directory, and the run report's `config/` copy is exactly what
the mount supplied. See [`hitl`](#hitl) for the machine-specific-config recipe.

`PX4_HITL_GZ_DEVICE` names the host's serial device for `hitl` only; it is
mapped at the same path inside the container, so the plan's `device_path` names
it unchanged. It is the one variable with no GPU, display or network meaning:
`hitl` is a mode, not a rendering choice, and it runs on any of the four
services.

`PX4_HITL_GZ_TEST_MODE` chooses **what is observed**. `PX4_HITL_GZ_SERVICE`
chooses **how the simulation is rendered**; the two are orthogonal:

| `PX4_HITL_GZ_SERVICE` | Window | Rendering |
| --- | --- | --- |
| `gazebo` | yes | NVIDIA GPU |
| `gazebo-headless` | no | NVIDIA GPU |
| `gazebo-gui-no-gpu` | yes | software (llvmpipe) |
| `gazebo-headless-no-gpu` | no | software (llvmpipe) |

The script passes the service name to `docker compose up -d <service>` and then
attaches to that service's container. Naming the service enables its profile
implicitly, so no `--profile` flag is ever needed, and it is what keeps the
unprofiled `gazebo` service out of the other modes.
`docker compose --profile headless up` *without* a service name would start
`gazebo` as well - two Gazebos on one world.

### Terminal for the agent TUI

`start-test.sh` exists because of this. `bridge` needs no interaction, but the
`agent` report is a live TUI, so it needs a terminal of the right size whose
input reaches the hub. With Docker Compose v5.8.1, `docker compose up` provides
neither: the container's terminal stays 0x0, so FTXUI falls back to 80x24 and the
right-hand panes are clipped; compose prefixes every line with
`container-name | `, which shifts the frame; and stdin is not forwarded, so the
overview column separators cannot be dragged and keys do not arrive.

The starter does what the working recipe does, in one command:

```sh
docker compose up -d <service>
docker attach "$(docker compose ps -q <service>)"
```

`docker attach` sizes the terminal from yours, forwards window resizes and input,
and streams the frame without a prefix. Attaching immediately also matters for
the mouse: the hub enables mouse reporting once, when it starts, and a later
attach would miss it.

Ctrl-C in the attached terminal ends the run, and the entrypoint still stops
Gazebo and hands the report over; `docker attach` then returns the container's
exit status, so the script returns a mechanical failure directly. Ctrl-P Ctrl-Q
detaches and leaves the run alive; stop it with `docker compose down` from the
same shell. A compose version that sizes and forwards the terminal makes plain
`up` work again; until then the starter is the reliable way to read the TUI.

`PX4_HITL_GZ_TEST_MODE` is validated by the entrypoint before anything is created
or started. `start-test.sh` defaults it to `agent`, but a direct `docker compose`
invocation must set it; unset or unknown, the entrypoint prints the valid values,
starts no Gazebo and exits non-zero:

```text
px4-hitl-gz-entrypoint: PX4_HITL_GZ_TEST_MODE is unset; it must be one of: bridge agent px4_sitl hitl
```

The four modes are described in [The four modes](#the-four-modes).

### GUI

The two GUI services carry the display wiring that the headless ones deliberately
lack: compose has no conditional mounts, and a bind source that does not exist is
silently created as an empty root-owned directory on the host.

```sh
cd test/px4_hitl_gz
PX4_HITL_GZ_SERVICE=gazebo ./start-test.sh             # window, rendered on the GPU
PX4_HITL_GZ_SERVICE=gazebo-gui-no-gpu ./start-test.sh  # window, rendered on the CPU
```

Either needs three things from the host, and all three are environment, not
configuration:

- **`DISPLAY`** - the entrypoint refuses `--gui` without it and says so, instead
  of leaving Qt to abort with a stack trace that names no cause.
- **`XAUTHORITY` must be set** - the path of the session's X cookie. Both
  services mount that file at `/root/.Xauthority`, because the container runs as
  root and that is where Xlib looks. A GDM/Xorg session has something like
  `/run/user/<uid>/gdm/Xauthority`. Confirm both with:
  ```sh
  echo "DISPLAY=$DISPLAY"; echo "XAUTHORITY=$XAUTHORITY"
  ```
- A reachable X server - both services mount `/tmp/.X11-unix`.

If the run still prints

```text
Authorization required, but no authorization protocol specified
qt.qpa.xcb: could not connect to display :1
```

then the mounted cookie is not the one that display accepts: `XAUTHORITY` is
empty, or it points at another session's file. Either point it at the right file

```sh
XAUTHORITY=/path/to/cookie PX4_HITL_GZ_SERVICE=gazebo ./start-test.sh
```

or authorize the container's root user on the display and skip the cookie:

```sh
xhost +SI:localuser:root     # local connections for uid 0 only, once per X session
PX4_HITL_GZ_SERVICE=gazebo ./start-test.sh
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

The GUI adds nothing to the sensor topics - it is the same world, same package,
same mode. On software OpenGL the window costs roughly two to three CPU cores,
and the camera streams at about 5 fps at the world's resolution: enough for
looking around and checking poses, not for judging camera behaviour.

### Entrypoint options

```
px4-hitl-gz-entrypoint [--gui | --headless | --help]
```

- `--headless` (default) - server only, offscreen rendering.
- `--gui` - start the GUI too.
- `--help` - print the usage text.
- `GZ_SIM_EXTRA_ARGS` - extra `gz sim` arguments, word-split on purpose (e.g.
  `GZ_SIM_EXTRA_ARGS="--verbose 4"`), useful to raise Gazebo's verbosity into
  `gazebo.log`.

The world and the resource path are not options: the entrypoint always runs
`/gazebo-resources/worlds/default.sdf` with
`GZ_SIM_RESOURCE_PATH=/gazebo-resources/models`, which is why `docker-compose.yml`
mounts the resource tree at exactly `/gazebo-resources`. The converter's search
path is fixed the same way - `GZ_SIM_SYSTEM_PLUGIN_PATH=$PX4_HITL_GZ_ROOT/gz-plugins`
- so no `GZ_*` variable is set in `docker-compose.yml` and no run can point
Gazebo at another world or another copy of the models. The package's own
`gz-env.sh` is never sourced for the same reason: it would put the package's
`share/gazebo-resources` first and every mode would run a different SDF.

## The four modes

`gz_double_v_bridge` and `mavlink_hub_gz_agent` can fail independently, so the
setup observes them independently; `px4_sitl` observes the same hub with a real
autopilot stack on the far side, which is the one thing FakeAutopilot cannot
stand in for, and `hitl` observes the same hub with the real board, which is the
one thing PX4 SITL cannot stand in for. All four share the same world, the same
service selection and the same report convention.

### `bridge`

Observes **the demo model and its actuator converter**, with no hub involved.

- **Runs:** Gazebo (the entrypoint), then `check-gz-double-v-bridge.sh`. The
  script drives both actuator paths through the model one at a time - the direct
  `Actuators`/`servo_<i>` inputs, then `Double_V` on `command/raw_actuators`
  through the converter - captures the pose before and after each, echoes the
  messages that reached the actuators and the joints, and captures the publish
  rate of the five topics.
- **Ends:** on its own. A bridge run is a fixed sequence of commands and rate
  captures (about half a minute including the settle and the five 5-second
  captures); the container stops when the script exits.
- **Reports:** `summary.txt` with the two motion sections and the rates, the five
  `*.rate` files, the pose pairs and echoes, the topic listings, and the
  `0.1 -> velocity: 100` arithmetic echo that shows the converted path is a
  conversion and not merely a publish. See [The report](#the-report).
- **Exit:** 0 when the evidence was produced; non-zero only for a mechanical
  failure (no world, a missing topic or link, a rejected publish, no converted
  output after the `Double_V` publish, an unwritable report directory).

This is the mode that answers "does the shipped model, and the converter the
package delivers, do what the SDF says": the O-01/O-02 fixture observations of
`artifacts/MHS-22-px4-hitl-gz-test-path.md`, and the converted-path check.

### `agent`

Observes **the packaged hub with a `gz_agent`, with FakeAutopilot as the far
end** of the MAVLink link.

- **Runs:** Gazebo (the entrypoint), then `check-mavlink-hub-gz-agent.sh`, which
  starts FakeAutopilot, one `gz topic -f` logger per observed topic, one bounded
  `gz topic -e -n 1` sample of the hub's actuator output, and then the hub in the
  foreground with `config/hub.json`. FakeAutopilot commands 0.3 on channels 0..7,
  so the four rotors turn and the three gimbal joints travel to the controllers'
  `cmd_max`; the converter is present and consumes the agent's `Double_V`, but it
  is not the subject: observing it here would duplicate `bridge`.
- **Ends:** when the tester stops it with Ctrl-C. There is no fixed duration,
  because the point is to watch the live report for as long as it takes.
- **Reports:** `observations.txt` (the template the tester fills in),
  `FakeAutopilot.log`, one `gz-topic-<name>.log` per topic, and
  `raw-actuators-sample.txt` with the commanded 0.3 on channels 0..7 and 0 on
  8..15.
- **Exit:** 0 for a run that produced its evidence, including one ended by
  Ctrl-C; non-zero only for a mechanical failure (no report directory, no package
  or hub launcher, no FakeAutopilot, a topic that never appears, a bad argument).
  Ctrl-C typed into the attached terminal is handled by the agent script, so the
  container exits 0 after the report is written. A signal delivered to the
  entrypoint itself (`docker kill -s INT`, `docker stop`) exits the *container*
  with 130/143 after the same teardown: that is the stop, not a verdict.

Start order is Gazebo (entrypoint) then FakeAutopilot then the hub. The first
seconds are a **recorded transient**: a connected UDP socket can see
`ECONNREFUSED` from the peer's absence until both ends are bound, so either
side's counter may read 0 before the loop settles. That is not a fault.

### `px4_sitl`

Observes **the packaged hub with a `gz_agent`, with PX4 SITL as the far end** of
the MAVLink link, and QGroundControl on PX4's own telemetry link. It is `agent`
with the test double replaced by a real autopilot stack: the same world, the same
package, the same report directory, the same topic loggers and the same report
template, extended with the PX4 facts.

- **Runs:** Gazebo (the entrypoint), then `check-px4-sitl.sh`. That script owns
  the link: it starts `socat` on TCP 4560 with a PTY at `/tmp/px4sim`, publishes
  the run's report directory in the shared volume, and waits for the `px4-sitl`
  container. PX4 dials 4560 as the TCP client - `px4-rc.mavlinksim` makes PX4
  dial out, so the kit is the server - and the hub opens the PTY with its serial
  endpoint. Only once the connection exists does the check start the hub with
  `config/hub-px4-sitl.json`, the loggers and the actuator sample. Start order is
  socat then PX4 then hub.
- **Ends:** when the tester stops it with Ctrl-C. The check then tells the
  `px4-sitl` container the run ended, that container stops PX4, and the check
  removes the PTY and closes the socket; `start-test.sh` removes the containers.
- **Reports:** `observations.txt` (the `agent` template plus the PX4 and link
  facts), `socat.log`, `px4-link.txt`, one `gz-topic-<name>.log` per topic, and
  `raw-actuators-sample.txt`; the `px4-sitl` container adds `px4-version.txt`,
  `px4-console.log`, `px4-params.txt` (a full parameter dump) and `px4-exit.txt`
  to the same directory. See [The report](#the-report).
- **Exit:** 0 for a run that produced its evidence, including one ended by
  Ctrl-C; non-zero only for a mechanical failure (no report directory, no
  package, no socat, a world topic or the PX4 link that never appeared, a bad
  argument).

**QGroundControl.** QGC is an instrument here, not a subject: it connects to PX4,
shows attitude and heading, and asks it to arm; the hub never sees that link.
PX4 SITL's GCS instance sends to `127.0.0.1:14550`, so the `px4-sitl` container
runs with host networking and QGC on the host reaches PX4 on its usual UDP port:

```text
1. start the run:            PX4_HITL_GZ_TEST_MODE=px4_sitl ./start-test.sh
2. wait for PX4 to boot:     the TUI's rx_mav starts advancing for
                             HIL_ACTUATOR_CONTROLS, and QGC shows the vehicle
3. QGC:                      application default ("UDP 14550") auto-connect,
                             or add udp://127.0.0.1:14550
4. try to arm it from QGC    (see "Known failure" below: the request is currently
                             rejected, and the rejected request is itself recorded)
5. watch attitude/heading    against the Gazebo view, then Ctrl-C the run
```

The hub's HITL link in this mode is the PTY, never 14550. The kit carries no QGC
binary and no path to one.

**Known failure: PX4 does not reach a healthy estimate, so it does not arm
(measured 2026-12-25).** The loop closes - PX4 decodes the hub's
`HIL_SENSOR`/`HIL_GPS` and the hub receives its `HIL_ACTUATOR_CONTROLS`, at the
rates in the TUI report - but the estimator never becomes healthy:

```text
INFO  [commander] Ready for takeoff!
INFO  [commander] Armed by external command
INFO  [commander] Disarmed by auto preflight disarming
WARN  [health_and_arming_checks] Preflight Fail: High Accelerometer Bias
WARN  [health_and_arming_checks] Preflight Fail: vertical velocity unstable
INFO  [lockstep_scheduler] setting initial absolute time to 9568000 us
```

The cause is in the data the package's `gz_agent` sends, not in the link. The
converter builds a zeroed `HIL_SENSOR` and fills `time_usec` only when that send
period carried a new IMU sample; when a period carries a fresh barometer or
magnetometer sample but no fresh IMU sample, the message goes out with
`time_usec = 0`. That happens about 0.3 times a second at this plan's 250 Hz.
PX4's `simulator_mavlink` treats `hil_sensor.id == 0` as the primary IMU and sets
its simulation clock from that field, and the agent never sets `id`, so every
message is id 0: each zero-time message sets PX4's clock to 0 and the next one
sets it back, and the EKF cannot converge across those jumps. An arm that gets
through anyway is undone by the preflight auto-disarm, and the four motors stay
at 0, so the model never lifts.

It is a real finding, not a kit fault: fixing it means the agent always sending a
valid `time_usec` (cache the last IMU stamp), which is a change in
`mavlink_hub_gz_agent` and outside this setup. The kit's job here is to make it
visible and attributable. Two counters in the run's console log measure it:
`grep -c "setting initial absolute time" px4-console.log` counts clock resets
after boot, and `grep -c "timestamp error"` counts the samples that fell out of
order. Setting the plan's `send_freq` to `50` makes both ten times rarer
(measured 0.03/s against 0.3/s) and one arm did succeed under it, but the vehicle
was still auto-disarmed on the same health failures and never left the ground -
the rate is a diagnostic knob for isolating the defect, not a workaround, so the
committed plan keeps the `agent` mode's 250 Hz.

**PX4 is not patched or forked.** It runs `px4_sitl_default` from the `v1.16.2`
tag on the four-rotor airframe `10015`, whose file name says "gazebo-classic" for
history only: it is the airframe the MAVLink simulator path was written for, and
`px4-rc.simulator` reaches `px4-rc.mavlinksim` because neither `PX4_SIMULATOR=gz`
nor `SIM_GZ_EN` is set. PX4 starts no Gazebo; the kit's demo world is the only
one in the run. The airframe matches the demo model's four rotors, which is what
this rung needs: exact channel-to-rotor mapping is a later rung, and PX4 tuning
and flight quality are not this setup's subject.

**The PTY is allowed to have artefacts.** A serial-over-TCP bridge can drop or
split messages; when it does, `socat.log`, `px4-link.txt` and the console log are
where that shows, and it is recorded rather than treated as a hub verdict. The
first seconds are a transient on both sides: PX4's boot, the estimator's
alignment and the hub's plugin load. They are observed, not judged.

### `hitl`

Observes **the packaged hub with a `gz_agent` and a heartbeat agent, with the real
autopilot as the far end** of the MAVLink link. It is `px4_sitl` with the
simulated autopilot replaced by the board the tester plugged in: the same world,
the same package, the same report directory, the same topic loggers and the same
report template, extended with the device and link facts. It is the setup side of
the L2 real-Pixhawk rung in `artifacts/MHS-22-px4-hitl-gz-test-path.md`; judging
that run is not this mode's job.

- **Runs:** Gazebo (the entrypoint), then `check-hitl.sh`. The check reads the
  device and baud rate from the plan (`config/user-plan-hitl.json`), refuses a
  missing or unopenable node, writes `observations.txt` and `device-link.txt`,
  starts one `gz topic -f` logger per observed topic, one bounded
  `gz topic -e -n 1` sample of the hub's actuator output, and then the hub in the
  foreground with `config/hub-hitl.json`. The serial endpoint opens the USB
  device; the plan's `heartbeat_generator` sends a 1 Hz HEARTBEAT with MAVLink
  SYS_ID 203 on the same endpoint, so the autopilot recognises the hub as a
  MAVLink device before it is asked to trust the HIL streams; the `gz_agent`
  publishes `HIL_SENSOR`/`HIL_GPS` and converts the autopilot's
  `HIL_ACTUATOR_CONTROLS` into `Double_V`.
- **Ends:** when the tester stops it with Ctrl-C. The check forwards the signal to
  the hub, stops its loggers, and `start-test.sh` removes the container.
- **Reports:** `observations.txt` (the hub template plus the device and link
  facts), `device-link.txt`, one `gz-topic-<name>.log` per topic, and
  `raw-actuators-sample.txt`. See [The report](#the-report).
- **Exit:** the check exits 0 for a run that produced its evidence, including one
  ended by Ctrl-C, and non-zero only for a mechanical failure (no report
  directory, no package, no config or plan, no serial device, a bad argument). A
  signal delivered to the container itself (`docker stop`, `docker kill -s INT`)
  ends it with 130/143 after the same teardown: that is the stop, not a verdict.
  An autopilot that does not stream actuator controls, does not arm, or is not
  the expected board is an observation to transcribe, not a failure of this run.

**The device.** The host's USB serial device is the one thing the image cannot
supply, so `start-test.sh` adds `docker-compose.hitl.yml` with `-f` for this mode
only; a static device on the shared service anchor would make `bridge`, `agent`
and `px4_sitl` fail on a machine with no autopilot plugged in. The mapping is one
node, with no `/dev` mount and no privileged container:

```yaml
services:
  gazebo-headless-no-gpu:
    devices:
      - "/dev/ttyACM0:/dev/ttyACM0"
```

`PX4_HITL_GZ_DEVICE` selects the host device, and the node keeps the same path
inside the container, so the plan's `device_path` names it unchanged. The default
is `/dev/ttyACM0`; `config/user-plan-hitl.json` starts there with `baud_rate`
`921600`. **Both are starting values, expected to be refined during review**: USB
CDC ACM ignores the baud rate over the wire (PX4 treats `/dev/ttyACM*` as a fast
link), while a real UART would need it to match the board. The container runs as
root, so the host's `dialout` group does not have to exist inside it and a
root-owned node is still openable; nothing broader than the one node is granted.

**Plugged in before the run; no hotplug.** Docker does not create a missing node,
the starter names it before compose starts, and the check refuses a missing or
unopenable device. A device that appears late or disappears mid-run is recorded,
not waited for or recovered. A different device needs both halves changed: set
`PX4_HITL_GZ_DEVICE` for the mapping and point the plan's `device_path` at the
same path, which means a copy of `config/` selected with `PX4_HITL_GZ_CONFIG`
(see below) rather than an edit to the kit.

**The autopilot must be built and configured for HITL.** This is the board side,
the one prerequisite the kit cannot check for you, and the first thing to look at
when `rx_mav` and `tx_gz` stay at 0 while the Gazebo side looks healthy:

- **`SYS_HITL` = 1 ("HITL Enabled").** With that parameter off, PX4 does not run
  its HITL path: it ignores the hub's `HIL_SENSOR`/`HIL_GPS` and never streams
  `HIL_ACTUATOR_CONTROLS`, whatever the firmware contains. Set it from the
  tester's parameter editor (QGroundControl's parameter page) before the run.
- **A firmware that builds the `pwm_out_sim` module
  (`CONFIG_MODULES_SIMULATION_PWM_OUT_SIM=y`).** Stock PX4 `v1.16.2` does not
  build it for the FMU-v6X: `boards/px4/fmu-v6x/default.px4board` has
  `CONFIG_DRIVERS_PWM_OUT=y` but no `pwm_out_sim`, and the module's Kconfig
  defaults to `n`. Without the module there is no actuator output to send, so
  the loop cannot close. A working board was built from a `hitl.px4board` placed
  beside `default.px4board` in `boards/px4/fmu-v6x/` - a copy of it with that one
  line added - and, with `SYS_HITL` set to 1, the demo closed the loop and flew.

Both are board and firmware facts, not kit settings: the kit records them (the
report's `rx_mav`/`tx_gz` and `device-link.txt`) and changes neither.

**The config directory.** `PX4_HITL_GZ_CONFIG` selects the directory mounted at
`/px4_hitl_gz-config`. The kit's own `config/` is used when it is unset; set, the
named directory must supply the selected mode's files - for `hitl`,
`hub-hitl.json` and `user-plan-hitl.json`, and the hub config must name its plan
inside the mount (`/px4_hitl_gz-config/user-plan-hitl.json`). The run report's
`config/` copy is exactly the directory that was used, so a machine-specific
config (another device, another airframe) runs without editing the kit:

```sh
cp -r test/px4_hitl_gz/config ~/my-px4-hitl-gz-config
$EDITOR ~/my-px4-hitl-gz-config/user-plan-hitl.json    # device_path, airframe
PX4_HITL_GZ_TEST_MODE=hitl PX4_HITL_GZ_CONFIG=~/my-px4-hitl-gz-config \
  ./start-test.sh
```

**What the plan adds and leaves out.** Three things are recorded here rather
than left implicit:

- **A `heartbeat_generator` at 1 Hz with MAVLink SYS_ID 203.** PX4 may ignore
  `HIL_SENSOR`/`HIL_GPS`, or never produce `HIL_ACTUATOR_CONTROLS`, until it has
  seen a HEARTBEAT on the link, so the hub identifies itself as a MAVLink
  device. The SYS_ID is 203 - distinct from the autopilot's usual 1 and the
  generator's own default 255 - so a SYS_ID seen on the wire is unambiguous.
- **`gz_magnetometer_unit: gauss`.** Carried over from the `px4_sitl` plan, which
  needs it because the demo world publishes the field in gauss and PX4 reads it
  that way; the same PX4 reads the same world with a real board, so the same unit
  is assumed here. It is unverified on hardware and recorded as such.
- **The board's HITL configuration is outside this setup.** Firmware, `SYS_HITL`,
  the `HIL_ACT_FUNC*` mapping and the MAVLink instance/baud setup belong to the
  board (see "The autopilot must be built and configured for HITL" above), not to
  the kit. This mode records what the link does with them; it does not change
  them. An autopilot that is not in HITL mode simply never streams
  `HIL_ACTUATOR_CONTROLS`, and the report's `rx_mav` stays at zero.

**Stop procedure.** Ctrl-C in the attached terminal ends the run; the starter
stops the container and leaves the report. For a detached run, stop it with the
same variables and the same compose files the run used:

```sh
PX4_HITL_GZ_OUTPUT=~/runs PX4_HITL_GZ_TEST_MODE=hitl \
  docker compose -f docker-compose.yml -f docker-compose.hitl.yml \
  --profile '*' down
```

**What it does not judge.** The run may show an open loop, an autopilot that does
not arm, rates that collapse or a device that is not the intended one. Those are
transcribed into `observations.txt` and, if they matter beyond the run, recorded
in the task or this README - not investigated here. Closing the loop, tuning the
autopilot, QGroundControl automation and flight quality are not this setup's
subject, and `device-link.txt` exists so a mechanical failure can be told apart
from the drone's behaviour. QGroundControl is not part of this mode: it would
need the board's own telemetry link, which the hub does not own here.

**Measured on this machine.** A first mechanical run (2026-12-28) with a board
without the HITL prerequisites on `/dev/ttyACM0` produced
`0|250/250/251/250/250|246/246|0`: the five Gazebo sensors and the hub's
`HIL_SENSOR`/`HIL_GPS` were healthy, but no `HIL_ACTUATOR_CONTROLS` arrived, so
nothing was published to Gazebo. That run also predated the plan's heartbeat
agent. With a board built with `pwm_out_sim` and `SYS_HITL` set to 1, and with
the heartbeat agent in the plan, the same kit run (2026-12-29) read
`20|250/250/251/250/250|246/246|…`: `tx_gz` 20 Hz means the agent received
`HIL_ACTUATOR_CONTROLS` and published `Double_V`, so the loop was closed. The
overview's report column clips the last group once the rates lengthen the string
(`tx_gz` is the actuator-controls evidence), and the sampled `Double_V` values
are zero because the vehicle was disarmed. In both runs the device opened,
`observations.txt` and `device-link.txt` were written before the hub started,
the report's `config/` copy was byte-identical to the directory used (the kit's,
and a private copy via `PX4_HITL_GZ_CONFIG`), and `Ctrl-C` stopped the run. Both
are recorded as observations, not verdicts on the drone.

### Reading the TUI report

The hub has no headless mode, so its report is **live-only**: it is not captured
to a file, and the tester transcribes what it shows into `observations.txt`. The
report line is four groups:

```text
tx_gz|rx_gz|tx_mav|rx_mav   e.g.  ~50|250/250/250/250/250|250/250|~50
```

- `tx_gz` - the actuator commands (`Double_V`) published to Gazebo, Hz. This is
  the `gz_agent`'s output, which the converter consumes.
- `rx_gz` - Gazebo sensor messages received, Hz, in the order
  **imu / baro / mag / pose / navsat**.
- `tx_mav` - `HIL_SENSOR` and `HIL_GPS` messages sent to the autopilot, Hz, in
  that order.
- `rx_mav` - `HIL_ACTUATOR_CONTROLS` messages received from the autopilot, Hz.

Each is an integer rate over a five-event window, refreshed every second. With the
demo world's five topics at 250 Hz and `send_freq` 250, a healthy run looks like
`~50|250/250/250/250/250|250/250|~50`. FakeAutopilot's log carries the far-end
view, one line per second:

```text
rx HIL_SENSOR ~250.0 Hz  rx HIL_GPS ~250.0 Hz  tx HIL_ACTUATOR_CONTROLS ~50.0 Hz
```

In `px4_sitl` the far-end view is PX4's console (`px4-console.log`) and the same
reference line applies to the hub's report, with `rx_mav` at PX4's
`HIL_ACTUATOR_CONTROLS` rate (about the sensor rate, since the simulator link
sends one per actuator update) rather than FakeAutopilot's fixed 50 Hz. In `hitl`
there is no far-end log the kit may read - the autopilot is on the board - so the
reference line is the same and only the report and `device-link.txt` are
recorded; `rx_mav` follows the board's own settings, and 0 is a valid reading
when the board is not in HITL mode.

These are **reference values for the tester, not gates**. The ±20% figure in
`artifacts/MHS-22-px4-hitl-gz-test-path.md` is that document's reference
tolerance; this setup asserts nothing.

## The report

Every run writes one directory, `<PX4_HITL_GZ_OUTPUT>/<UTC timestamp>/`, and
writes nothing anywhere else: not into the repository, and not into the package.
All four modes write the same first four entries plus their own evidence:

| File | Mode | Content |
| --- | --- | --- |
| `config/` | all | a copy of the mounted config directory (app configs and user plans) the run used |
| `gazebo.log` | all | Gazebo's stdout and stderr, so it never writes into the hub's terminal |
| `gazebo-version.txt` | all | `gz sim --versions`, the resolved version for the run record |
| `topics-available.txt` | all | what the topic wait saw (`gz topic -l`) |
| `summary.txt` | bridge | what the check printed, in the same words |
| `imu.rate`, `air_pressure.rate`, `magnetometer.rate`, `navsat.rate`, `pose.rate` | bridge | the `gz topic -f` output of each topic |
| `pose-before-direct.txt`, `pose-after-direct.txt` | bridge | one `/world/default/pose/info` sample each, around the direct commands |
| `pose-before-converted.txt`, `pose-after-converted.txt` | bridge | the same pair around the `Double_V` command |
| `motor-speed-echo-direct.txt`, `motor-speed-echo-converted.txt` | bridge | the `Actuators` message the direct command and the converter produced |
| `servo_{0,1,2}-echo-converted.txt` | bridge | the `Double` each joint received through `pos_cmd_map` |
| `motor-speed-info.txt`, `raw-actuators-info.txt` | bridge | `gz topic -i` for the motor topic and the converter's input |
| `topics.txt` | bridge | the expected topics, their expected rate and whether they are captured |
| `observations.txt` | agent, px4_sitl, hitl | the template the tester fills in from the TUI; `px4_sitl` adds the PX4 and link facts, `hitl` the device and link facts |
| `FakeAutopilot.log` | agent | FakeAutopilot's stdout and stderr, one rate line per second |
| `gz-topic-imu.log`, `gz-topic-air_pressure.log`, `gz-topic-magnetometer.log`, `gz-topic-navsat.log`, `gz-topic-pose.log`, `gz-topic-raw_actuators.log` | agent, px4_sitl, hitl | one line-buffered `gz topic -f` stream per topic |
| `raw-actuators-sample.txt` | agent, px4_sitl, hitl | one `gz topic -e -n 1` sample of the agent's actuator output |
| `device-link.txt` | hitl | the plan's `device_path` and `baud_rate`, the device node's type/owner/mode, and the serial nodes the container can see |
| `socat.log` | px4_sitl | the listener's own log: the accepted connection and the PTY it created |
| `px4-link.txt` | px4_sitl | the socat command, the PTY symlink and slave, and the established socket |
| `px4-version.txt` | px4_sitl | PX4's tag and resolved commit, the build commands, the airframe and the exact run command |
| `px4-console.log` | px4_sitl | PX4's stdout and stderr: boot, simulator link, parameters, shutdown |
| `px4-params.txt` | px4_sitl | a full parameter dump, taken once after boot |
| `px4-exit.txt` | px4_sitl | how PX4 ended and with what status, so an early stop is attributable |

The report directory is the **only writable mount**, and the container runs as
root. The entrypoint therefore hands the run directory to the owner of the
mounted directory when it exits, so the files normally belong to you. When that
cannot work (a `chown` the filesystem refuses, or a run that did not exit
cleanly), the files stay owned by root - the entrypoint warns when it knows, and
`sudo chown -R "$(id -u):$(id -g)" <run directory>` fixes it afterwards.

**The variables are interpolated for every compose command.** `:?` in the report
mount means compose refuses to do anything in a shell without
`PX4_HITL_GZ_OUTPUT`, including `docker compose down` and
`docker compose config`. `start-test.sh` exports the three variables compose
interpolates (`PX4_HITL_GZ_OUTPUT`, `PX4_HITL_GZ_TEST_MODE`,
`PX4_HITL_GZ_CONFIG`) for its own compose calls; a manual `docker compose`
command (inspection, `exec`, `down`) still needs the same values in that shell,
and for `hitl` it also needs both compose files (`-f docker-compose.yml -f
docker-compose.hitl.yml`), or compose treats the run as a different project.

## Reading a bridge run

- **The rates.** The four sensors are 250 Hz each, from the models'
  `update_rate`. `gz topic -f` prints the inter-message **period** in seconds,
  not a rate: 0.004 s is 250 Hz. The check reports the median of the per-window
  averages after dropping the first window, because a fresh subscriber's first
  interval is measured from subscription time and always reads fast. The pose
  topic has no `update_rate` and is recorded, never compared.
- **The motion, per path.** Each path has its own before/after pair and its own
  section. The rotors turn (the ccw/cw pair turns the other way) and the three
  gimbal links travel on both paths; `base_link` keeps its altitude, because 100
  spins the rotors without lifting the model. Same links, same direction - that
  is what shows the converted path reaches the same actuators.
- **The arithmetic.** `0.1` on the four motor channels must read as four
  `velocity: 100` (the SDF's scale 1000), and `servo_0/1/2` must read `0.4` from
  the auxiliary channels 4/5/6 (the SDF's `pos_cmd_map`), which is what proves
  the joints are taken from the aux outputs and not from the motor channels. The
  joint controllers clamp both paths to `cmd_max` 0.3, so the same clamped travel
  appears on both.
- **A converter that is not there.** A package whose `gz-plugins/` lacks the
  converter still runs the world: Gazebo logs a failed plugin load, the direct
  path still moves the model, and the check exits non-zero at the converted path,
  naming the missing `Actuators` on `command/motor_speed`. That is the
  fail-loudly case for a bundle that ships no usable converter.

## Development

The image is the default because a clone-and-test setup must not ask a newcomer to
build a package first. For iterating on a component, that package build does not
have to happen inside the image: point `PX4_HITL_GZ_PACKAGE` at an already-built
runtime package and run the *same* starter.

```sh
export PX4_HITL_GZ_PACKAGE=/path/to/install/package/px4_hitl_gz
PX4_HITL_GZ_OUTPUT=~/px4-hitl-gz/reports ./start-test.sh
```

The starter's defaults are `agent` and `gazebo-headless-no-gpu`; set
`PX4_HITL_GZ_TEST_MODE` or `PX4_HITL_GZ_SERVICE` to use another mode or another
rendering. The package override itself is unchanged.

The mount target is fixed at `/px4_hitl_gz-override`, not over `/px4_hitl_gz`,
for two reasons: compose cannot choose a mount target from a variable
(`${VAR:-word}` expands to the variable's value when set, not to `word`), and
leaving the baked package visible beside the override lets one run compare the
two. The entrypoint logs which root it runs and selects it from whether
`PX4_HITL_GZ_PACKAGE` is set:

```text
px4-hitl-gz-entrypoint: mode agent, runtime package root /px4_hitl_gz-override
```

Unset, the same log says `/px4_hitl_gz`, and the only thing at the override path
is `override-placeholder/`: a tracked directory holding one README, mounted
read-only so that compose has a source when the variable is unset - compose has
no conditional mounts. Nothing reads that placeholder; `docker inspect` on a
normal run shows it and its README explains itself.

A developer's package has to be complete: the hub launcher, `lib/`, `plugins/`
and `gz-plugins/`. FakeAutopilot links the package's libraries and has no
RUNPATH, so it loads them from `$PX4_HITL_GZ_ROOT/lib` - an override package
must carry a compatible `lib/`.

**Which mode observes which component:**

| Change | Mode | Rebuild needed |
| --- | --- | --- |
| `gz_double_v_bridge` | `bridge` | the package (override), not the image |
| `mavlink_hub` or `mavlink_hub_gz_agent` | `agent`, `px4_sitl`, `hitl` | the package (override), not the image |
| the model, the world, a script, the config | `bridge` and/or `agent` and/or `px4_sitl` and/or `hitl` | none |
| FakeAutopilot | `agent` | the image (its binary is baked) |
| PX4 itself, `px4-sitl/entrypoint.sh`, `px4-sitl/startup.sh` | `px4_sitl` | only the px4-sitl image, and only for PX4 itself |

`px4_sitl` and `hitl` run the same package as `agent`, so a package change is
observed by all three; the difference is only what is on the far side of the
MAVLink link.

**Building the package against a local dependency.** The superbuild clones its
dependencies, so a local checkout is not used by default. To try one, temporarily
point that dependency's `GIT_REPOSITORY` in `bundles/px4_hitl_gz.cmake` at the
local clone and commit the work first: `ExternalProject` clones the repository, so
uncommitted changes in it are invisible. Then build the package and run the kit
with `PX4_HITL_GZ_PACKAGE` set to it - the same starter, no second script. A
proper source-override flag in `add_mhp_dependency` would remove the temporary
edit, but that is a build/CI concern with its own consumers, not part of this
setup.

**The config lives outside the package.** The config directory is mounted at
`/px4_hitl_gz-config`, and the hub is launched as
`$PX4_HITL_GZ_ROOT/mavlink_hub --config /px4_hitl_gz-config/hub.json` (or
`hub-px4-sitl.json`, or `hub-hitl.json`) through the package launcher, never as
`bin/mavlink_hub`. The launcher `cd`s to the package root, so the config's
`plugins/...` paths resolve inside the package and its `path_to_startup_user_plan`
is absolute to the mount - a relative plan path would resolve inside the package
and never find the mount. That is the one deliberate difference from the
package's rendered `config/udp.json`, and the reason the config is not mounted
over the package's own `config/` or `user-plan/`. The `px4_sitl` plan is the
package's `serial` plan with one difference - its `device_path` is the kit's
`/tmp/px4sim` instead of a `/dev/ttyUSB*` - and it keeps the heartbeat agent,
which the `agent` plan drops because FakeAutopilot ignores HEARTBEAT. The `hitl`
plan is the same serial shape on the real device, with the heartbeat agent at
SYS_ID 203, with baud `921600` and with the magnetometer unit carried over from
`px4_sitl`; [`hitl`](#hitl) records what it adds and leaves out. All plans load
the same `gz_agent` with the same vehicle, world and send rate, so what a run
observes does not change with the far end.

## What a run publishes

With `world_name=default` and `vehicle_name=x500_gimbal` - the names the shipped
plans use and `mavlink_hub_gz_agent` derives its topics from - a running world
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
same rate as the sensors.

The model is commanded on:

| Topic | Type | Consumer |
| --- | --- | --- |
| `/x500_gimbal/command/raw_actuators` | `gz.msgs.Double_V`, one value per actuator output (motors 0..3, gimbal aux 4..6) | `gz_double_v_bridge`, which converts it into the two rows below (and, in `agent`, the hub's `gz_agent` writes it) |
| `/x500_gimbal/command/motor_speed` | `gz.msgs.Actuators`, four velocities | the four stock `MulticopterMotorModel` rotors |
| `/model/x500_gimbal/servo_0` | `gz.msgs.Double` | roll joint (`cgo3_horizontal_arm_joint`) |
| `/model/x500_gimbal/servo_1` | `gz.msgs.Double` | pitch joint (`cgo3_camera_joint`) |
| `/model/x500_gimbal/servo_2` | `gz.msgs.Double` | yaw joint (`cgo3_vertical_arm_joint`) |

There are two ways in, and they are not independent: `command/raw_actuators` is
the `gz_agent`'s output and the converter's input, while `command/motor_speed` is
both the converter's output and the rotors' input. `bridge` drives one path at a
time; `agent`, `px4_sitl` and `hitl` only read them.

## What the model should show

An x500 airframe - one body, four arms with `5010` motor bases, propellers
`1345`, and the HFD/CF body material - resting on the ground plane with the
three-axis gimbal under it: the mount, vertical arm, horizontal arm and the camera
body, hanging from `base_link` through `GimbalAttachJoint`. The pose publisher is
attached at the model level, so `/model/x500_gimbal/pose` carries the model's own
pose, not the links'.

The gimbal camera is present but does not render automatically: it is out of the
HITL path and a 1280x720 stream at 30 Hz is wasted load in a headless run. Its
`camera_info`/`image` topics exist (the `Sensors` system advertises them), but it
only produces images if something subscribes and requests them.

In the GUI the model is at the world origin, upright, sitting on the ground with
no motors turning; in the `agent` mode FakeAutopilot's 0.3 on channels 0..7 turns
the four rotors and drives the three gimbal joints to their `cmd_max` angle, and
the model is not expected to lift. In `px4_sitl` PX4 owns the actuators and its
mixer feeds the same converted path, but measured it never gets that far: it
sends zeros while disarmed and does not stay armed, so the rotors stay still
(see "Known failure" under [`px4_sitl`](#px4_sitl)). In `hitl` the board owns the
actuators, and what the model does follows the board's HITL configuration and the
tester's input - the kit neither arms it nor judges it. The gimbal is not part of
PX4's airframe here, so it stays at rest unless the airframe's aux outputs
command it.

## Rendering

"Headless" means no window, not no rendering: `gz sim -s --headless-rendering`
still creates an offscreen context, because the gimbal camera is a sensor like
any other. The four HIL sensors (IMU, air pressure, magnetometer, NavSat) do not
render at all, so the two no-gpu services run the whole demo on llvmpipe.
`gazebo` and `gazebo-headless` ask for the host's NVIDIA GPU instead.

The GPU services are **NVIDIA-only by construction**, not merely tested on NVIDIA:
`gpus: all` becomes an NVIDIA device request, `NVIDIA_DRIVER_CAPABILITIES`
selects which driver libraries are mounted, and the two vendor variables name
NVIDIA's EGL and GLX implementations by file. On an AMD or Intel machine the GPU
services fail rather than fall back, and the supported answer is the matching
no-gpu service, which needs no GPU at all. Making them vendor-neutral would mean a
second set of services (Mesa's `dri` drivers plus `/dev/dri`), which this setup
deliberately does not carry.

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

- `gpus: all` - the Compose form of `docker run --gpus all`. It needs the
  [NVIDIA Container Toolkit](https://docs.nvidia.com/datacenter/cloud-native/container-toolkit/latest/install-guide.html)
  on the host and nothing in `/etc/docker/daemon.json`. (`runtime: nvidia` would
  be the literal `--runtime=nvidia` equivalent, but it also requires the runtime
  to be registered in the daemon, which needs a Docker restart.)
- `NVIDIA_DRIVER_CAPABILITIES: all` - the default is `compute,utility`, which
  carries no GL/EGL libraries; `all` adds `graphics`, which ogre2 needs.
- `__EGL_VENDOR_LIBRARY_FILENAMES` - the fix for
  `libEGL warning: egl: failed to create dri2 screen`, and it is what the
  **offscreen** path uses. Both Mesa (`50_mesa.json`) and the NVIDIA driver
  (`10_nvidia.json`) register a GLVND EGL vendor, and GLVND picks Mesa's, which
  tries to open a DRI2/DRM screen and fails in a container. Naming only the
  NVIDIA file makes the EGL context the GPU one.
- `__GLX_VENDOR_LIBRARY_NAME` + `__NV_PRIME_RENDER_OFFLOAD` - GLX is the other
  half, and it is what Qt and the GUI's render engine use for a window. Without
  them the window is drawn by Mesa on the integrated GPU even though the NVIDIA
  GPU is present; on a PRIME/Optimus host the vendor name alone fails to create
  the context. Inert in `gazebo-headless`, where no GLX is opened.
- `LIBGL_ALWAYS_SOFTWARE: "0"` - the image sets it to `1`, so `"0"` is what
  stops llvmpipe from being forced in the GPU services.

The `dri2` warning appears on the host too whenever Mesa is the EGL vendor; it is
not specific to the container and not a fault of the world.

To check what a run actually got, look at which library the Gazebo process
mapped - that is the ground truth, not the absence of warnings. While an `agent`
run is up (it stays up until Ctrl-C, so there is time to look), run in a second
shell:

```sh
# in a second shell: export the two variables the run was started with
export PX4_HITL_GZ_OUTPUT=~/px4-hitl-gz/reports
export PX4_HITL_GZ_TEST_MODE=agent
docker compose exec gazebo-headless sh -c \
  'for p in $(pgrep -f "gz sim"); do grep -oE "lib(EGL|GLX)_(nvidia|mesa)[^ ]*" /proc/$p/maps; done | sort -u'
```

`libEGL_nvidia.so.*` / `libGLX_nvidia.so.*` alone means hardware; a `_mesa` line
means it fell back to software. `nvidia-smi pmon -c 1` on the host is the
independent check: it lists the Gazebo process (as `G`, graphics) only when a GPU
context exists. The camera can be checked from inside as well, again while a run
is up:

```sh
docker compose exec gazebo-headless gz topic -e -n 3 \
  -t /world/default/model/x500_gimbal/link/camera_link/sensor/camera/image
```

Nothing has to be edited to run without a GPU or without the toolkit: that is
what `gazebo-gui-no-gpu` and `gazebo-headless-no-gpu` are for. Everything except
the camera's frame rate is unchanged.

## Cautions

- **The image is not standalone.** The entrypoint and the four check scripts
  are mounted at run time, not copied into the image, so editing them needs no
  rebuild. A hand-run `docker run` has to mount them too (at
  `/usr/local/bin/px4-hitl-gz-entrypoint`, `/usr/local/bin/px4-hitl-gz-check-gz-double-v-bridge`,
  `/usr/local/bin/px4-hitl-gz-check-mavlink-hub-gz-agent`,
  `/usr/local/bin/px4-hitl-gz-check-px4-sitl` and
  `/usr/local/bin/px4-hitl-gz-check-hitl`), plus the resource
  tree at `/gazebo-resources`, the config at `/px4_hitl_gz-config` and a writable
  directory at `/px4_hitl_gz-report`; the entrypoint sets
  `GZ_SIM_RESOURCE_PATH` to the resource mount's `models/` directory itself,
  because Gazebo resolves `model://<name>` against the listed directory, and
  `GZ_SIM_SYSTEM_PLUGIN_PATH` to the package root's `gz-plugins/`. Compose is the
  supported way to run it. The `px4_sitl` mode's two containers are coupled by a
  named volume (`px4-sitl-shared`) and one published loopback port (`4560`), so a
  hand-run needs both sides of that too. The `hitl` mode needs the one device
  mapping from `docker-compose.hitl.yml`, and a hand-run has to pass it too.
- **`hitl` is the only mode that needs compose files the starter chooses.** The
  USB device lives in `docker-compose.hitl.yml`, which `start-test.sh` adds with
  `-f` for that mode only. A manual `docker compose up` for a `hitl` run must name
  both files (`-f docker-compose.yml -f docker-compose.hitl.yml`), or the
  container is created with no device and the check fails before the hub starts;
  `ps`, `exec` and `down` should carry the same pair so they describe the same run
  as the starter.
- **The `hitl` device is not hotplug.** Docker does not create a missing node and
  the setup does not discover one that appears later. Plug the autopilot in
  before the run, and stop the run before unplugging it; a device that
  disappears mid-run is recorded in `device-link.txt`, not recovered. A host
  udev rule that renames the node needs `PX4_HITL_GZ_DEVICE`, and a plan that
  names a different in-container path needs both a private config directory and a
  matching device mapping.
- **`px4_sitl` owns ports on the host.** Its PX4 container runs with host
  networking, which is what makes QGC's `127.0.0.1:14550` link work. PX4's own
  MAVLink instances therefore listen on the host (18570 for GCS, 14580 for the
  offboard API, 14280 and 13030 for the payload and gimbal links), and the Gazebo
  service publishes `127.0.0.1:4560` for PX4 to dial. Two `px4_sitl` runs at once
  would collide on those ports; stop a run before starting the next. Nothing is
  exposed beyond loopback by the mapping, but PX4's own UDP listeners bind all
  interfaces.
- **The PTY link is a recorded risk, not a verdict.** R-05 in
  `artifacts/MHS-22-px4-hitl-gz-test-path.md`: a serial-over-TCP bridge can drop,
  merge or split messages. `socat.log`, `px4-link.txt` and `px4-console.log` are
  where that shows; record it, and do not read it as the hub failing. The link is
  torn down on every way out, so a dead run cannot leave a PTY behind for the
  next one to mistake for alive.
- **`px4_sitl` starts no Gazebo of its own.** If two worlds ever appear, PX4 is
  on its Gazebo path (`PX4_SIMULATOR=gz`, `SIM_GZ_EN`, `gz_x500`) and is reading a
  different world than the hub publishes into; nothing in the report would make
  sense. The image and the startup script pin the MAVLink path, and PX4's console
  says `simulator_mavlink start -c 4560` when it is on it.
- **Gazebo's unclean shutdown is not a model fault.** Gazebo sometimes reports
  `corrupted size vs. prev_size` (or a similar allocator message) while it tears
  down, and may exit non-zero on Ctrl-C. That is environment risk R-03 in
  `artifacts/MHS-22-px4-hitl-gz-test-path.md`; it is recorded in `gazebo.log` and
  never changes a run's exit status. The entrypoint owns the teardown and ignores
  Gazebo's status, so the message cannot become a verdict.
- **The first seconds are a transient.** Sensor settling, subscriber warm-up and
  the UDP binds are not a fault; the agent mode says so in `observations.txt`.
  The hub and FakeAutopilot may report 0 in the first seconds. In `px4_sitl` the
  transient is longer: PX4 boots, the estimator aligns, and the hub and PX4 find
  each other over the PTY. In `hitl` it is the board's own start-up: PX4 begins
  streaming when it is ready, and the endpoint's first open can take a moment.
  Record the first seconds; do not judge them.
- **Rendering falls back to software silently.** Choosing `gazebo` or
  `gazebo-headless` is the only thing that turns hardware rendering on; if the
  toolkit is missing, Compose fails loudly (`could not select device driver ""
  with capabilities: [[gpu]]`), but a misconfigured vendor list degrades to
  llvmpipe with only a `libEGL` warning. [Rendering](#rendering) says how to
  check which one you got.
- **`gz_frame_id` warnings are expected.** The models carry Gazebo's
  `<gz_frame_id>` extension, which plain SDF parsing reports as an unknown
  element; Gazebo itself reads it and stamps the sensor messages' `frame_id` with
  `base_link`.
- **Version drift.** The runtime stage installs the current `gz-harmonic` from the
  OSRF repository, not a pinned patch release. `gazebo-version.txt` in every run
  records `gz sim --versions`, so a behaviour change can be attributed to a
  Gazebo change later.
- **`docker compose up` returns 0 even when the run fails.** Compose's `up` does
  not propagate the container's exit status by default; the entrypoint and the
  scripts do exit non-zero on a mechanical failure, and the container shows the
  code (`<service> exited with code 1`). When a shell needs to see it, add
  `--exit-code-from <service>`, which also stops the other services when this one
  exits:
  ```sh
  docker compose up --exit-code-from gazebo-headless-no-gpu gazebo-headless-no-gpu
  ```
  `start-test.sh` uses the attach form, so it returns the container's exit status
  when the container stops.
- **The image must be rebuilt when the package changes.** The image carries the
  package built from this repository's `main` at build time, and the superbuild's
  dependencies are `GIT_TAG main`, so a rebuild is what picks up an upstream
  change. For a local package, use `PX4_HITL_GZ_PACKAGE` instead.

## Provenance

The model family and the world are vendored third-party BSD-3-Clause content from
[PX4/PX4-gazebo-models](https://github.com/PX4/PX4-gazebo-models) at `e5997f4`.
`resources/px4_hitl_gz/gazebo-resources/README.md` records the exact upstream
paths, the licence of each model directory, the no-ARRC statement and every local
deviation from upstream. The setup needs no private image, repository or
credentials: the image is `ubuntu:jammy` plus the public OSRF Gazebo packages, the
bundle's public repositories, and the resources of this repository.

The `px4_sitl` mode adds one external dependency: PX4 SITL built from
[PX4/PX4-Autopilot](https://github.com/PX4/PX4-Autopilot) at the `v1.16.2` tag
(commit `54f0455`), which is BSD-3-Clause. It is built from upstream sources
inside its own image and is neither vendored nor patched; `px4-version.txt` in
every run records the tag, the commit and the build commands. QGroundControl is
not shipped or referenced by any path: it is the tester's instrument.
