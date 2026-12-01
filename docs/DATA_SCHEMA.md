# PocketBIS gear database (schema version 1)

The database is `Data/GearDatabase.lua` (`ns.GearDatabase`: versions and sources) plus
`Data/Gear/<CLASS>.lua` (entries). All of these are **generated** by `tools/pbis-data.js build`
from `research/curated/`; see `DATA_PIPELINE.md`. `Data/Schema.lua` validates it
at load time, in `/pbis validate` and in the offline tests. If validation fails, **nothing**
from the database is shown.

## Matrix

- 9 classes: WARRIOR, PALADIN, HUNTER, ROGUE, PRIEST, SHAMAN, MAGE, WARLOCK, DRUID
- 27 specs, 3 talent trees per class (keys in `Data/Constants.lua`, e.g. `PRIEST.shadow`)
- Factions: `Alliance`, `Horde`, or `Both` for items either faction can get. A slot may not be
  defined in both `Both` and a single faction.
- 13 level brackets: `01-05`, `06-10`, …, `51-55`, `56-59`, `60`
- 17 tracked slots: Head, Neck, Shoulder, Back, Chest, Wrist, Hands, Waist, Legs, Feet,
  Finger0, Finger1, Trinket0, Trinket1, MainHand, SecondaryHand, Ranged. Shirt, Tabard and
  Ammo are shown but never recommended.

Full coverage is 27 × 2 × 13 × 17 = **11,934 cells**. M1 ships 0.

## Format

```lua
ns.GearDatabase = {
  schemaVersion = 1,
  dataVersion = "2026.11.19-empty",
  sources = {
    [sourceRef] = { name = "...", license = "<the permission we have to use it>",
                    retrieved = "YYYY-MM-DD", url = "...", notes = "..." },
  },
  entries = {
    PRIEST = { shadow = { Horde = { ["21-25"] = {
      Head = {
        itemID = 12345,            -- positive integer, verified in game or on a database site
        name = "Item Name",
        source = { type = "dungeon", instance = "...", boss = "...", zone = "..." },
        sourceRef = "<key in sources>",
        verified = "YYYY-MM-DD",
        note = "optional",
        alternatives = { { itemID = ..., name = ..., source = {...}, sourceRef = "optional" } },
      },
    } } } },
  },
}
```

Source types and their fields (required **bold**):

| type | fields |
|---|---|
| dungeon / raid | **instance**, boss, zone, dropRate (0–100) |
| quest | **questName**, questID, zone, faction, npc |
| vendor | **npc**, npcID, zone, cost, faction |
| crafted | **profession**, skill, recipeItemID |
| drop | **npc**, npcID, zone, dropRate |
| world | **description**, zone |

Unknown fields are errors, so typos are caught.

## Data rules

1. **Never invent item IDs or sources.** Every entry must trace back to a `sources` record.
   Each record states its license or permission and when it was retrieved.
2. Missing data is never filled with a guess. Lookups return `missing`, and the UI says so.
3. **TimeSaver (timesaver.gg).** Checked on 2026-11-19. Its Terms of Service (§8) say all content
   is owned by Firenova OU or its content providers and grant no license to reuse it. No API or
   data export is offered. robots.txt allows crawling, but that is not a license. **TimeSaver
   content must not be bulk imported or redistributed without written permission.** It may be
   used as a manual cross-reference only. Ask before relying on it for anything more.
4. Picks are PocketBIS's own (each curated file states its ranking `method`). Facts are
   cross-checked one at a time against sites whose terms allow it (`research/sources.json`: wowsrc.com,
   wowforevertalents.com) and checked on the client. A licensing request to TimeSaver is drafted in
   `docs/licensing/TimeSaver-request.md`.
