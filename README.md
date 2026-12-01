# PocketBIS

Best-in-slot **leveling** gear assistant for **World of Warcraft: Forever**. It opens a panel
beside your character window (C). Hover over or Alt+click an equipment slot to see what you
have equipped and the recommended item for your class, spec, faction and level bracket, plus
where to get it.

> **Status: M1 (foundation).** Everything works end to end, but the gear database ships
> **empty on purpose**: no item has been verified yet. Every slot says *"No verified
> recommendation yet — this is missing data, not a recommendation."* Real data comes in M2.
> **No PocketBIS code has run inside the game client yet** (see `docs/TESTING.md`).

PocketBIS is standalone. It does not need, read or change any other addon, Pocket addons included.

## Features (M1)

- The panel opens and closes with the character window. It sits beside the window by default,
  or anywhere you drag it. You can lock it.
- Hover over a slot on the character window or in the panel's slot list to preview it. A gold
  frame highlights that slot. **Alt+click** a character slot, or click a slot in the panel, to pin it.
  Normal left and right clicks still pick up and use items as usual.
- Class, level, faction and level bracket are detected automatically.
- Choose your spec with the panel's three spec buttons or `/pbis spec <name>`. This is saved per
  character. **Auto** uses the talent tree the client reports, if it reports one.
- The panel shows your equipped item's icon, name (in its quality color), item level and full
  tooltip on hover.
- The recommendation area shows the item, its source (dungeon/boss, quest, vendor, crafted,
  drop) and where the data came from. It also says when the equipped item is already the recommended one.
- The gear database is versioned and checked against a schema when the addon loads. If the data
  fails that check, none of it is shown.
- Diagnostics: `/pbis status` and `/pbis validate`.

## Commands

| Command | Effect |
|---|---|
| `/pbis` | show / hide the panel |
| `/pbis spec <name>` / `/pbis spec auto` | choose your spec / use the client's spec |
| `/pbis lock` / `/pbis unlock` | lock or unlock the panel position (also the Lock button) |
| `/pbis reset` | put the panel back beside the character window |
| `/pbis auto on\|off` | open the panel together with the character window |
| `/pbis status` | version, detection, database, hooks, missing APIs, recent errors |
| `/pbis validate` | validate the gear database and list errors |
| `/pbis debug` | toggle debug messages |
| `/pbis verify [id or link]` | check queued (or given) items on this client; saved for the data tools |
| `/pbis resolve` | find client item IDs for curated items that have none yet |
| `/pbis find <name>` | item ID of an item the client has already seen |

PocketBIS writes to chat only when you type a command. If the database is invalid, it shows one notice at login.

## Install (manual, for testing)

1. Close the game.
2. Copy the folder to
   `C:\Program Files (x86)\World of Warcraft\_forever_\Interface\AddOns\PocketBIS\`.
   The game only needs `PocketBIS.toc` and the `Core`, `Data` and `UI` folders. Leave out
   `tests`, `tools`, `research`, `docs` and `.git`.
3. Start the game. The AddOns list should show PocketBIS as enabled and not out of date
   (interface 16001).
4. Follow `docs/TESTING.md`.

## Development

```
cd tests
npm install          # fengari (Lua VM) + luaparse (Lua 5.1 parser), dev only
npm run all          # static check, Lua tests, tool tests, mutation check
```

`tests/tools/build_reference.js` builds `tests/reference/forever_ref.json` from Forever's
Blizzard UI source (Gethe/wow-ui-source, `forever` branch) and the forever-addon-kit API
capture. This file is gitignored because it is third-party data. When it is present,
`static_check.js` checks every API, event, frame and template against it.

## Gear data

Gear data is curated in `research/curated/`, either researched by PocketBIS or imported from
a permitted provider with `node tools/pbis-data.js import`. It is checked on the client with
`/pbis verify` and generated into `Data/` by `node tools/pbis-data.js build`. Each
recommendation names who picked it. See `docs/DATA_PIPELINE.md`.
The current status is in `research/reports/STATUS.md`.

## Docs

- `docs/API_NOTES.md`: every client API used, with evidence of where it was verified
- `docs/DATA_SCHEMA.md`: the gear database format and data rules
- `docs/ROADMAP.md`: M2–M6 plan
- `docs/TESTING.md`: in-game test checklist
- `docs/DATA_PIPELINE.md`: how recommendations are researched, verified and imported
- `docs/licensing/TimeSaver-request.md`: draft permission request (not sent)
