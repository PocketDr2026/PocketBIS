-- Verification rules (Data/Verify.lua). Synthetic item IDs (900000+) only.

local function ns() local _, n = Mock.Boot({}); return n end

local OBS_PRIEST_HORDE = { class = "PRIEST", classLocal = "Priest", faction = "Horde", level = 33, build = "70959", date = "2026-11-21" }

local function facts(over)
  local f = {
    itemID = 900101, exists = true, loaded = true, name = "Fixture Cowl", quality = 3, itemLevel = 34,
    minLevel = 30, equipLoc = "INVTYPE_HEAD", classID = 4, subclassID = 1,
    tooltip = { { text = "Fixture Cowl", r = 1, g = 1, b = 1 }, { text = "Cloth", r = 1, g = 1, b = 1 }, { text = "Requires Level 30", r = 1, g = 1, b = 1 } },
    observer = OBS_PRIEST_HORDE,
  }
  for k, v in pairs(over or {}) do f[k] = v end
  return f
end

local function cand(over)
  local c = {
    class = "PRIEST", faction = "Horde", bracket = { id = "31-35", min = 31, max = 35 }, slot = "Head",
    itemID = 900101, name = "Fixture Cowl",
    source = { type = "dungeon", instance = "Fixture Keep", boss = "Fixture Boss" },
    citations = { { site = "wowsrc", url = "https://example.invalid/loot", checked = "2026-11-20" } },
  }
  for k, v in pairs(over or {}) do c[k] = v end
  return c
end

local function result(res, id)
  for _, c in ipairs(res.checks) do if c.id == id then return c.result, c.detail end end
  return nil
end

test("every check passes on matching client facts -> verified", function()
  local n = ns()
  local res = n.Verify.Evaluate(cand(), { facts() }, {})
  eq(res.status, "verified")
  for _, id in ipairs({ "itemID", "name", "slot", "level", "class", "faction", "source" }) do eq(result(res, id), "pass", id) end
end)

test("no item ID or no client facts stays pending, never verified", function()
  local n = ns()
  eq(n.Verify.Evaluate(cand({ itemID = nil }), {}, {}).status, "pending")
  local res = n.Verify.Evaluate(cand(), {}, {})
  eq(res.status, "pending")
  eq(result(res, "itemID"), "pending")
end)

test("item missing from the client fails", function()
  local n = ns()
  local res = n.Verify.Evaluate(cand(), { { itemID = 900101, exists = false, loaded = false, observer = OBS_PRIEST_HORDE } }, {})
  eq(res.status, "failed")
  eq(result(res, "itemID"), "fail")
end)

test("item data that never loaded stays pending", function()
  local n = ns()
  local res = n.Verify.Evaluate(cand(), { { itemID = 900101, exists = true, loaded = false, observer = OBS_PRIEST_HORDE } }, {})
  eq(res.status, "pending")
end)

test("a name that differs from the client's fails", function()
  local n = ns()
  local res = n.Verify.Evaluate(cand({ name = "Fixture Hat" }), { facts() }, {})
  eq(res.status, "failed")
  local r, detail = result(res, "name")
  eq(r, "fail"); contains(detail, "Fixture Cowl")
end)

test("wrong equipment slot fails; two-hand weapon fits main hand; one-hand in off hand warns", function()
  local n = ns()
  eq(result(n.Verify.Evaluate(cand({ slot = "Chest" }), { facts() }, {}), "slot"), "fail")
  eq(result(n.Verify.Evaluate(cand({ slot = "MainHand" }), { facts({ equipLoc = "INVTYPE_2HWEAPON" }) }, {}), "slot"), "pass")
  eq(result(n.Verify.Evaluate(cand({ slot = "SecondaryHand" }), { facts({ equipLoc = "INVTYPE_WEAPON" }) }, {}), "slot"), "warn")
  eq(result(n.Verify.Evaluate(cand({ slot = "Chest" }), { facts({ equipLoc = "INVTYPE_ROBE" }) }, {}), "slot"), "pass")
  eq(result(n.Verify.Evaluate(cand({ slot = "Ranged" }), { facts({ equipLoc = "INVTYPE_RANGEDRIGHT" }) }, {}), "slot"), "pass")
end)

test("required level above the bracket fails; inside the bracket warns", function()
  local n = ns()
  local res = n.Verify.Evaluate(cand(), { facts({ minLevel = 36 }) }, {})
  eq(res.status, "failed"); eq(result(res, "level"), "fail")
  res = n.Verify.Evaluate(cand(), { facts({ minLevel = 33 }) }, {})
  eq(res.status, "verified"); eq(result(res, "level"), "warn")
end)

test("required level falls back to the tooltip line when GetItemInfo gives none", function()
  local n = ns()
  local f = facts({ minLevel = false })
  f.tooltip[3] = { text = "Requires Level 40", r = 1, g = 0.125, b = 0.125 }
  eq(result(n.Verify.Evaluate(cand(), { f }, {}), "level"), "fail")
end)

test("class check needs an observation by that class", function()
  local n = ns()
  local mage = { class = "MAGE", classLocal = "Mage", faction = "Horde", level = 35, build = "70959", date = "2026-11-21" }
  local res = n.Verify.Evaluate(cand(), { facts({ observer = mage }) }, {})
  eq(result(res, "class"), "pending"); eq(res.status, "pending")
end)

test("a red armor-type line seen by the class fails the class check", function()
  local n = ns()
  local f = facts()
  f.tooltip[2] = { text = "Leather", r = 1, g = 0.125, b = 0.125 }
  local res = n.Verify.Evaluate(cand(), { f }, {})
  eq(res.status, "failed")
  local r, detail = result(res, "class")
  eq(r, "fail"); contains(detail, "Leather")
end)

test("a red level line alone does not fail the class check (low-level observer)", function()
  local n = ns()
  local f = facts()
  f.tooltip[3] = { text = "Requires Level 30", r = 1, g = 0.125, b = 0.125 }
  eq(result(n.Verify.Evaluate(cand(), { f }, {}), "class"), "pass")
end)

test("a Classes: line that omits the class fails", function()
  local n = ns()
  local f = facts()
  f.tooltip[#f.tooltip + 1] = { text = "Classes: Mage, Warlock", r = 1, g = 1, b = 1 }
  eq(result(n.Verify.Evaluate(cand(), { f }, {}), "class"), "fail")
  f.tooltip[#f.tooltip] = { text = "Classes: Priest", r = 1, g = 1, b = 1 }
  eq(result(n.Verify.Evaluate(cand(), { f }, {}), "class"), "pass")
end)

test("client format strings are used for tooltip matching", function()
  local n = ns()
  local f = facts()
  f.tooltip[#f.tooltip + 1] = { text = "Klassen: Magier", r = 1, g = 1, b = 1 }
  eq(result(n.Verify.Evaluate(cand(), { f }, { ITEM_CLASSES_ALLOWED = "Klassen: %s" }), "class"), "fail")
  eq(n.Verify.FormatToPattern("Requires Level %d"), "^Requires Level (.+)$")
  eq(n.Verify.FormatToPattern("Requires %s - %s"), "^Requires (.+) %- (.+)$")
end)

test("faction: source faction mismatch fails; Both needs both factions observed", function()
  local n = ns()
  local res = n.Verify.Evaluate(cand({ source = { type = "quest", questName = "Fixture Quest", faction = "Alliance" } }), { facts() }, {})
  eq(result(res, "faction"), "fail")
  res = n.Verify.Evaluate(cand({ faction = "Both" }), { facts() }, {})
  local r, detail = result(res, "faction")
  eq(r, "pending"); contains(detail, "Alliance")
  local alli = { class = "PRIEST", classLocal = "Priest", faction = "Alliance", level = 33, build = "70959", date = "2026-11-21" }
  res = n.Verify.Evaluate(cand({ faction = "Both" }), { facts(), facts({ observer = alli }) }, {})
  eq(result(res, "faction"), "pass"); eq(res.status, "verified")
end)

test("a red Races: line fails the faction check", function()
  local n = ns()
  local f = facts()
  f.tooltip[#f.tooltip + 1] = { text = "Races: Human, Dwarf", r = 1, g = 0.125, b = 0.125 }
  eq(result(n.Verify.Evaluate(cand(), { f }, {}), "faction"), "fail")
end)

test("a source without a citation stays pending", function()
  local n = ns()
  local c = cand(); c.citations = {}
  local res = n.Verify.Evaluate(c, { facts() }, {})
  eq(result(res, "source"), "pending"); eq(res.status, "pending")
  c = cand(); c.source = nil
  res = n.Verify.Evaluate(c, { facts() }, {})
  eq(result(res, "source"), "pending")
end)
