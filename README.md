# wow-wotlk-playerbot-server

A solo-friendly AzerothCore + mod-playerbots WoW 3.3.5a server. This repo holds **only my own config and scripts**; the AzerothCore source, third-party modules, and runtime state live in `upstream/` (gitignored).

## Quickstart

Fresh clone:

```bash
./build.sh    # clones upstream repos at pinned SHAs and builds the docker images
./start.sh    # brings the stack up
```

Subsequent runs: `./start.sh` alone is sufficient.

`start.sh` ensures the latest user configs are deployed into the runtime location, brings up the docker compose stack, and waits for worldserver to bind its port.

WoW client connects to:

- **Auth:** `127.0.0.1:3724`
- **World:** `127.0.0.1:8085`

Other commands:

```bash
./stop.sh                      # stops the stack (volumes preserved)
./backup.sh                    # dumps DBs to ~/Backups/wow-playerbots/
./restore.sh <file.sql.gz>     # restores a prior dump
./compose.sh logs -f ac-worldserver   # any raw docker compose subcommand
```

`./compose.sh` is a thin wrapper that pins `COMPOSE_PROJECT_NAME` and the two `-f` compose files for you, so anything you'd run as `docker compose <...>` can be run as `./compose.sh <...>`.

## Layout

```
.
├── README.md, CLAUDE.md           handoff docs
├── docker-compose.override.yml    my customizations on top of AC's compose
├── compose.sh                     thin `docker compose` wrapper (pins project + -f files)
├── start.sh / stop.sh / build.sh / backup.sh / restore.sh
├── config/
│   └── modules/                   source-of-truth module configs
│       ├── mod_ahbot.conf
│       ├── mod_player_bot_level_brackets.conf
│       ├── Solocraft.conf
│       ├── mod_aoe_loot.conf
│       └── playerbots.conf
└── upstream/                      gitignored
    └── azerothcore-wotlk/         entire AC fork checkout
        ├── .git/                  mod-playerbots/azerothcore-wotlk (Playerbot branch)
        ├── docker-compose.yml     AC's base compose
        ├── env/dist/              runtime state (DB volumes + bind-mount targets)
        └── modules/               7 cloned modules (mod-playerbots, mod-ah-bot, …)
```

`start.sh` copies `config/modules/*.conf` into `upstream/azerothcore-wotlk/env/dist/etc/modules/` on every run, so edits to the tracked configs go live on the next start.

## Adding a new module

1. Clone into `upstream/azerothcore-wotlk/modules/<dir-name>/`. The directory name must match the `Addmod_<NAME>Scripts` function in the module's `src/` (dashes → underscores) — otherwise the worldserver linker errors out. When in doubt, `grep -rE "void Add[a-zA-Z_]+Scripts"` the module's source first.
2. Rebuild the image: `./compose.sh build ac-worldserver ac-authserver ac-db-import`.
3. After the rebuild, copy the new module's `<name>.conf.dist` to `config/modules/<name>.conf` (entrypoint does not auto-convert module configs).
4. Tune the conf, then `./start.sh`.

## Upstream pinning

All upstream code (the AC fork + 7 community modules) lives under `upstream/` and is gitignored — only the pinned SHAs are tracked, in [`upstream.lock`](upstream.lock). Workflow:

- `./build.sh` — clone any missing repos, checkout each at its pinned SHA, then build docker images.
- `./build.sh --status` — read-only check of HEAD vs pinned per repo.
- `./build.sh --update` — fetch each branch tip, checkout, and rewrite `upstream.lock`. Review `git diff upstream.lock` and commit if happy, then `./build.sh` to rebuild against the new SHAs.

To edit an upstream file: make the change inside `upstream/<repo>/`, commit there, then bump that repo's SHA in `upstream.lock` to the new commit — otherwise the next `./build.sh` will reset HEAD and clobber the change.

## Notes

- Volumes (`wow-wotlk-playerbot-server_ac-database`, `wow-wotlk-playerbot-server_ac-client-data`) are preserved across restarts. `start.sh` exports `COMPOSE_PROJECT_NAME=wow-wotlk-playerbot-server` so the project name stays pinned regardless of where the compose file lives.
- `backup.sh` dumps `acore_auth`, `acore_characters`, `acore_playerbots` only. Custom edits to `acore_world` (e.g. spell cooldown overrides) survive a restart via the named volume but are NOT in the backup file — re-apply manually after a `restore.sh` if you ever wipe and rebuild that DB.
- The AC fork at `upstream/azerothcore-wotlk` is `github.com/mod-playerbots/azerothcore-wotlk` on branch `Playerbot`. Upstream AzerothCore proper does **not** work with mod-playerbots.
