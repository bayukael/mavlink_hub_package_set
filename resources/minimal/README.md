# mavlink_hub (minimal bundle runtime package)

A self-contained mavlink_hub runtime produced by `mavlink_hub_package_set` from
the `minimal` bundle. The whole directory is relocatable: copy it anywhere and
run it in place. It does not use the build tree or the install prefix it was
generated from, and it needs no `LD_LIBRARY_PATH` or other setup from the caller.

## Layout

```
mavlink_hub             launcher — run this
bin/mavlink_hub         the real mavlink_hub executable
lib/                    runtime libraries (the hub's internal libraries and
                        its mavlink_hub_sdk / mavlink_endpoint /
                        byte_transport dependencies)
plugins/                agent and transport plugin libraries (empty for the
                        minimal bundle)
config/default.json     default application config
user-plan/default.json  default user plan (no endpoints, no agents)
LICENSES/               the notices of the bundled mavlink_hub ecosystem
                        projects, one file per distinct text, and the map of
                        which project each text came from
README.md               this file
```

`config/` holds application configs, `user-plan/` holds the user plans a config
can point at, and `plugins/` is where transport and agent plugin libraries go.
`LICENSES/` holds the notices of the projects this package redistributes; read
`LICENSES/README.md` for which bundled project each license file came from.
The launcher puts `lib/` (and `plugins/`, when present) on the runtime library
path for you.

## Running

```sh
./mavlink_hub
```

With no arguments the launcher uses `config/default.json`. That config loads no
plugins and starts the default user plan, so the hub comes up with an empty
endpoint list and an empty agent list. Quit with `Ctrl-C` (exit code 0).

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

- The `.json` suffix is optional: `--config default` and `--config default.json`
  are the same file.
- A relative `<ref>` is resolved under `config/`; it may not escape that
  directory (`..` is rejected).
- An absolute `<ref>` is used as-is, so a config stored outside this package can
  be loaded by pointing at it directly.

```sh
./mavlink_hub --config my-config         # uses config/my-config.json
./mavlink_hub -c /path/to/other.json     # uses that file as-is
```

`./mavlink_hub --help` prints the launcher usage and the configs available in
`config/`, without starting the hub.

## Adding plugins or configs

- Put transport and agent plugin libraries in `plugins/` (or anywhere else) and
  reference them from an `agent_lib_list` / `transport_lib_list` entry in a
  config.
- Add configs under `config/`; they appear in `--help`.
- Add user plans under `user-plan/` and point a config's
  `path_to_startup_user_plan` at them.

## Relocating

Copy or move the whole directory, including `lib/` and `plugins/`, and run the
launcher from the new location. Nothing inside the package refers to the
original location, so the original can be removed.
