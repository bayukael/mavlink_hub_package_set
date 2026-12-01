# comm-only integration test

This `test/comm-only/` folder is the first `test/` directory in
`mavlink_hub_package_set`. It is an **integration test** — not a detailed or
unit test — for the **`comm-only`** bundle (`-DBUNDLE=comm-only`): it exercises
the real `serial_byte_transport` and `udp_byte_transport` plugins moving actual
MAVLink traffic, with `mavlink_hub_heartbeat_generator` acting as the traffic
source and `mavlink_hub_presence_monitor` acting as the observer, all running
together under `mavlink_hub` from one install prefix. Its scenario/tag structure
(`[automatable]` / `[human-observed]`) mirrors the `mavlink_hub` repository's
`docs/functional-test.md`.

## Layout

```
test/comm-only/
├── README.md                # this file
├── scripts/                 # reproducible runners (one per scenario tier)
│   ├── common.sh                      # shared helpers (fixtures resolve relative
│   │                                  #   to the source tree, NOT the install prefix)
│   ├── run_loopback_serial.sh         # serial over a socat virtual PTY pair (no HW)
│   ├── run_loopback_udp.sh            # UDP over localhost, two hub instances (no HW)
│   ├── run_real_serial.sh             # real Pixhawk over serial/USB (hardware)
│   └── run_real_udp.sh                # UDP shared with PX4 / QGroundControl (hardware)
└── resources/               # uninstalled SOURCE-TREE fixtures
    ├── app_config.json                # shared app config template (<PREFIX>, <PLAN>)
    ├── user_plan_loopback_serial_sender.json
    ├── user_plan_loopback_serial_receiver.json
    ├── user_plan_loopback_udp_sender.json
    ├── user_plan_loopback_udp_receiver.json
    ├── user_plan_real_serial.json
    └── user_plan_real_udp.json
```

These fixtures live **uninstalled** in the source tree. They are separate from
the bundle's installed top-level `resources/` (shipped to
`<prefix>/share/mavlink_hub_package_set/`): the top-level `CMakeLists.txt` only
installs the top-level `resources/`, so test fixtures stay here and the scripts
reference them with source-tree-relative paths (`<this script dir>/../resources/...`),
never relative to the install prefix. This keeps the same checkout reproducible
from any install prefix or build directory.

## Scope and intended behavior

Running the two plugins together under `mavlink_hub` should behave simply:

- **`mavlink_hub_heartbeat_generator`** emits MAVLink `HEARTBEAT` messages to a
  named endpoint at a configurable rate (`heartbeat_freq`, default 1 Hz) stamped
  with a `mavlink_sysid` (explicitly set to **99** in the loopback fixtures so the
  expected SYS_ID is unambiguous; the real-hardware fixtures leave the generator's
  default 255, since on real hardware the expected presence SYS_ID is the
  autopilot's own, not the generator's).
- **`mavlink_hub_presence_monitor`** listens on the same endpoint and reports, per
  SYS_ID, the frequency of **every** incoming MAVLink message. Its report line is
  `|all:<hz>|<sysid>:<hz>|...|`, e.g. `|all:1.0|99:1.0|`.

The **presence of the expected SYS_ID in the presence_monitor report is the only
hard requirement in every tier.** Frequency is a soft observation, never a hard
gate — a frequency deviation is recorded as a note and never fails a check:

- **Loopback (no hardware):** we control the traffic source, so the report should
  also show a frequency approximately equal to the configured emission rate. That
  frequency check is a **soft assertion** band of **\[0.7×, 1.4×\]** the emission
  rate (for 1 Hz, accept any measured value in **0.7–1.4 Hz**) rather than an
  exact gate. The presence_monitor's 5-event sliding window measures
  `events ÷ (newest – oldest)`, so a steady 1 Hz source reads ~1.25 Hz; the wide
  band absorbs that window behavior and normal UI-refresh jitter, and any in-band
  deviation is recorded as a note, not a failure. Note also that the reading can
  spike very high for the first seconds after connect: bytes buffered while the
  peer was not yet connected drain as a near-simultaneous burst, and the 5-event
  window divides that burst by a near-zero span. It settles to the steady rate
  within a few seconds; judge the frequency only after it settles.
- **Real hardware (serial Pixhawk; UDP shared with PX4/QGC):** a real PX4 emits
  much more than `HEARTBEAT`, so its reported frequency is an **aggregate
  inbound** rate, not a heartbeat rate. Any frequency deviation here, and any
  abnormal frequency on real hardware, is recorded as a **note**, not a failure.

## Requirements

Same as the [`comm-only` bundle](../../README.md): CMake >= 3.13, a C++17
compiler, Ninja or Make, Git, GoogleTest, and network access to GitHub. The
loopback serial script additionally needs **`socat`** (to create the virtual PTY
pair). The real-hardware tiers need the physical device / peer.

## Build the bundle first

The test runs the `mavlink_hub` binary built by the `comm-only` bundle, with its
plugins installed into `<prefix>/lib`. Build and install it once:

```sh
cmake -S . -B build-comm-only \
  -DBUNDLE=comm-only \
  -DCMAKE_INSTALL_PREFIX=<prefix>
cmake --build build-comm-only -j8
cmake --install build-comm-only
```

The two agent plugins land at `<prefix>/lib/libmavlink_hub_heartbeat_generator.so`
and `<prefix>/lib/libmavlink_hub_presence_monitor.so`, and the transport libs at
`<prefix>/lib/libpendarlab-serial_byte_transport.so` and
`<prefix>/lib/libpendarlab-udp_byte_transport.so`. The `mavlink_hub` executable
is **not** installed (its repo defines no install rules); it is produced in the
bundle's build tree and run from there:

```sh
build-comm-only/_deps/mavlink_hub/src/mavlink_hub-build/mavlink_hub --help
```

## How to run a scenario

Each runner takes `--prefix <prefix>` and `--hub <path-to-mavlink_hub>`, plus
scenario options (see each `--help`). The runners render the `resources/`
templates into a temporary dir, substituting the `<PREFIX>` placeholder and the
per-role `<PLAN>` / `<DEVICE>` / port placeholders, then launch `mavlink_hub`.
`LD_LIBRARY_PATH` is pointed at `<prefix>/lib` so the dlopen'ed plugin transports
can resolve their dependencies.

### Loopback serial (no hardware)

```sh
test/comm-only/scripts/run_loopback_serial.sh \
  --prefix <prefix> --hub build-comm-only/_deps/mavlink_hub/src/mavlink_hub-build/mavlink_hub
```

`run_loopback_serial.sh` starts a socat virtual PTY pair, runs a **sender** hub
(with `heartbeat_generator`) off one end in the background, and runs a
**receiver** hub (with `presence_monitor`) off the other end in the foreground.
Read the receiver's TUI **Agent list → Report** column for the `presence` agent.

Add `--check` to run both hubs headless and assert the pass criteria
automatically (exits 0 on PASS, 1 on FAIL) — the CI/`[automatable]` path:

```sh
test/comm-only/scripts/run_loopback_serial.sh \
  --prefix <prefix> --hub <hub> --check
```

### Loopback UDP (no hardware)

```sh
test/comm-only/scripts/run_loopback_udp.sh \
  --prefix <prefix> --hub build-comm-only/_deps/mavlink_hub/src/mavlink_hub-build/mavlink_hub
```

`run_loopback_udp.sh` runs two hub instances on localhost: a **sender** (its UDP
endpoint sends `heartbeat_generator` traffic to `127.0.0.1:<recv-port>`) in the
background, and a **receiver** (its UDP endpoint binds `<recv-port>` with
`presence_monitor`) in the foreground. Read the receiver's TUI **Agent list →
Report** column. Add `--check` for the headless automated pass.

### Real-hardware serial (Pixhawk)

```sh
test/comm-only/scripts/run_real_serial.sh --prefix <prefix> --hub <hub> \
  [--device /dev/ttyUSB0] [--baud 115200]
```

### Real-hardware / shared UDP (PX4 / QGC)

```sh
test/comm-only/scripts/run_real_udp.sh --prefix <prefix> --hub <hub> \
  [--local-port 14550] [--remote-addr 127.0.0.1] [--remote-port 14540]
```

## Scenarios and pass criteria

Each scenario below lists its setup and explicit pass criteria tied to
observable `presence_monitor` reports. `[automatable]` means its outcome can be
decided without a live TUI — either a clean exit / staying alive, or (for the
loopback tiers, with `--check`) by mining the receiver's captured stream for the
presence_monitor report token. `[human-observed]` means the default observing
mode needs a person to read the receiver's TUI report.

| Id | Tier | Transport/Peer | Setup | Pass criteria | Tags |
|----|------|----------------|-------|---------------|------|
| LS | loopback | serial over socat PTY pair | `run_loopback_serial.sh` | Both hubs stay alive (no crash) | [automatable] |
| LS | loopback | serial over socat PTY pair | `--check` | Receiver `presence` report contains SYS_ID **99** (the heartbeat_generator's sysid) | [automatable] |
| LS | loopback | serial over socat PTY pair | `--check` | Report frequency within **\[0.7, 1.4\]×** `heartbeat_freq` — soft assertion, recorded as a note | [automatable] |
| LS | loopback | serial over socat PTY pair | default (observe) | As above, read from the receiver TUI | [human-observed] |
| LU | loopback | UDP over localhost (two hubs) | `run_loopback_udp.sh` | Both hubs stay alive (no crash) | [automatable] |
| LU | loopback | UDP over localhost (two hubs) | `--check` | Receiver `presence` report contains SYS_ID **99** (the heartbeat_generator's sysid) | [automatable] |
| LU | loopback | UDP over localhost (two hubs) | `--check` | Report frequency within **\[0.7, 1.4\]×** `heartbeat_freq` — soft assertion, recorded as a note | [automatable] |
| LU | loopback | UDP over localhost (two hubs) | default (observe) | As above, read from the receiver TUI | [human-observed] |
| RS | real HW | serial Pixhawk | `run_real_serial.sh --device <pt>` | `presence` report contains the autopilot's SYS_ID, confirmed manually via QGroundControl / MissionPlanner or another stable system | [human-observed] |
| RU | real HW | UDP shared with PX4 / QGC | `run_real_udp.sh` | `presence` report contains the expected peer SYS_ID(s), at minimum the autopilot's SYS_ID (typically 1) | [human-observed] |

Frequency notes on real hardware (RS/RU): a real PX4 emits far more than
`HEARTBEAT`, so its reported frequency is an aggregate inbound rate, **not** the
heartbeat rate. Record any frequency deviation, and any abnormal frequency, as a
note; it is not a failure.

## Notes

- The `app_config.json` template loads **both** agent plugins and **both**
  transport plugins; the per-role user plans decide which endpoints/agents are
  actually created. Loading an unused plugin is harmless.
- Fixtures resolve relative to the source tree. The scripts never install
  anything and never write into the install prefix.
- The default loopback heartbeat SYS_ID is **99**, chosen to be distinct from the
  common autopilot default (1) and from the heartbeat_generator's default (255),
  so the expected SYS_ID in the pass criteria is unambiguous.
