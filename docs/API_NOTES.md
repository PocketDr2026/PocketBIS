# PocketBIS: WoW: Forever API notes

Written 2026-11-19. **No PocketBIS code has run in the game client yet (updated 2026-11-20 for the M2 verification APIs).** "Verified" below means
the API was checked against these sources. It was not tested in game.

## Client facts

| Item | Value | Evidence |
|---|---|---|
| Installed client | `_forever_`, product `wowf`, version **1.60.1.70959** | `C:\Program Files (x86)\World of Warcraft\.build.info` |
| TOC interface | **16001** | Every addon installed in the live `_forever_\Interface\AddOns` uses 16001: Questie_Forever, RareScanner, ForeverDungeonJournal, Attune and others. The forever-addon-kit capture header also says `interface: 16001`. |
| Blizzard UI | Mainline UI with **Camelot** overrides (`[AllowLoadGameType camelot]`) | Blizzard_UIPanels_Game TOC loads `Camelot\CharacterFrame.xml` and `Camelot\PaperDollFrame.xml` |
| API style | Modern namespaced (`C_Item`, `C_SpecializationInfo`). Legacy `GetItemInfo` is **absent** | capture |

## Sources

- **DOC**: `Blizzard_APIDocumentationGenerated` from Gethe/wow-ui-source, `forever` branch, commit
  `3d8abb1`, build **1.60.1.70959** (the installed build). Parsed as text only, never executed.
- **CAP**: forever-addon-kit `data/forever_api.json`, a capture of global functions, frames and
  namespaces from build 69893.
- **SRC**: the same Forever UI source, used to check how Blizzard's own code calls an API.

`tests/static_check.js` checks every name below against these sources (65 verified).

## APIs used

| API | Purpose | Evidence |
|---|---|---|
| `UnitClass("player")` → name, classFilename, classID | class | DOC, CAP |
| `UnitLevel`, `UnitFactionGroup` (→ "Alliance"/"Horde") | level, faction | DOC, CAP |
| `UnitName`, `GetRealmName`, `UnitSex`, `GetBuildInfo`, `IsAltKeyDown`, `InCombatLockdown` | misc | CAP (InCombatLockdown also DOC) |
| `C_SpecializationInfo.GetSpecialization / GetSpecializationInfo / IsSpecSelectionEnabled` | spec suggestion | DOC; SRC `Camelot/PaperDollFrame.lua` `PaperDollFrame_SetLevel` calls them the same way |
| `GetInventorySlotInfo(name)` | slot ID | DOC, CAP; falls back to `INVSLOT_*` values from SRC |
| `GetInventoryItemID/Link/Texture/Quality("player", slot)` | equipped item | CAP |
| `C_Item.GetItemInfo / GetItemInfoInstant / GetItemIconByID / GetItemNameByID / RequestLoadItemDataByID / GetItemQualityColor` | item info | DOC, CAP |
| `C_Timer.After` | coalesced refresh | CAP |
| `issecretvalue` | treat secret values as unknown | CAP (optional, guarded) |
| `GameTooltip:SetOwner / SetInventoryItem / SetItemByID / AddLine` | tooltips | SRC (used by Forever UI) |
| Templates `BackdropTemplate`, `UIPanelButtonTemplate` | panel | SRC (`Backdrop.xml`, `SharedUIPanelTemplates.xml`) |
| Frames `CharacterFrame`, `PaperDollFrame`, `Character{Head,…,Ammo}Slot` (20 slots) | integration | SRC `Camelot/PaperDollFrame.xml`, CAP |

### Verification (`/pbis verify`, `/pbis resolve`; optional, the panel works without them)

| API | Purpose | Evidence |
|---|---|---|
| `C_Item.DoesItemExistByID`, `C_Item.IsItemDataCachedByID` | existence / cache state | DOC ItemDocumentation, CAP |
| `C_Item.GetItemInfo` returns 5 `itemMinLevel`, 9 `itemEquipLoc`, 12 `classID`, 13 `subclassID`, 14 `bindType` | requirements | DOC |
| `C_Item.GetItemStats(link)` | stats for curation | DOC, CAP |
| `C_TooltipInfo.GetItemByID(id)` → `.lines[i].leftText / leftColor` | class/race/level lines and whether the client marks them unmet (red) | DOC; SRC `Blizzard_PerksProgramElements.lua` reads the same fields |
| `date` | observation date | CAP |
| `ITEM_MIN_LEVEL`, `ITEM_CLASSES_ALLOWED`, `ITEM_RACES_ALLOWED`, `ITEM_REQ_REPUTATION`, `ITEM_REQ_SKILL` | client tooltip formats (enUS fallback) | client GlobalStrings |

Not used: the Encounter Journal. `C_EncounterJournal` and `EJ_*` exist in the API, but
wowforevertalents.com reports that Forever builds carry no Adventure Guide loot tables.

Events (all DOC): `ADDON_LOADED`, `PLAYER_LOGIN`, `PLAYER_ENTERING_WORLD`, `PLAYER_LEVEL_UP`,
`PLAYER_EQUIPMENT_CHANGED`, `PLAYER_REGEN_ENABLED`, `GET_ITEM_INFO_RECEIVED`,
`ITEM_DATA_LOAD_RESULT`, `PLAYER_TALENT_UPDATE`, `ACTIVE_TALENT_GROUP_CHANGED`,
`PLAYER_SPECIALIZATION_CHANGED`, `CHARACTER_POINTS_CHANGED`. An event the client rejects is
logged and shown in `/pbis status`. It never causes an error.

## Protected UI: what PocketBIS does and does not do

- It only adds post-hooks (`HookScript`) to `PaperDollFrame` (OnShow/OnHide) and to the slot
  buttons (OnEnter/OnLeave/OnClick). Blizzard's handlers run first and unchanged. PocketBIS
  replaces no Blizzard script, writes no Blizzard frame field and calls no protected function.
  The static check forbids `PickupInventoryItem`, `UseInventoryItem`, `EquipItemByName`,
  `hooksecurefunc` and similar calls.
- Forever's slot `OnClick` picks up the item on a left click and uses it on a right click
  (SRC `PaperDollItemSlotButton_OnClick`). PocketBIS therefore pins a slot only on **Alt+click**
  and otherwise ignores clicks.
- The slot highlight is PocketBIS's own frame, only *anchored* to the slot button.
- Hooks are installed outside combat. If you log in during combat, installation waits for
  `PLAYER_REGEN_ENABLED`. The panel is a plain frame, so it works in combat.
- Client calls go through `ns.Call`. A missing function, an error or a secret value gives `nil`
  and is recorded in diagnostics.

## GAME TEST PENDING

1. Interface 16001 loads without the "out of date" flag (strong evidence, untested for PocketBIS).
2. `HookScript("OnClick")` on paper doll slots causes no taint: no "action blocked" message
   when right-clicking a usable trinket, in or out of combat.
3. Does `C_SpecializationInfo.GetSpecialization()` return the talent tree with the most points
   on Forever, and does `IsSpecSelectionEnabled(classID)` return true? If not, Auto finds no
   spec and you must choose one manually, which is the supported path anyway.
4. Panel placement beside `CharacterFrame` when the Camelot character frame expands or collapses.
5. Highlight visibility above the slot buttons (frame strata HIGH).
6. Whether `GetInventorySlotInfo("AmmoSlot")` resolves. If not, the INVSLOT fallback is used
   and listed in `/pbis status`.
7. Does `C_Item.GetItemNameByID` answer from local data for most IDs (fast `/pbis resolve`), or
   does every name need a server request? Does the request rate cause lag or throttling?
8. Are unmet requirements shown in red (`leftColor` ≈ 1, 0.125, 0.125) in `C_TooltipInfo` data on Forever?
