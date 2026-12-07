# comm-only integration test

This `test/comm-only/` folder is the first `test/` directory in
`mavlink_hub_package_set`. It is an **integration test** — not a detailed or
unit test — for the **`comm-only`** bundle (`-DBUNDLE=comm-only`): it exercises
the real `serial_byte_transport` and `udp_byte_transport` plugins and the two
MAVLink-traffic agent plugins (`mavlink_hub_heartbeat_generator`,
`mavlink_hub_presence_monitor`) under `mavlink_hub` from one install prefix.
Its scenario/tag structure (`[automatable]` / `[human-observed]`) mirrors the
`mavlink_hub` repository's `docs/functional-test.md`.

Each scenario is a **single `mavlink_hub` instance run in the FOREGROUND** so
its TUI is observable. The scripts only **set up and run** the scenario (create
the transport plumbing, render the fixtures, launch the hub); they start no
background hub and perform **no automatic check**. A human observes the TUI and
verifies the expected behavior by eye.

The scenarios are deliberately **granular** — one isolated transport+agent
configuration per script (nothing vs. `heartbeat_generator` vs.
`presence_monitor` vs. both, each on PTY and on UDP). This lets you watch the
TUI responsiveness and behavior of each piece alone, so you can tell whether a
problem comes from a transport plugin, an agent, or the combination.

## Layout

```
test/comm-only/
├── README.md                # this file
├── scripts/                 # granular scenario runners (one per scenario tier)
│   ├── common.sh            # shared helpers (socat PTY setup, fixture rendering)
│   ├── run_nothing_pty.sh                               + user plan
│   ├── run_nothing_udp.sh                               + user plan
│   ├── run_heartbeat_generator_pty.sh                   + user plan
│   ├── run_heartbeat_generator_udp.sh                   + user plan
│   ├── run_presence_monitor_pty.sh                      + user plan
│   ├── run_presence_monitor_udp.sh                      + user plan
│   ├── run_heartbeat_generator_and_presence_monitor_pty.sh + user plan
│   └── run_heartbeat_generator_and_presence_monitor_udp.sh + user plan
└── resources/               # uninstalled SOURCE-TREE fixtures
    ├── app_config.json                # shared app config template (<PREFIX>, <PLAN>)
    └── run_*_user_plan.json           # one user plan per scenario script
```

Every `run_*_user_plan.json` is the user plan for the matching `run_*.sh` script
(e.g. `run_presence_monitor_pty_user_plan.json` is used by
`run_presence_monitor_pty.sh`). The fixtures live **uninstalled** in the source
tree, separate from the bundle's installed top-level `resources/` (shipped to
`<prefix>/share/mavlink_hub_package_set/`): the top-level `CMakeLists.txt` only
installs the top-level `resources/`, so the scripts reference the test fixtures
with source-tree-relative paths (`<this script dir>/../resources/...`), never
relative to the install prefix.

## Intended behavior

Each scenario brings up a `mavlink_hub` TUI whose **Agent List** and **Endpoint
List** show what the scenario declares, and the agent **Report** column shows the
agents' reports. The two agents behave simply:

- **`mavlink_hub_heartbeat_generator`** emits MAVLink `HEARTBEAT` messages to its
  target endpoint at a configurable rate (`heartbeat_freq`, default 1 Hz) stamped
  with `mavlink_sysid` (the granular plans use **99** so the expected SYS_ID is
  unambiguous).
- **`mavlink_hub_presence_monitor`** counts **every** inbound MAVLink message on
  its endpoint, grouped by SYS_ID, and reports a per-SYS_ID incoming frequency as
  `|all:<hz>|<sysid>:<hz>|...|` (e.g. `|all:1.0|99:1.0|`).

For the two **combined** scenarios (`run_heartbeat_generator_and_presence_monitor_*`)
the endpoints are wired to **loop back**, so this hub's own heartbeats come back
to it as inbound traffic and the `presence` agent's Report column shows SYS_ID
**99** at about the heartbeat rate (e.g. `|all:1.0|99:1.0|`). The isolated
`run_presence_monitor_*`/`run_nothing_*` scenarios have no traffic source, so
their presence report stays empty / `0.0` — the point there is that each piece
loads, connects, and the TUI stays responsive.

The **pass criteria (all `[human-observed]`)** are: the TUI opens and stays
responsive and shows the agents/endpoints the scenario declares; in the combined
scenarios the `presence` agent's Report column additionally shows the
heartbeat_generator's SYS_ID (**99**). The heartbeat frequency is a soft
observation, not a gate.

## Requirements

Same as the [`comm-only` bundle](../../README.md): CMake >= 3.13, a C++17
compiler, Ninja or Make, Git, GoogleTest, and network access to GitHub. The
`*_pty.sh` scripts additionally need **`socat`** (to create the virtual PTY the
serial transport opens); the `*_udp.sh` scripts need nothing extra (UDP on
localhost). No physical hardware is required.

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

Every script takes `--prefix <prefix>` and `--hub <path-to-mavlink_hub>` (see
each `--help` for scenario options such as `--baud`, `--freq`,
`--local-port`/`--remote-port`, or `--port` for the UDP loopback). A script:

1. sets up its transport plumbing (for `*_pty.sh`: a socat virtual PTY pair; the
   hub's serial endpoint opens one end — nothing listens on the other);
2. renders `resources/app_config.json` + its `run_*_user_plan.json` into a
   temporary dir (substituting `<PREFIX>`, `<DEVICE>`, `<BAUD>`, `<FREQ>`,
   `<LOCAL_PORT>`, `<REMOTE_PORT>`), pointing `LD_LIBRARY_PATH` at
   `<prefix>/lib`; and
3. runs `mavlink_hub` in the **foreground** so its TUI is observable. Quit with
   `Ctrl-C`; the script tears down (removes its temp dir, kills its socat).

For example:

```sh
test/comm-only/scripts/run_presence_monitor_pty.sh \
  --prefix <prefix> --hub build-comm-only/_deps/mavlink_hub/src/mavlink_hub-build/mavlink_hub
test/comm-only/scripts/run_heartbeat_generator_and_presence_monitor_udp.sh \
  --prefix <prefix> --hub build-comm-only/_deps/mavlink_hub/src/mavlink_hub-build/mavlink_hub
```

## Scenarios

All pass criteria are `[human-observed]`: watch the TUI and verify it opens/stays
responsive and shows the declared agents/endpoints.

| Script | Transport | Agents in the plan | What to observe in the TUI |
|--------|-----------|--------------------|----------------------------|
| `run_nothing_pty.sh` | serial (socat PTY) | none | Endpoint List shows the serial endpoint connected; no Agent List entries; TUI responsive. |
| `run_nothing_udp.sh` | UDP (localhost) | none | Endpoint List shows the UDP endpoint connected; no Agent List entries; TUI responsive. |
| `run_heartbeat_generator_pty.sh` | serial (socat PTY) | `heartbeat_generator` | Agent List shows `heartbeat` active; TUI responsive. |
| `run_heartbeat_generator_udp.sh` | UDP (localhost) | `heartbeat_generator` | Agent List shows `heartbeat` active; TUI responsive. |
| `run_presence_monitor_pty.sh` | serial (socat PTY) | `presence_monitor` | Agent List shows `presence` active; its Report is empty/`0.0`; TUI responsive. |
| `run_presence_monitor_udp.sh` | UDP (localhost) | `presence_monitor` | Agent List shows `presence` active; its Report is empty/`0.0`; TUI responsive. |
| `run_heartbeat_generator_and_presence_monitor_pty.sh` | serial (socat PTY pair, cross-wired `pty_tx` <-> `pty_rx`) | both | Both agents active; the `presence` report shows SYS_ID **99** at ~the heartbeat rate. |
| `run_heartbeat_generator_and_presence_monitor_udp.sh` | UDP (self-loopback, local port == remote port) | both | Both agents active; the `presence` report shows SYS_ID **99** at ~the heartbeat rate. |

> The two **combined** scenarios loop the endpoint back so the heartbeat_generator's
> HEARTBEATs return to the same hub as inbound traffic: over **UDP** the endpoint
> binds and connects to the **same local port** (127.0.0.1, `local_port ==
> remote_port`), so the datagram is delivered back to the same socket; over
> **serial** the hub declares **two** serial endpoints on the two ends of the
> socat PTY pair (`pty_tx` for the heartbeat target, `pty_rx` for presence), and
> socat bridges the ends so a write on `pty_tx` is read on `pty_rx`. The isolated
> `run_presence_monitor_*` / `run_nothing_*` scenarios have no traffic source, so
> their presence report stays empty / `0.0` — they exist to observe each piece's
> load/connect/TUI behavior in isolation.

## Notes

- The `app_config.json` template loads **both** agent plugins and **both**
  transport plugins; each scenario's `run_*_user_plan.json` decides which
  endpoints/agents are actually created. Loading an unused plugin library is
  harmless.
- Fixtures resolve relative to the source tree. The scripts never install
  anything and never write into the install prefix; their only byproduct is a
  temporary dir holding the rendered configs/plans, removed on exit.
- The heartbeat SYS_ID in the plans is **99**, chosen to be distinct from the
  common autopilot default (1) and the heartbeat_generator's default (255).
