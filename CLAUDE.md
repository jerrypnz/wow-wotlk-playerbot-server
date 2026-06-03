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

To override any AC conf value temporarily, use the `AC_<KEY>` env var convention in `docker-compose.override.yml`. AC derives the name in `IniKeyToEnvVarKey` (`src/common/Configuration/Config.cpp`): `.`/` `/`-` → `_`; a `_` is inserted **only** at a lowercase→UPPERCASE boundary (`aB`→`A_B`) and at digit boundaries (`a1`→`A_1`, `1a`→`1_A`); then uppercase and prepend `AC_`. **Consecutive capitals do NOT split** — `MaxGroupXPDistance` → `AC_MAX_GROUP_XPDISTANCE` (not `..._XP_DISTANCE`). E.g. `AiPlayerbot.RandomBotMaxLevel` → `AC_AI_PLAYERBOT_RANDOM_BOT_MAX_LEVEL`, `MinDualSpecLevel` → `AC_MIN_DUAL_SPEC_LEVEL`. Env-var changes need a container **recreate** to take effect (`./compose.sh up -d ac-worldserver`), not just `restart`.

**A wrong env-var name fails silently** (the override is simply never read — no warning). Always verify after editing: the worldserver logs `> Config: Found config value '<key>' from environment variable '<AC_VAR>'` at startup for every override it actually applies (but only when the value differs from the `.dist` default). So:

```bash
./compose.sh logs ac-worldserver | grep "from environment variable"
```

A non-default override **missing** from that list means the `AC_` name is wrong. This is how we caught five dead overrides (`AC_MINDUALSPECLEVEL`, `AC_MAILDELIVERYDELAY`, `AC_MAXGROUPXPDISTANCE`, `AC_RATE_REWARDQUESTMONEY`, `AC_RATE_REWARDBONUSMONEY`) that had silently done nothing — fixed 2026-06-03.

## Non-obvious gotchas

These are the things that have bitten us. Worth preserving across sessions:

1. **Docker stdin needs a pty.** When sending console commands to the worldserver from outside (e.g. `playerbots rndbot init`), `echo > /proc/1/fd/0` echoes to the TTY *output* — the command appears in `docker compose logs` but the worldserver never sees it. Use `docker attach` with a pty wrapper (Python `pty.openpty()` works headless). Verified failure: see the saved memory file `feedback_docker_console_input.md`. Verify behavior changes via DB / log side effects, not just by what shows up in `logs`.

2. **Module directory name must match the loader function.** AC auto-generates `Addmod_<DIR_WITH_DASHES_TO_UNDERSCORES>Scripts` and links against the module's loader. If they don't match, you get `undefined reference to Addmod_XXX`. Specifically: the AH bot module dir is `mod-ah-bot` (dash between `ah` and `bot`) — cloning as `mod-ahbot` breaks the build. We run the **mod-ah-bot-plus** fork there: its loader dual-defines both `Addmod_ah_botScripts()` and `Addmod_ah_bot_plusScripts()`, so it links cleanly at the `mod-ah-bot/` dir name (no rename needed). Always `grep -rE "void Add[a-zA-Z_]+Scripts"` the cloned module's `src/` before assuming the directory name is correct.

3. **Module `.conf` files don't auto-create from `.dist`.** AC's entrypoint converts `worldserver.conf.dist → worldserver.conf` but skips modules. Every module either needs its `.conf` to exist in `config/modules/` (`start.sh` copies it into the runtime location) or you get a flood of `Missing property X.Y` warnings on `GetOption` calls — module still works at defaults, but logs are noise.

4. **Hearthstone cooldown override** lives in `acore_world.spell_cooldown_overrides` row Id=8690 (RecoveryTime=0). It's NOT in the `backup.sh` dump (acore_world is excluded). Survives normal restarts via the named volume. If acore_world ever gets wiped and re-seeded, re-insert this row.

5. **AH bot config is 100% file-based.** As of 2026-05-27 the AH bot is the **mod-ah-bot-plus** fork (`github.com/NathanHandley/mod-ah-bot-plus`, cloned at the `mod-ah-bot/` dir — see gotcha #2). Everything — quality distribution, item filters, pricing — lives in `config/modules/mod_ahbot.conf`. The old `acore_world.mod_auctionhousebot` DB table is **ignored** by this fork (its rows are dead; don't bother editing them). Quality is per-category × per-quality via `ListProportion.Category<X>.Quality<Y>` (categories: Armor, Weapon, TradeGood, Consumable, Gem, Recipe, …); pricing is predictable via `PriceMultiplier.*` + `AdvancedPricing.*` (no market-tracking like the old `UseMarketPriceForSeller`). Seller char is `GUIDs = 1003` (plural — supports multiple bot chars); target fill is `{Alliance,Horde,Neutral}.{Min,Max}Items = 2000`. We deliberately use the fork's Blizzlike quality defaults (green-leaning gear, few epics), NOT the old blue-leaning split. Since it's all in the tracked conf, it survives an `acore_world` reseed (no SQL to re-run). To change tuning: edit the conf → `./reload.sh` → flush+repopulate with `ahbot empty` then `ahbot update` at the worldserver console (gotcha #1's pty wrapper; commands are `ahbot ...` with NO leading dot at the console), or just let the 1-min sell cycles refill.

6. **mod-playerbots requires the fork.** `github.com/mod-playerbots/azerothcore-wotlk` on branch `Playerbot`. Upstream AzerothCore proper does NOT work. Some community modules also lag the fork — if a module fails to build, pin to an older commit/release of that module roughly contemporary with the fork's last update.

## Persistent test state

These exist in the DB volume and shouldn't surprise you:

- Account `AHBOT` (id 102), character `Marco` (guid 1003) — the AH bot (mod-ah-bot-plus) seller character; set as `GUIDs` in `mod_ahbot.conf`. Don't delete.
- Bot pool: ~2000 randombot characters; ~1000 online at any time (periodic online/offline ratio 2.0).
- Random bot level distribution is managed by `mod-player-bot-level-brackets` (dynamic mode, RealPlayerWeight=12).
- Custom NPC `creature_template` entries from added modules: **55002** (npc-services), **601015** (npc-enchanter), **190010** (transmog). These are definitions only — they're placed in-world via one-time GM `.npc add`, so they won't appear until spawned. Same pattern as mod-assistant's 9000000.

## Installed modules (all under `upstream/azerothcore-wotlk/modules/`)

- mod-playerbots (the core of this server)
- mod-ah-bot-plus (auction house populator; NathanHandley fork, cloned at the `mod-ah-bot/` dir — config-driven, see gotcha #5)
- mod-assistant (utility NPC; entry 9000000 — spawn one-time via GM `.npc add`)
- mod-junk-to-gold
- mod-player-bot-level-brackets
- mod-solocraft
- mod-npc-services (utility NPC — rename/customize/appearance/etc.; entry 55002; spawn one-time via GM `.npc add`. No config file, runs at defaults.)
- mod-npc-enchanter (NPC that applies gear enchants; entry 601015 "Beauregard Boneglitter"; spawn via GM `.npc add`. Config `npc_enchanter.conf` — we set `Enchanter.Announce = 0` to avoid per-login spam from the ~1000 bots.)
- mod-ptr-template (`.template list` / `.template apply` commands to instantly gear/level a char from Blizzlike/VMaNGOS preset sets; no NPC. Config `mod_ptr_template.conf`; `EnableApplySecurity`/`EnableListSecurity = 0` (the defaults) deliberately leave it usable by normal non-GM characters. `LoginTemplateIndex = 0` so it never auto-applies on bot login.)
- mod-transmog (transmogrification NPC + account-wide appearance collection; entry 190010 "Ethereal Warpweaver"; spawn via GM `.npc add`. Config `transmog.conf` at defaults — collection system on, ~free cost, no token/premium gating. Stores player data in `acore_characters` tables `custom_transmogrification`, `custom_transmogrification_sets`, `custom_unlocked_appearances` — so it IS covered by `backup.sh`, unlike world-DB content.)

## Repo etiquette

- When adding new modules: clone into `upstream/azerothcore-wotlk/modules/<correct-name>/`, then copy the module's `<name>.conf.dist` into `config/modules/<name>.conf` so it's tracked from day one.
- When editing an upstream file is unavoidable: it pollutes the AC fork's `git status`. Prefer the env-var override path through `docker-compose.override.yml` first.
- The user explicitly does NOT want to operate as GM during normal play. One-time GM actions (spawning the Assistant NPC, creating the AHBOT account) are fine; gameplay actions via `.commands` are not.
