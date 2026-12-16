# Computa: Organize My Base

A Project Zomboid Build 42 mod (id `Computa`, needs 42.22 or newer) that keeps a base tidy. Put containers into named
storage zones, then let the mod move loose and misplaced items into the right zone, either while a progress bar fills
or by sending your character to carry them. A base computer finds and fetches items by name from anywhere in the
base. Zones live in a JSON file the server admin can read and edit; the rules for what goes where are JSON too.

Needed on the server and on every client. Works in multiplayer (safehouses) and in single player.

- [What it does](#what-it-does)
- [Install](#install)
- [Compatibility](#compatibility)
- [Configuration](#configuration)
- [The zones file](#the-zones-file)
- [Admin commands](#admin-commands)
- [Logging](#logging)
- [FAQ](#faq)
- [Changelog](#changelog)
- [Tests](#tests)

Full key-by-key reference: [docs/config-reference.md](docs/config-reference.md) (generated from the same schema the
mod validates with, so it cannot drift).

## What it does

Inside a safehouse you belong to, right-click the ground or a container:

```
Safehouse >
  Storage >
    Sort items here          loose items on the clicked square
    Storage zones...         the zones panel
    Use computer             at a base computer
    Reload zones from file   admins only
  Zone (crate) >             on a clicked container
    <its zone and free space>
    Put in zone >            zones A to Z, grouped; New zone by type >; New custom zone...
    Sort this box            this container only
    Keep out of sorting | Allow sorting again
    Remove from zone
```

The same container menu is in the **loot window**: right-click a container's button there (the window highlights the
container it shows, so there is no doubt which box you are setting up) and, after the game's own Rename, come
**Storage zone >** (the Zone submenu above, for exactly that container) and **Storage zones...** (the panel, on that
container's zone). You have to stand inside the base the container is in; bags, vehicles and the floor keep the game's
menu.

Three ways to sort, from small to large:

| Entry | What it sorts |
|---|---|
| **Sort this box** | the contents of one container, into the zones they belong to |
| **Sort items here** | the loose items on the clicked square (floor items), into zones |
| **Organize base** | everything in the base: loose items and misplaced contents of every container; found in the computer panel |

The container menus list zones **A to Z by name**. The order of zones in the zones panel is a different thing: it is
the **priority** used when sorting (the first zone that accepts an item and has room gets it), and the panel's up and
down buttons change it. So the menu is easy to scan and the sort stays predictable.

**Zones.** A zone is a name plus rules: item categories, exact item types, or a preset (a ready-made rule set such as
"Long guns", "Perishables" or "Skill shelf: Carpentry"). A zone has any number of containers. A zone can be the
**catch-all**, which takes what no other zone wants or has room for. Containers can be kept out of sorting, and one
container can be the **outbox**, where the computer delivers fetched items. Journals, spice racks, worn and favourited
items, and bags with contents are never moved (the never-move list is configurable).

**The computer.** A desktop computer inside the base is a terminal for the zones. Search or browse what the zoned
containers hold, tick items, and Fetch: they arrive in the outbox. Fetching is deliberately slower than walking:
each item costs time, plus time per square between the computer and its container (sandbox options). The computer also
runs **Organize base**.

**Timed or walk.** The server chooses how a sort moves items (`sortMode` in the configuration):

- `timed` (default): the server moves the items while a progress bar fills. The bar length follows from the item count
  and the sandbox options (items per second, minimum and maximum seconds).
- `walk`: the server plans the moves and your character carries them: pick up at one container, walk, put down in
  another, in trips sized to what the character can carry. Every step is checked again as it happens. A blocked path, a
  container that is gone or a full target skips that move, is logged, and leaves the item where it was or in your
  inventory (it is listed in the summary); nothing is duplicated or lost.

`sortMode` is enforced by the server: with `walk` the timed plan, sort start and fetch order are refused, and with
`timed` the walk commands are. Single player follows the same setting. A walk ends when the character stops
answering for a long time (two minutes plus fifteen seconds per move of the chunk being carried), leaves, dies or the
admin switches Computa off; the client is told to stop walking.

In both modes the server owns the state, every move is re-checked before it happens, and a cancelled sort leaves every
item in exactly one place.

## Base supplies

Crafting and building usually stall on missing nails, planks or rags that sit in a box across the base. Tick
**Base supplies** on a zone in the rule editor to make it a supply zone. Then, standing in a safehouse you own or belong
to, the crafting and building windows show two buttons in their header:

- **Gather from base supplies** asks the server for what the open recipe is missing. A progress bar fills (same pace as
  a sort), then the items land in your main inventory.
- **Return to base supplies** appears while you carry gathered items and puts them back: to their zone, else to the
  container they came from; what finds no room stays with you.

The server decides everything: it takes only from supply zones, never from kept containers, the outbox, appliances,
mannequins or bins, never worn, favourited or loaded-bag items, and counts uses for drainables such as a half-used
bottle. One gather is capped by `supply.maxItems` and `supply.maxWeight`; `supply.enabled` switches the feature off,
and `supply.presets` lists the presets whose new zones start as supply zones (empty by default). It refuses while a sort
or fetch runs in the house, and logs every gather and refusal (log area `gather`). Repair windows are not covered:
repairing in B42 is a context-menu action, not a recipe panel.

## Install

1. Subscribe to the mod on the Steam Workshop (or copy `Contents/mods/Computa` into the game's `mods` folder).
2. Multiplayer: add `Computa` to the server's `Mods=` list and the Workshop item to `WorkshopItems=` in the server
   ini; players download it when they join.
3. Single player: enable the mod when you create or load a save.
4. Optional: sandbox page **Computa** (see below), and the two JSON files in `Zomboid/Lua`
   (`computa_config.json`, `computa_zones.json`).

## Compatibility

- Project Zomboid **Build 42.22 or newer** (`versionMin=42.22`). No other mod is required (no `require=` line).
- **Multiplayer:** zones belong to the game's safehouses. Members of a safehouse and admins may edit its zones.
- **Single player:** 42.22 has no safehouses in single player, so a base is a building you mark: right-click inside it
  and choose **Make this building my base**. Zones are kept per save (`computa_zones_<world>.json`).
- **Item mods:** the shipped defaults know only vanilla items. Items from other mods fall into the generic rules
  (their category, weight and flags) and are sorted by those. To give a mod's items a home of their own, **pin** them in
  the override file: `itemsPin` maps an item type to a preset id, and `presetsAdd` and `classifyFirst` add whole
  groups (for example one zone per caliber). [docs/example-override.json](docs/example-override.json) is a complete
  worked example. A pin to an item type that does not exist, or to an unknown preset, is skipped with one log line;
  everything else in the file still applies.
- **Older storage mods:** Computa stays off, and logs why, while a mod that carries the old copy of this storage
  system is loaded, so two mods never sort the same base. The old kill-switch file name `rt541_zones_off` is still
  honoured next to `computa_off`.

## Configuration

Two layers, both JSON:

1. **Shipped defaults** inside the mod (`media/computa/defaults.json`): limits, how item weight is counted, the
   never-move list, container types, presets, classification steps and the "New zone by type" menu.
2. **Server override**, `computa_config.json` in the server's `Zomboid/Lua` folder (the save's `Lua` folder in single
   player). Same keys, merged key by key with the override winning (lists are replaced whole), plus the override-only
   keys `presetsAdd`, `presetsReplace`, `itemsPin`, `classifyFirst` and `newSafehouseZones`. Changing it needs no
   Workshop upload: restart the server, or use the reload admin command.

```json
{
  "version": 1,
  "sortMode": "walk",
  "limits": { "maxZones": 60 },
  "itemsPin": { "MyGunMod.RepairPack": "armory_parts" }
}
```

A missing or broken override never stops the server or sorting: the problem is logged with the file, the path and the
rule that failed, and the defaults are used. Unknown keys are logged and ignored.

**Sandbox page "Computa"** (set in the server's sandbox options or the new-game screen):

| Option | Default | Meaning |
|---|---|---|
| Enabled | on | Turns the whole mod on or off |
| Sort: items per second | 5 | Items moved per second by a timed sort |
| Sort: minimum seconds | 3 | Shortest a timed sort takes |
| Sort: maximum seconds | 180 | Longest a timed sort takes; larger runs are sped up to fit |
| Computer: seconds per item | 10 | Time per item fetched |
| Computer: seconds per square | 1 | Extra time per square between computer and container |
| Computer: minimum seconds | 30 | Shortest a fetch takes |
| Debug log | off | Extra `[Computa] debug` lines in the server log |

**Kill switch.** Create an empty file `computa_off` in `Zomboid/Lua` to switch sorting off at once, without a restart;
delete it to switch sorting back on. The server notices it while running, logs the change and tells the clients, whose
menus say sorting is off. Setting Enabled off in the sandbox does the same on the next start.

**Where the files are.** Up to game version 42.22 all of Computa's files are in `Zomboid/Lua/`. Since 42.23 the game gives
every mod its own folder: what Computa writes (`computa_zones.json`, its backup, `computa_report.json`) is in
`Zomboid/mod_storage/computa/`. Files you write (`computa_config.json`, `computa_cmd.json`, `computa_off`) are found in
either folder; when both have one, the one in `mod_storage/computa/` is read. Back up that folder with your saves: your
zones are in it.

## The zones file

`computa_zones.json` in `Zomboid/Lua` holds every safehouse's zones. It is written pretty-printed with sorted keys, so
hand edits and diffs stay readable. Each safehouse is keyed by its id `x,y,w,h`; each container by its key
`x,y,z,n` (square and the container's index on it). The order of the `zones` list is the priority.

```json
{
  "format": "computa-zones",
  "version": 1,
  "houses": {
    "1000,2000,40,30": {
      "rev": 17,
      "zMin": -1,
      "zMax": 3,
      "nextZone": 35,
      "zones": [
        {
          "id": "z1",
          "name": "Ammo: 9x19mm",
          "preset": "armory_ammo",
          "cats": [],
          "items": ["Base.Bullets9mm"],
          "containers": ["1002,2003,0,1"],
          "accept": [],
          "catchall": false
        }
      ],
      "keep": ["1008,2005,0,1"],
      "never": [],
      "outbox": "1009,2005,0,1",
      "types": { "1002,2003,0,1": "crate" },
      "options": { "skipPlaced": true, "skipBags": true, "skipDevices": true }
    }
  }
}
```

- **Editing by hand** is supported. Save the file, then **Reload zones from file** in the menu (admins) or the reload
  admin command. A player edit that arrives after your hand edit but before the reload loads your file first and applies
  on top: both survive.
- **A mistake never costs you the zones.** A file with a syntax error or a rule violation (a trailing comma, a wrong
  type) is refused with the file, line, column and message in the log. On reload the last good state stays in use. At
  server start the mod loads `computa_zones.bak.json` (the previous good copy) if it is valid, refuses edits ("read-only
  until fixed") and never overwrites the broken file.
- A reload is refused while a sort or fetch is running; try again when it has finished.
- Every key is listed in [docs/config-reference.md](docs/config-reference.md).

## Admin commands

Admins drive the mod through a file, so it works from a shell or a script with no in-game access. Write
`computa_cmd.json` in `Zomboid/Lua`; the server reads it, acts, and writes the result to `computa_report.json`.

```json
{
  "id": "list-1",
  "expires": 1800000000,
  "action": "zonesedit",
  "edits": []
}
```

| Key | Meaning |
|---|---|
| `id` | A unique id for this command; it is repeated in the report and the log line |
| `expires` | Unix seconds; a command past its time is dropped (logged as expired) |
| `action` | `zonesedit` (apply edits, or list), `dump` (write the base's containers and layout to the report) or `reload` (reload the zones file) |
| `house` | The safehouse id `x,y,w,h`; `zonesedit` without it lists every safehouse |
| `edits` | Edits in exactly the shape the in-game menu sends: `op` is one of `assign`, `unassign`, `keep`, `unkeep`, `zoneNew`, `zoneRename`, `zoneDelete`, `zoneRule`, `zoneItem`, `zoneMove`, `setAs`, with `key`, `zone`, `name`, `preset`, `cats`, `items`, `item`, `on`, `dir`, `catchall` as the op needs |
| `options` | `skipPlaced`, `skipBags`, `skipDevices` |

The report lists, per edit, `ok` and the zone or the error, then the zones with their container counts (or, for a
listing, every safehouse with zone and container counts). Each command leaves a `[Computa] admin:` line. Edits per
command are limited (`limits.adminMaxEdits`). Keys are in [docs/config-reference.md](docs/config-reference.md).

## Logging

Every problem leaves one server log line starting `[Computa]`, saying what failed, where, and what happens instead.
Lines carry usernames and coordinates only. The area after the prefix says what part spoke; `WARN` and `ERROR` come
before it.

| Line | Meaning |
|---|---|
| `[Computa] config: loaded defaults+override version 1 (presets 41, pins 2, classify steps 60, sortMode walk)` | The configuration in use at start or reload |
| `[Computa] config: no computa_config.json, using the defaults` | No override file; normal |
| `[Computa] ERROR config: computa_config.json: limits.maxZones: expected integer 1..1000 (got "many"); using the defaults alone` | The override broke a rule; the path and rule are named; defaults used |
| `[Computa] WARN config: computa_config.json: itemsPin["MyGunMod.X"]: no such item type (pin skipped)` | A pin pointed at nothing; skipped, the rest applies |
| `[Computa] zones: loaded computa_zones.json (start) version 1: safehouses 1, zones 12, containers 40, ...` | The zones file in use; the reason is `start`, `reload` or `edit-after-hand-edit` |
| `[Computa] ERROR zones: computa_zones.json: JSON parse error at line 7, column 3 ...; keeping the last good state, file left untouched` | A hand edit was refused; nothing was overwritten |
| `[Computa] WARN zones: edits are refused until computa_zones.json is fixed and reloaded` | The zones are read-only until the file is repaired |
| `[Computa] edit: <user> in <house>: <op> zone=<id> key=<key> ok` or `refused: <reason>` | A zone edit by a player |
| `[Computa] sort: start by <user> in <house>: scope <scope>, mode <timed or walk>, <n> items to move` | A sort began |
| `[Computa] sort: <user>: <type> from <source> to <key> failed: <reason>` | One move failed; the item stays where it was |
| `[Computa] sort: end by <user> in <house>: moved n, failed n, stayed n, catch-all n, missing containers: ...` | The result of a sort |
| `[Computa] fetch: ...` | The same three lines for computer fetches |
| `[Computa] walk: <user> step i/n refused: <type> at <x,y,z>: <reason>` | A walk step was skipped: `path blocked`, `container gone`, `no room`, `interrupted` or `not found` |
| `[Computa] admin: <id> <action>: ok` or `refused: <reason>` or `expired` | An admin command and its outcome |
| `[Computa] debug <area>: ...` | Only with the Debug log sandbox option on |

## FAQ

**Why did my item go to the catch-all?** The zone it belongs to is full (or none of its containers could take it), so
the sort sent it on to the catch-all zone instead of leaving it on the floor. Free some room in that zone, add a
container to it, or raise its priority over a zone that takes the same items. The `sort: end` line counts them as
`catch-all`.

**Why was an item not moved at all?** It is on the never-move list (journals, spice racks and anything you added), it
is worn or favourited, it is a bag with contents, it sits in a container marked Keep out of sorting, or no zone and no
catch-all accepts it. The `sort: end` line counts it under `stayed`.

**Zones are in a different order in the menu and the panel.** On purpose: menus list zones A to Z by name; the panel
shows priority order.

**My zones menu says read-only.** The zones file has an error. Read the `[Computa] ERROR zones:` line, fix the file,
then reload.

**A mod's guns and ammo land in a general zone.** Give them a home with `presetsAdd`, `classifyFirst` or `itemsPin`
in `computa_config.json` (see [docs/example-override.json](docs/example-override.json)). Presets you add show up in
the zone panel's preset list; to also add them to the "New zone by type" menu, replace `presetMenu` in the override.

**How do I turn it off without a restart?** Create `computa_off` in `Zomboid/Lua`.

**Can I use it in single player?** Yes: **Make this building my base** first.

## Changelog

### 1.0.0

- First release: storage zones with presets, categories and item lists; Sort this box, Sort items here and Organize
  base; timed or walk sorting as a server setting; the base computer; JSON configuration (shipped defaults plus a
  server override); zones kept in a JSON file with checksum, backup and reload; file-driven admin commands and report;
  `[Computa]` logging; single player bases.
- Base supplies: supply zones and Gather / Return buttons in the crafting and building windows.
- The container's zone menu also opens from its button in the loot window.
- Empty overflow: sends what lies in the catch-all zones back to its own zone once there is room, from anywhere in the base.
- Planning a sort, reading the computer's list and the dump run in small steps, so a big base no longer stops the server.

## Tests

`GAME=<game install> sudo -E bash tests/run.sh [suite...]` runs the Lua 5.1 suites in Docker (no argument runs every `tests/test_*.lua`).
`docs/config-reference.md` is generated: after changing a schema, run
`lua5.1 tools/gen_config_ref.lua > docs/config-reference.md` with `COMPUTA_MOD=Contents/mods/Computa`
(the test container does it at `/mod`), and `test_docs` fails while the committed file is stale.

MIT licence, see `LICENSE`.
