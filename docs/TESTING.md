# PocketBIS: testing

## Offline (done on every change)

```
cd tests
npm install
npm run all
```

- `static_check.js`: checks the TOC and load order and that every file parses as Lua 5.1. It
  lists every global read or written and allows only the ones in `api_usage.json`. It also
  forbids protected calls, `print` and references to other Pocket addons. When
  `tests/reference/forever_ref.json` exists, it checks every API, event, frame and template
  against Forever build 70959.
- `run.js`: 113 tests in a mock Forever client (fengari). They cover the schema, detection, spec,
  UI, hooks, combat, events, persistence, commands and verification runs that must always end
  (`test_verify_stall.lua`: step errors, dead timers, items that never load, stop, stall).
- `mutate.js`: makes 36 deliberate regressions. Each one must make the tests fail.

The mock client cannot prove in-game behavior. Everything below still has to be tested in game.

## In game (not done yet)

Setup: install as described in the README, then type `/console scriptErrors 1`.

1. **Login:** no Lua error, no chat message from PocketBIS. In the AddOns list it is not out of date.
2. `/pbis status`: copy the whole output. Check: interface 16001, "Missing APIs: none",
   "slot buttons hooked 20/20", database valid, coverage 0 of 11934.
3. Press **C**: the panel appears to the right of the character window. Close the window and the
   panel closes too. Switch to the Reputation tab and the panel hides with the paper doll.
4. Hover over each slot (Head … Ammo): a gold frame highlights it, and the panel shows the slot
   name and your equipped item (icon, quality-colored name, item level). Hover the icon to see
   the normal tooltip.
5. The recommendation area says "No verified recommendation yet / This is missing data, not a
   recommendation." The slot list says "no data". This is expected in M1.
6. **Alt+click** a slot: it is pinned ("(pinned)") and stays selected when the mouse leaves.
   Clicking a slot in the panel's list does the same.
7. **Click safety (most important):** left-click a slot to pick up the item and put it back.
   Right-click a usable trinket. Shift-click an item to link it. All of these should work
   normally, with **no "Interface action failed because of an AddOn"** message. Repeat the
   trinket right-click **in combat**.
8. Spec: the player line shows class, level, bracket and faction. Click a spec button and the
   line updates. Click **Auto** to see which spec the client reports, or "no spec". `/reload`
   keeps your manual spec.
9. Drag the panel (unlocked): it moves. Click **Lock** and dragging stops. `/reload`: the panel
   keeps its position. `/pbis reset` puts it back beside the window.
10. Click the **X** while the character window is open: the panel closes and stays closed. Close
    and reopen the window and the panel comes back.
11. Change gear: the panel updates. Level up, if you can: the bracket changes.
12. Open the character window in combat: the panel still works, with no errors.

### Verification pipeline (M2)

13. `/pbis status`: the "Verification:" line shows the queue and "missing APIs: none".
14. `/pbis verify`: a start line, then a summary. No Lua error, no "Interface action failed",
    and no extra chat lines. Try it once in combat: it should wait until combat ends.
15. Shift-click any item into `/pbis verify ` and press Enter. One line describes it (name, slot,
    required level). Compare it with the item's tooltip.
16. `/pbis resolve`: it runs for a few minutes, then reports how many curated names it found.
    Watch for lag or disconnects and report them (the request rate is in `Data/Collector.lua`).
17. `/reload`, then send the file `_forever_WTFAccount<ACCOUNT>SavedVariablesPocketBIS.lua`
    (or run `node tools/pbis-data.js ingest <path>` yourself).
18. While `/pbis verify` or `/pbis resolve` runs, `/pbis verify progress` (or `/pbis status`) shows
    the phase and counts, "paused: in combat" during combat, and "stalled" if the run stopped
    stepping. `/pbis verify stop` ends any run at once and keeps the items collected so far.
    A run ends on its own: verify within about 5 minutes of work, a resolve scan within about
    15 minutes (it then reports the ID ranges left to check). If a run reports "stopped by an
    error", copy the "Last error" line from `/pbis status`.

Report each step as PASS or FAIL, and include the `/pbis status` output for any failure.
