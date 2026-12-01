# PocketBIS roadmap

M1 is implemented. **M2–M6 are plans only.** Each one starts only when explicitly authorized.

## M1: Foundation (done, pending in-game test)
TOC, SavedVariables, `/pbis`, a movable and lockable panel, character window integration,
slot hover/pin highlighting, class/level/faction detection, manual spec, equipped item display,
gear database schema and validator, diagnostics, offline tests.

## M2: Verified source data for all classes and specs (in progress)
**Done:** the verification and import pipeline (`docs/DATA_PIPELINE.md`), `/pbis verify`,
`/pbis resolve` and `/pbis find`, per-class data files, coverage reports, and the TimeSaver request
draft. The first researched cell set is Horde Shadow Priest 31-35 (16 picks waiting for client item
IDs). Next: an in-game resolve/verify pass, then the other brackets and specs.

- Decide the data sources first. Ask TimeSaver for permission, or use sources whose terms allow
  reuse. Record each one in `sources` with its license and retrieval date.
- Build an offline import script under `tools/` (not loaded by the game). It converts source
  data into `GearDatabase.lua`, never writes an item ID it cannot trace to a source, and runs
  the validator.
- Check item IDs against the Forever client: run `C_Item.GetItemInfo` in game, or check the
  Forever item database. Ship a coverage report per class and spec.
- Split the data per class (`Data/Gear/<CLASS>.lua`) to keep files small.

## M3: Full equipped-versus-BIS comparison
- A per-slot status overlay on the character slots (BIS / listed / no data).
- Comparisons stick to facts: item level, required level, and whether the equipped item is the
  recommendation or one of its alternatives. No made-up "upgrade" scores.
- A summary line ("9 of 17 slots match your bracket's list").

## M4: Acquisition details and alternatives
- Richer source display: boss, zone, quest giver, vendor cost, profession skill.
- Alternatives list and the next bracket's upgrade, each with its own source.
- Shift-click to link items in chat (`HandleModifiedItemClick`, verify first).

## M5: Settings and level-bracket previews
- A settings panel (verify Forever's `Settings` API first; it is not in the build-69893 capture).
- Bracket preview: browse other brackets and specs without changing your character.
- Scale, opacity, open-with-character, hover preview on/off.

## M6: In-game testing, validation and packaging
- Run `docs/TESTING.md` on the live client, fix the findings, and confirm there is no taint.
- Build a release zip with only the `.toc`, `Core`, `Data` and `UI`. Versioning and changelog.
- GitHub release only when authorized.
