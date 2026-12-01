-- Gear database schema and lookup.
local function boot() local c, ns = Mock.Boot({}); return ns end

local function errorsFor(mutate)
  local ns = boot()
  local db = Fixture.ValidDB()
  mutate(db)
  local valid, errors = ns.Schema.Validate(db)
  return valid, errors
end

local HEAD = function(db) return db.entries.PRIEST.shadow.Horde["21-25"].Head end

test("shipped database is valid, versioned and contains no recommendations", function()
  local ns = boot()
  local valid, errors, stats = ns.Schema.Validate(ns.GearDatabase)
  ok(valid, table.concat(errors, "; "))
  eq(ns.GearDatabase.schemaVersion, 1)
  eq(stats.recommendations, 0, "M1 must not ship item data")
  ok(ns.Recommend.valid)
end)

test("definitions cover 9 classes, 27 unique specs, 2 factions, 13 brackets, 17 tracked slots", function()
  local ns = boot()
  eq(#ns.C.CLASSES, 9)
  local pairsSeen, n = {}, 0
  for _, class in ipairs(ns.C.CLASSES) do
    eq(#class.specs, 3, class.token)
    for _, spec in ipairs(class.specs) do
      local k = class.token .. "/" .. spec.key
      no(pairsSeen[k], "duplicate " .. k)
      pairsSeen[k] = true
      n = n + 1
    end
  end
  eq(n, 27)
  eq(#ns.C.FACTIONS, 2)
  eq(#ns.C.BRACKETS, 13)
  eq(#ns.C.TRACKED_SLOTS, 17)
  local filled, total = ns.Schema.Coverage(ns.GearDatabase)
  eq(filled, 0)
  eq(total, 27 * 2 * 13 * 17)
end)

test("brackets are contiguous from 1 to 60 without overlap", function()
  local ns = boot()
  local expect = 1
  for _, b in ipairs(ns.C.BRACKETS) do
    eq(b.min, expect, b.id)
    ok(b.max >= b.min, b.id)
    expect = b.max + 1
  end
  eq(expect, 61)
  eq(ns.C.BracketForLevel(1).id, "01-05")
  eq(ns.C.BracketForLevel(5).id, "01-05")
  eq(ns.C.BracketForLevel(6).id, "06-10")
  eq(ns.C.BracketForLevel(59).id, "56-59")
  eq(ns.C.BracketForLevel(60).id, "60")
  eq(ns.C.BracketForLevel(70).id, "60", "above cap uses the last bracket")
  eq(ns.C.BracketForLevel(0), nil)
  eq(ns.C.BracketForLevel(nil), nil)
end)

test("valid fixture passes and is counted", function()
  local ns = boot()
  local valid, errors, stats = ns.Schema.Validate(Fixture.ValidDB())
  ok(valid, table.concat(errors, "; "))
  eq(stats.recommendations, 3)
  eq(stats.alternatives, 1)
  local filled = ns.Schema.Coverage(Fixture.ValidDB())
  eq(filled, 3 + 1, "Both entry counts for Alliance too")
end)

local invalidCases = {
  { "schema version mismatch", function(db) db.schemaVersion = 2 end, "schemaVersion" },
  { "unknown top-level field", function(db) db.extra = 1 end, "unknown top-level field" },
  { "unknown class", function(db) db.entries.MONK = {} end, "entries.MONK: unknown class token" },
  { "unknown spec", function(db) db.entries.PRIEST.frost = {} end, "unknown specialization" },
  { "bad faction", function(db) db.entries.PRIEST.shadow.Neutral = {} end, "faction must be" },
  { "bad bracket", function(db) db.entries.PRIEST.shadow.Horde["20-25"] = {} end, "unknown level bracket" },
  { "unknown slot", function(db) db.entries.PRIEST.shadow.Horde["21-25"].Hat = HEAD(db) end, "unknown slot" },
  { "untracked slot", function(db) db.entries.PRIEST.shadow.Horde["21-25"].Tabard = HEAD(db) end, "not tracked" },
  { "zero item ID", function(db) HEAD(db).itemID = 0 end, "itemID" },
  { "fractional item ID", function(db) HEAD(db).itemID = 1.5 end, "itemID" },
  { "string item ID", function(db) HEAD(db).itemID = "900001" end, "itemID" },
  { "empty name", function(db) HEAD(db).name = "  " end, ".name" },
  { "no source", function(db) HEAD(db).source = nil end, "source must be a table" },
  { "unknown source type", function(db) HEAD(db).source = { type = "guess" } end, "unknown source type" },
  { "missing required source field", function(db) HEAD(db).source = { type = "quest" } end, "questName" },
  { "field not allowed for source type", function(db) HEAD(db).source.questName = "x" end, "not allowed" },
  { "bad drop rate", function(db) HEAD(db).source.dropRate = 150 end, "dropRate" },
  { "unknown sourceRef", function(db) HEAD(db).sourceRef = "timesaver" end, "unknown source reference" },
  { "missing verified date", function(db) HEAD(db).verified = "yesterday" end, "verified" },
  { "unknown item field", function(db) HEAD(db).bis = true end, "unknown field" },
  { "alternative repeats item", function(db) HEAD(db).alternatives[1].itemID = 900001 end, "repeats" },
  { "alternatives not a list", function(db) HEAD(db).alternatives = { first = HEAD(db).alternatives[1] } end, "list" },
  { "source without license", function(db) db.sources.fixture.license = nil end, "license" },
  { "duplicate faction and Both", function(db)
      db.entries.PRIEST.shadow.Horde["21-25"].Neck = db.entries.PRIEST.shadow.Both["21-25"].Neck end, "both Horde and Both" },
}
for _, case in ipairs(invalidCases) do
  test("rejects: " .. case[1], function()
    local valid, errors = errorsFor(case[2])
    no(valid)
    anyContains(errors, case[3])
  end)
end

test("validator never throws on garbage input", function()
  local ns = boot()
  for _, v in ipairs({ 1, "x", true, {}, { schemaVersion = 1 }, { schemaVersion = 1, entries = 5, sources = 3 },
      { schemaVersion = 1, dataVersion = "x", sources = {}, entries = { PRIEST = { shadow = { Horde = { ["21-25"] = { Head = 7 } } } } } } }) do
    local valid = ns.Schema.Validate(v)
    no(valid)
  end
  no(ns.Schema.Validate(nil))
end)

test("lookup separates recommendations from every kind of missing data", function()
  local ns = boot()
  local db = Fixture.ValidDB()
  local L = ns.Recommend.Lookup
  local r = L(db, "PRIEST", "shadow", "Horde", "21-25", "Head")
  eq(r.status, "ok"); eq(r.rec.itemID, 900001); eq(r.factionKey, "Horde"); eq(r.sourceInfo.name, "Test fixture")
  eq(L(db, "PRIEST", "shadow", "Alliance", "21-25", "Head").status, "missing", "Horde item not offered to Alliance")
  local both = L(db, "PRIEST", "shadow", "Alliance", "21-25", "Neck")
  eq(both.status, "ok"); eq(both.factionKey, "Both")
  eq(L(db, "PRIEST", "shadow", "Horde", "26-30", "Head").status, "missing")
  eq(L(db, "PRIEST", "holy", "Horde", "21-25", "Head").status, "missing")
  eq(L(db, "PRIEST", nil, "Horde", "21-25", "Head").status, "no-spec")
  eq(L(db, nil, "shadow", "Horde", "21-25", "Head").status, "no-class")
  eq(L(db, "PRIEST", "shadow", nil, "21-25", "Head").status, "no-faction")
  eq(L(db, "PRIEST", "shadow", "Horde", nil, "Head").status, "no-bracket")
  eq(L(db, "PRIEST", "shadow", "Horde", "21-25", "Tabard").status, "untracked")
end)

test("an invalid database is never shown", function()
  local client, ns = Mock.Boot({ class = "PRIEST" })
  local db = Fixture.ValidDB()
  db.entries.PRIEST.shadow.Horde["21-25"].Head.itemID = -5
  ns.GearDatabase = db
  no(ns.Recommend.ActivateDatabase(db))
  ns.Player.SetSpec("shadow")
  eq(ns.Recommend.ForSlot("Chest").status, "invalid-db", "even valid-looking entries are hidden")
  anyContains(ns.diag.errors, "validation error")
end)

test("source text formats every source type", function()
  local ns = boot()
  local T = ns.Recommend.SourceText
  eq(T({ type = "dungeon", instance = "A", boss = "B", zone = "Z" }), "Dungeon: A - B, Z")
  eq(T({ type = "quest", questName = "Q" }), "Quest: Q")
  eq(T({ type = "vendor", npc = "V", zone = "Z" }), "Vendor: V, Z")
  eq(T({ type = "crafted", profession = "Tailoring", skill = 90 }), "Crafted: Tailoring (90)")
  eq(T({ type = "drop", npc = "M" }), "Drop: M")
  eq(T({ type = "world", description = "D" }), "World: D")
  eq(T({ type = "raid", instance = "R" }), "Raid: R")
  eq(T(nil), "Source unknown")
end)
