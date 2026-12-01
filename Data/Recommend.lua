-- PocketBIS: recommendation lookup. Distinguishes real recommendations from
-- every kind of missing data, so the UI never shows a guess as a recommendation.
local _, ns = ...

local Recommend = {}
ns.Recommend = Recommend

-- Status values returned in result.status:
--   ok          a validated recommendation exists (result.rec)
--   missing     the database has no entry for this slot/bracket yet
--   untracked   slot is not part of BIS recommendations (shirt, tabard, ammo)
--   no-class / no-spec / no-faction / no-bracket   player context incomplete
--   invalid-db  the database failed validation; nothing from it is shown
Recommend.MESSAGES = {
  missing = "No verified recommendation yet",
  untracked = "Not tracked by PocketBIS",
  ["no-class"] = "Class not detected",
  ["no-spec"] = "Choose a specialization",
  ["no-faction"] = "Faction not detected",
  ["no-bracket"] = "Level not detected",
  ["invalid-db"] = "Gear database failed validation (/pbis validate)",
}

local function dig(t, ...)
  for i = 1, select("#", ...) do
    if type(t) ~= "table" then return nil end
    t = t[select(i, ...)]
  end
  return t
end

function Recommend.Lookup(db, classToken, specKey, faction, bracketID, slotKey)
  local slot = ns.C.SLOT_BY_KEY[slotKey]
  if slot and not slot.tracked then return { status = "untracked" } end
  if not classToken or not ns.C.CLASS_BY_TOKEN[classToken] then return { status = "no-class" } end
  if not specKey then return { status = "no-spec" } end
  if not faction then return { status = "no-faction" } end
  if not bracketID then return { status = "no-bracket" } end
  local base = dig(db, "entries", classToken, specKey)
  local rec = dig(base, faction, bracketID, slotKey)
  local factionKey = faction
  if rec == nil then
    rec = dig(base, "Both", bracketID, slotKey)
    factionKey = "Both"
  end
  if type(rec) ~= "table" then return { status = "missing" } end
  return { status = "ok", rec = rec, factionKey = factionKey,
           sourceInfo = dig(db, "sources", rec.sourceRef) }
end

-- Validates the shipped database once and caches the verdict.
function Recommend.ActivateDatabase(db)
  local ok, errors, stats = ns.Schema.Validate(db)
  Recommend.db = db
  Recommend.valid = ok
  Recommend.errors = errors
  Recommend.stats = stats
  if not ok then ns.RecordError("database", (#errors) .. " validation error(s); first: " .. tostring(errors[1])) end
  return ok
end

-- Lookup for the current player, optionally at a different bracket (previews, M5).
function Recommend.ForSlot(slotKey, bracketID)
  local slot = ns.C.SLOT_BY_KEY[slotKey]
  if slot and not slot.tracked then return { status = "untracked" } end
  if not Recommend.valid then return { status = "invalid-db" } end
  local s = ns.Player.state
  return Recommend.Lookup(Recommend.db, s.classToken, s.specKey, s.faction,
    bracketID or (s.bracket and s.bracket.id), slotKey)
end

function Recommend.Message(result)
  return Recommend.MESSAGES[result.status] or result.status
end

-- One-line acquisition text for a source table.
function Recommend.SourceText(src)
  if type(src) ~= "table" then return "Source unknown" end
  local label = ns.C.SOURCE_LABEL[src.type] or tostring(src.type)
  local t = src.type
  local main
  if t == "dungeon" or t == "raid" then
    main = src.instance .. (src.boss and (" - " .. src.boss) or "")
  elseif t == "quest" then
    main = src.questName
  elseif t == "vendor" or t == "drop" then
    main = src.npc
  elseif t == "crafted" then
    main = src.profession .. (src.skill and (" (" .. src.skill .. ")") or "")
  else
    main = src.description
  end
  local zone = src.zone and (", " .. src.zone) or ""
  return label .. ": " .. tostring(main) .. zone
end
