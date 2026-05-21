# CLAUDE.md

Handoff for future Claude sessions. Read once, then act.

## Mental model

This is a **user-owned config repo at root** wrapping a much larger AzerothCore + mod-playerbots checkout that lives gitignored under `upstream/`. Do NOT commit anything inside `upstream/` to the root repo — it has its own `.git` (the mod-playerbots fork) and is treated as opaque dependencies from this repo's point of view.

User-owned (tracked in root repo): `docker-compose.override.yml`, `compose.sh`, `start.sh`, `stop.sh`, `build.sh`, `backup.sh`, `restore.sh`, `config/modules/*.conf`, `README.md`, this file, `.gitignore`.

Upstream (gitignored): `upstream/azerothcore-wotlk/` — entire AC fork tree, including the 7 nested module clones inside its `modules/` dir.

## Build & run

```bash
./build.sh                       # sync upstream repos to upstream.lock SHAs + docker compose build
./build.sh --status              # read-only divergence report
./build.sh --update              # fetch branch tips, checkout, rewrite upstream.lock (no build)
./start.sh                       # bring stack up; refreshes runtime configs from config/modules/
./stop.sh                        # stop stack (volumes preserved)
./reload.sh                      # re-copy config/modules/*.conf + restart ac-worldserver
./backup.sh                      # dump DBs to ~/Backups/wow-playerbots/
./restore.sh <file.sql.gz>       # restore a prior dump
```

**Upstream pinning** — `upstream.lock` (TSV: path / remote / branch / sha) records the exact commit of each upstream repo. `./build.sh` reads it to clone/checkout. `./build.sh --update` is the only thing that mutates the lockfile. NEVER edit an upstream file and forget to bump `upstream.lock` to the new commit — the next `./build.sh` will reset HEAD and clobber your edits.

For docker compose work that isn't wrapped by a script, use `./compose.sh` — it pins `COMPOSE_PROJECT_NAME` and the two `-f` files and `exec`s `docker compose` with your args appended:

```bash
./compose.sh ps
./compose.sh logs -f ac-worldserver
./compose.sh build ac-worldserver ac-authserver ac-db-import   # rebuild image after adding/changing a module
./compose.sh restart ac-worldserver                            # pick up DB or runtime conf changes
./compose.sh down                                              # stop (volumes preserved)
```

The `COMPOSE_PROJECT_NAME` pin inside `compose.sh` is **critical** — without it the project name defaults to `azerothcore-wotlk` (from the directory of the first `-f` file), which creates new empty volumes and "loses" all the user's data. Always invoke docker compose for this stack through `compose.sh` rather than running `docker compose` directly.

## Config flow

```
config/modules/<name>.conf          (source of truth, tracked)
        ↓ copied by start.sh / reload.sh
upstream/azerothcore-wotlk/env/dist/etc/modules/<name>.conf
        ↓ bind-mounted into ac-worldserver
worldserver reads it at startup
```

To change a module config:
1. Edit `config/modules/<name>.conf`
2. `./reload.sh` (stack already up — re-copies confs + restarts worldserver) or `./start.sh` (stack is down)

AC's `.reload config` console command only reloads `worldserver.conf`; module confs are read once at startup, so a worldserver restart really is required.

To override any AC conf value temporarily, use the `AC_<KEY>` env var convention in `docker-compose.override.yml` — AC converts the key with a specific rule (every camelCase boundary becomes `_`, dots become `_`, then upper, then prepend `AC_`). E.g. `AiPlayerbot.RandomBotMaxLevel` → `AC_AI_PLAYERBOT_RANDOM_BOT_MAX_LEVEL`.

## Non-obvious gotchas

These are the things that have bitten us. Worth preserving across sessions:

1. **Docker stdin needs a pty.** When sending console commands to the worldserver from outside (e.g. `playerbots rndbot init`), `echo > /proc/1/fd/0` echoes to the TTY *output* — the command appears in `docker compose logs` but the worldserver never sees it. Use `docker attach` with a pty wrapper (Python `pty.openpty()` works headless). Verified failure: see the saved memory file `feedback_docker_console_input.md`. Verify behavior changes via DB / log side effects, not just by what shows up in `logs`.

2. **Module directory name must match the loader function.** AC auto-generates `Addmod_<DIR_WITH_DASHES_TO_UNDERSCORES>Scripts` and links against the module's loader. If they don't match, you get `undefined reference to Addmod_XXX`. Specifically: the AH bot module is `mod-ah-bot` (dash between `ah` and `bot`) — cloning as `mod-ahbot` breaks the build. Always `grep -rE "void Add[a-zA-Z_]+Scripts"` the cloned module's `src/` before assuming the directory name is correct.

3. **Module `.conf` files don't auto-create from `.dist`.** AC's entrypoint converts `worldserver.conf.dist → worldserver.conf` but skips modules. Every module either needs its `.conf` to exist in `config/modules/` (`start.sh` copies it into the runtime location) or you get a flood of `Missing property X.Y` warnings on `GetOption` calls — module still works at defaults, but logs are noise.

4. **Hearthstone cooldown override** lives in `acore_world.spell_cooldown_overrides` row Id=8690 (RecoveryTime=0). It's NOT in the `backup.sh` dump (acore_world is excluded). Survives normal restarts via the named volume. If acore_world ever gets wiped and re-seeded, re-insert this row.

5. **AH bot quality distribution** lives in `acore_world.mod_auctionhousebot` (one row per AH: 2 Alliance, 6 Horde, 7 Neutral) — NOT in `mod_ahbot.conf`. The conf only holds class/binding/level filters and the seller's account/GUID. Quality split is per-bucket: `percent{grey,white,green,blue,purple,orange,yellow}items` for non-tradegoods, and the matching `*tradegoods` columns for trade goods. Current tuning: Items row is `0/12/18/10` (no whites, blue-leaning), TG row is the upstream default `27/12/10/1`. The module groups all non-tradegoods into one "Items" bucket — there's no separate per-class (armor/weapon vs consumable/recipe) quality split, but the conf's `VendorItems=0` + `OtherItems=0` filters make the Items pool predominantly drop-loot armor/weapons in practice. Values reload on worldserver restart. NOT in the `backup.sh` dump; if `acore_world` is reseeded, the upstream SQL will restore defaults (`10/30/8/2` for items) and you'll need to re-run the UPDATE.

5. **mod-playerbots requires the fork.** `github.com/mod-playerbots/azerothcore-wotlk` on branch `Playerbot`. Upstream AzerothCore proper does NOT work. Some community modules also lag the fork — if a module fails to build, pin to an older commit/release of that module roughly contemporary with the fork's last update.

## Persistent test state

These exist in the DB volume and shouldn't surprise you:

- Account `AHBOT` (id 102), character `Marco` (guid 1003) — the mod-ah-bot daemon owner. Don't delete.
- Bot pool: ~2000 randombot characters; ~1000 online at any time (periodic online/offline ratio 2.0).
- Random bot level distribution is managed by `mod-player-bot-level-brackets` (dynamic mode, RealPlayerWeight=12).

## Installed modules (all under `upstream/azerothcore-wotlk/modules/`)

- mod-playerbots (the core of this server)
- mod-ah-bot (auction house populator)
- mod-assistant (utility NPC; entry 9000000 — spawn one-time via GM `.npc add`)
- mod-junk-to-gold
- mod-player-bot-level-brackets
- mod-solocraft

## Repo etiquette

- When adding new modules: clone into `upstream/azerothcore-wotlk/modules/<correct-name>/`, then copy the module's `<name>.conf.dist` into `config/modules/<name>.conf` so it's tracked from day one.
- When editing an upstream file is unavoidable: it pollutes the AC fork's `git status`. Prefer the env-var override path through `docker-compose.override.yml` first.
- The user explicitly does NOT want to operate as GM during normal play. One-time GM actions (spawning the Assistant NPC, creating the AHBOT account) are fine; gameplay actions via `.commands` are not.
