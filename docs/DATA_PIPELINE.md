# PocketBIS data pipeline (M2)

How a recommendation goes from research to the panel. The game only ever shows items that
passed **every** check on facts read from the WoW: Forever client.

## Hybrid model: who picks, and who confirms

PocketBIS separates two questions:

- **Who chose the pick?** That is a *provider* (`providers` in `research/sources.json`):
  - `own`: PocketBIS's own research (the default for every curated item).
  - `contributor`: an independent curator who agreed to a license (`license` plus an `agreed` date).
  - `licensed`: a third party such as TimeSaver, usable only under a written `grant`
    (`date`, `from`, `scope`, `redistribute: true`, `attribution`). TimeSaver is listed with
    `grant: null`, so importing it is refused today.
- **Are the facts true?** That is decided by the client (`/pbis verify`) and by citations to
  *sites* whose `use` is `"cite"`. Whoever picked an item, it has to pass the same checks.

Every curated item may carry `"provider": "<key>"`. The game credits that provider by name in
the panel ("Data: TimeSaver, checked …"), and `Data/GearDatabase.lua` gets one `sources`
record per provider, with the grant's scope and attribution as its license text. If a grant is
revoked (`grant.revoked: "YYYY-MM-DD"`) or stops allowing redistribution, `build` fails until
that provider's items are removed. A licensed provider's own pages can be cited only on the
items it supplied, never on PocketBIS's own picks.

```
provider file (CSV/JSON)  ──  node tools/pbis-data.js import <file> --provider <key>
        │                      (refused unless the provider is allowed; never overwrites a pick
        ▼                       without --replace; rejects the whole file on any bad row)
research/curated/<CLASS>.<spec>.json   ← people: picks, alternatives, sources, citations, rationale
        │  node tools/pbis-data.js build
        ▼
Data/VerifyQueue.lua   ← item IDs to check, plus names that still need an ID
        │  in game: /pbis resolve   (curated name → client item ID)
        │           /pbis verify    (client facts for every queued ID)
        │           /reload         (the client writes SavedVariables)
        ▼
WTF/.../SavedVariables/PocketBIS.lua
        │  node tools/pbis-data.js ingest <that file>
        ▼
research/evidence/forever.json   ← client facts per item and observer (class-faction)
        │  node tools/pbis-data.js apply-ids   (only names that match exactly one ID)
        │  node tools/pbis-data.js build
        ▼
Data/GearDatabase.lua + Data/Gear/<CLASS>.lua   ← verified recommendations only
research/reports/STATUS.md + status.json        ← coverage, failures, open research
```

Data files are separate from the UI. A data update replaces `Data/GearDatabase.lua`,
`Data/Gear/*.lua` and `Data/VerifyQueue.lua` and nothing else. The panel reads the database
at runtime.

## The checks (Data/Verify.lua, shared by the game and the tool)

| check | passes when | source of truth |
|---|---|---|
| itemID | the client says the item exists and its data loaded | `C_Item.DoesItemExistByID`, `C_Item.GetItemInfo` |
| name | the client's name equals the curated name exactly | `GetItemInfo` |
| slot | the client's `itemEquipLoc` fits the slot (a two-hand weapon goes in main hand; a one-hand weapon in the off hand is a warning, since it needs dual wield) | `GetItemInfo` |
| level | the required level is at most the bracket's top level (warns if it's above the bracket's bottom level) | `GetItemInfo` `itemMinLevel`, or the tooltip "Requires Level" line |
| class | the facts come **from a character of that class**, the tooltip has no red (unmet) armor or weapon requirement, and any "Classes:" line includes the class | `C_TooltipInfo.GetItemByID` lines and colors |
| faction | the facts come from a character of that faction with no red "Races:" line, and the source's own faction (for quests and vendors) matches. A `Both` recommendation needs one observation per faction | tooltip + curated source |
| source | a source type with its required fields, and at least one citation with a URL and a checked date to a site allowed in `research/sources.json` | curated data |
| set (tool only) | the off hand is empty when the main hand is a two-hand weapon, and a warning is given when both rings or both trinkets are the same item | client `itemEquipLoc` |

A recommendation's status is:
- **verified**: every check passes (warnings are allowed).
- **failed**: a check failed.
- **pending**: a check is still missing evidence.

Only verified recommendations reach the game. A recommendation's `verified` date is the date
the client reported the facts, not the date of the build.

## Rules the tool enforces

- An item ID is never typed in from memory. IDs come from the client (`/pbis resolve`, a
  shift-clicked link, or `/pbis find`) or from a cited page that shows the ID. `apply-ids` only
  fills in names the client matched to **exactly one** ID. Ambiguous names are listed for a person to choose.
- Citations must name a site whose `use` is `"cite"` in `research/sources.json`. TimeSaver,
  ForeverChanges and wowf.io are `"forbidden"`, so the build fails if they're cited.
- Proprietary BIS lists are never read for picks. Picks are PocketBIS's own, following the
  `method` stated in each curated file.
- Malformed curated data, or a generated database that fails `Data/Schema.lua`, stops the
  build before anything is written.
- `build --check` fails if the generated game files are out of date. It runs in the tests.

## Curated file format

```json
{
  "class": "PRIEST", "spec": "shadow", "curator": "...", "method": "how picks are ranked",
  "brackets": { "31-35": { "Horde": {
    "Head": {
      "pick": { "name": "...", "itemID": null,
                "source": { "type": "dungeon", "instance": "...", "boss": "..." },
                "citations": [ { "site": "wowsrc", "url": "https://...", "checked": "2026-11-20", "facts": ["boss"] } ],
                "observed": "stats as the cited page showed them", "notes": "..." },
      "alternatives": [ { ...same shape... } ],
      "rationale": "why this pick, in our own words",
      "research": [ "open questions" ]
    },
    "SecondaryHand": { "none": "why nothing is recommended" }
  } } },
  "inspect": [ { "itemID": 7750, "name": "...", "bracket": "31-35", "faction": "Horde", "why": "..." } ]
}
```

`inspect` items are queued so the client reports their stats and requirements. They are never recommended.

## Importing recommendations

```
node tools/pbis-data.js import research/imports/incoming/<file>.csv --provider <key> [--dry-run] [--replace]
```

Start from `research/imports/TEMPLATE.csv`. Put received files in `research/imports/incoming/`,
which git ignores because a licensed file may not be redistributable as-is. The tool logs each
import's date, provider, file name, SHA-256 and counts in `research/imports/log.json`; it does
not store the file's contents.

| column | notes |
|---|---|
| `class`, `spec`, `faction`, `bracket`, `slot` | required. Case and spacing are ignored ("Shadow", "horde"). Slots accept keys or panel labels ("Finger0" or "Ring 1"). Brackets are as in `Data/Constants.lua` ("31-35"; "1-5" also matches "01-05") |
| `role` | `pick` (default), `alt`, or `none` (nothing should be recommended; needs `reason`) |
| `name` | required for pick/alt. Must match the client's name exactly, or the name check fails later |
| `itemID` | optional. An ID from the provider is only a claim: it passes only if the client reports that ID with that exact name. Leave it empty rather than guess, and `/pbis resolve` finds it |
| `sourceType` + fields | `dungeon`/`raid`: `instance` (+ `boss`, `zone`, `dropRate`); `quest`: `questName` (+ `questID`, `zone`, `sourceFaction`, `npc`); `vendor`: `npc` (+ `npcID`, `zone`, `cost`, `sourceFaction`); `crafted`: `profession` (+ `skill`, `recipeItemID`); `drop`: `npc` (+ `npcID`, `zone`, `dropRate`); `world`: `description` (+ `zone`). A field that doesn't apply to the type is an error |
| `site`, `url`, `checked`, `facts` | the citation. `site` defaults to the licensed provider's own site. `facts` is a `;`-separated list |
| `observed`, `notes`, `rationale` | free text, stored as in curated files |

Merge rules: an empty cell takes the pick. If the cell already has a different pick, the import
is added as an alternative and reported as a `CONFLICT` (use `--replace` to make it the pick,
which keeps the old pick as the first alternative). The same name merges: it fills a missing
item ID and adds new citations, and conflicting item IDs are reported and left unchanged. A
curated `none` is never overwritten without `--replace`. Importing the same file twice changes
nothing. Nothing is ever marked verified by an import. Only `build`, using client evidence, can do that.

## In-game commands

| command | what it does | chat output |
|---|---|---|
| `/pbis resolve [from-to ...]` | Scans client item IDs (default 1–30000 and 200000–300000), matches the curated names that have no ID, then collects facts for the matches | 1 start line, a summary when done |
| `/pbis verify` | Collects facts for every queued item ID (and says how many curated names still need an ID) | start line plus a summary of at most ~14 lines |
| `/pbis verify all` | One bounded run: resolves every curated name without an ID and collects facts for those matches and every queued ID. Use this instead of separate resolve and verify batches | 1 start line, a summary when done; `/pbis verify progress` on demand |
| `/pbis verify <id or link ...>` | Same, for specific items, and prints each item's facts | one line per item |
| `/pbis verify report` / `clear` / `stop` | Repeats the summary, deletes saved results, or cancels a run | 1 line |
| `/pbis find <name>` | Gets the item ID from the client's cache, for items it has seen this session | 1 line |

Collection pauses during combat and never calls protected functions. Results are saved in
`PocketBISDB.evidence`, which keeps the last 10 runs. Each run records the observing
character's class, faction, level, client build and date, but not the character's name.

## Workflow for one spec and bracket

1. Research candidates on permitted sites and record picks in `research/curated/`.
2. `node tools/pbis-data.js build` to regenerate the queue.
3. Install the addon, log in on a character of that class and faction (any level: no check uses
   the observer's level, so one character verifies every bracket of its class and faction), and run
   `/pbis verify all` and `/reload`.
4. `node tools/pbis-data.js ingest "<WoW>\_forever_\WTF\Account\<ACCOUNT>\SavedVariables\PocketBIS.lua"`
5. `node tools/pbis-data.js apply-ids`. Choose IDs by hand for any names listed as ambiguous.
6. `node tools/pbis-data.js build` and read `research/reports/STATUS.md`. Replace failed picks
   with their alternatives or new research, then repeat from step 2.

## Reading the status report

`research/reports/STATUS.md` (and `status.json`, for tools) answers two separate questions:

- **Item verification:** is each distinct curated item real on the client? Statuses are
  `observed`, `name-mismatch`, `not-loaded`, `not-on-client`, `not-observed` and `needs-id`.
  An item can be observed while a recommendation that uses it still fails, for example when it's
  in the wrong slot or its source has no citation.
- **Recommendation verification:** is the pick for one class/spec/faction/bracket/slot cell
  proven by every check? Counts are given by class, specialization, faction, level bracket and
  equipment slot (`coverageBy` in `status.json`).

The **Research gaps** table lists, for each class/spec/faction, the brackets that have no research
and the unfilled slots of the brackets that do. Gaps are only filled by new curated research.
The tool never fills them, and never guesses an item ID.

Forever has reported required level 0, with no "Requires Level" tooltip line, for items observed
so far. The level check gives these a warning instead of a pass. The report marks them
"not shown in tooltip".
