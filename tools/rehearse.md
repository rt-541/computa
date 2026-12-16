# Rehearsal in the real 42.22 engine

Headless throwaway server (a rehearsal script that boots a dedicated server from the game install), minimal mod set, never `--full`. No client runs
there: client Lua, `ModData.transmit` receipt and anything in the world are not covered (see docs/testing).

## Commands

`R` = your rehearsal script, `W` = the folder holding Computa and the companion mod.

1. Computa alone: `sudo bash $R --mods '\truemusic' --add-local $W/Computa/Contents/mods/Computa --probe $W/Computa/tools/probe_boot.lua`
2. Computa + RT541Fixes N: the same plus `--add-local $W/RT541Fixes/Contents/mods/RT541Fixes`
3. Computa + RT541Fixes N-1 (still has the storage code): extract it with
   check out the version before the storage code moved and pass that folder to `--add-local`.

`probe_boot.lua` is one file (the rehearsal installs a single probe file): the probe code followed by
`tests/fixtures/rt541zones-modData.lua` inlined as `FIXTURE_DATA()`. Rebuild by replacing that function body when
the fixture changes.

## Last verdicts (2026-11-19, game 42.22.2)

| Run | VERDICT | blockers | mod Lua errors at load | loading line | Computa |
|---|---|---|---|---|---|
| 1 Computa alone | STARTED | none | none | Computa 1 | on, `config: loaded defaults version 1 (presets 39, pins 0, classify steps 33, sortMode timed)` |
| 2 Computa + RT541Fixes N | STARTED | none | none | Computa 1, RT541Fixes 1 | on, no `required mod` and no `stays off` |
| 3 Computa + RT541Fixes N-1 | STARTED | none | none | Computa 1, RT541Fixes 1 | off: `[Computa] RT541Fixes storage is still loaded: Computa stays off` |

Error heads in all three runs are the vanilla noise only (WindowShape property, RaceCar58 extents, Item_Dice icon).

## Probe answers

- `getModFileReader("Computa", "media/computa/defaults.json", false)` reads the file (14043 bytes);
  `"\\Computa"` does NOT. Use the bare id (ConfigServer tries both and logs the one that worked).
- Event order on the dedicated server, with a handler registered when server Lua loads: `OnGameBoot` fires first
  (after server Lua is loaded), then `OnInitGlobalModData`, then `OnServerStarted`. Boot.start ran from OnGameBoot
  (`modDataReady` was already true by OnServerStarted).
- `getScriptManager():FindItem("Base.Axe")` and `"Base.Hammer"` are found with `Module.Name`; `Base.NoSuchItemXyz` is nil.
- `ComputaView` is in the server's global ModData after start (2 keys) and `ModData.transmit` is a function.
  Receipt by a client is untested here.
- Migration on the seeded fixture: 2 houses, 44 zones, 128 containers copied, equal to the fixture's counts
  (`[Computa] migrate: <hid>: zones 42, containers 126 ...`, `migrate: done, 2 safehouses copied`); `computa_zones.json`
  written (60223 bytes); `RT541Zones` untouched; second run `skipped=already migrated`.
  Lua cannot delete a file, so the probe makes `Store.exists` report false for that one call instead of deleting
  `computa_zones.json`. At the real boot `migrate: skipped: no RT541Zones data` (fresh config dir) was logged,
  because the probe seeds the data only after OnServerStarted.
- The probe's migration also runs when the Boot guard has Computa off (run 3): it calls `Migrate.run()` directly,
  so that row proves only the guard line and that the server still starts.

## Gather check (2026-11-19, game 42.22.2, run 2 only: Computa + RT541Fixes N, truemusic)

VERDICT STARTED, blockers none, no Computa Lua errors. The probe prints that `Computa.Gather.Server.onClientCommand` is a function
and was added to `Events.OnClientCommand` (the probe wraps `Add` at load, before Boot installs), and that `ComputaGatherSupplies`
is a table with `new`, `serverStart` and `complete` functions. A real gather needs a client and is not covered.
