-- Verification coverage: /pbis verify all (names without IDs + queued IDs in one run) and
-- verification that does not depend on the observing character's level. Synthetic items only.

local ITEMS = {
  [900401] = { name = "Fixture Queued Ring", quality = 2, icon = 1, itemLevel = 32, minLevel = 28, equipLoc = "INVTYPE_FINGER" },
  [900402] = { name = "Fixture Named Robe", quality = 3, icon = 2, itemLevel = 34, minLevel = 30, equipLoc = "INVTYPE_CHEST" },
  [900403] = { name = "Fixture Both Ways", quality = 3, icon = 3, itemLevel = 34, minLevel = 30, equipLoc = "INVTYPE_HEAD" },
  [900404] = { name = "Fixture Endgame Staff", quality = 4, icon = 4, itemLevel = 63, minLevel = 58, equipLoc = "INVTYPE_2HWEAPON",
               tooltip = { { "Requires Level 58", 1, 0.125, 0.125 } } }, -- red: the observer is too low
}

local function boot(level)
  local client, ns = Mock.Boot({ class = "PRIEST", faction = "Horde", level = level or 56, items = ITEMS })
  ns.VerifyQueue = {
    generated = "test",
    items = {
      [900401] = { name = "Fixture Queued Ring", uses = { { class = "PRIEST", spec = "shadow", faction = "Horde", bracket = "31-35", slot = "inspect", role = "inspect" } } },
      [900403] = { name = "Fixture Both Ways", uses = { { class = "PRIEST", spec = "shadow", faction = "Horde", bracket = "31-35", slot = "inspect", role = "inspect" } } },
    },
    wanted = { ["Fixture Named Robe"] = true, ["Fixture Both Ways"] = true, ["Fixture Not Real"] = true },
  }
  client.chat = {}
  return client, ns
end

test("/pbis verify all resolves names and checks queued IDs in one run, without duplicates", function()
  local client, ns = boot()
  ns.Collector.SCAN_RANGES = { { 900390, 900410 } }
  client:Slash("verify all")
  anyContains(client.chat, "finding item IDs for 3 curated name(s) and checking 2 queued item(s)")
  client:Pump(200)
  no(ns.Collector.Running())
  eq(#ns.db.evidence.runs, 1, "one run, not a batch per item")
  local run = ns.db.evidence.runs[1]
  eq(run.outcome, "complete")
  eq(run.items[900401].name, "Fixture Queued Ring", "queued ID checked")
  eq(run.items[900402].name, "Fixture Named Robe", "resolved name checked")
  eq(run.resolved["Fixture Both Ways"][1], 900403)
  eq(run.total, 3, "an ID that is both queued and resolved is counted once")
  eq(run.resolved["Fixture Not Real"], nil)
  eq(run.queued, nil, "transient state is not saved")
  eq(run.startedAt, nil, "session clock is not saved")
end)

test("/pbis verify all without names to resolve checks the queue", function()
  local client, ns = boot()
  ns.VerifyQueue.wanted = {}
  client:Slash("verify all")
  anyContains(client.chat, "no names need an ID; checking 2 queued item(s)")
  client:Pump(100)
  eq(ns.db.evidence.runs[1].label, "queue")
end)

test("plain /pbis verify says how many names still need an ID", function()
  local client, ns = boot()
  client:Slash("verify")
  anyContains(client.chat, "3 curated name(s) have no item ID yet; /pbis verify all")
  anyContains(ns.Commands.StatusLines(), "(2 item IDs, 3 names need an ID)")
  client:Pump(100)
end)

test("a level 5 character's facts verify a 56-59 recommendation (no check uses the observer's level)", function()
  local client, ns = boot(5)
  ns.Collector.Start({ 900404 }, "manual")
  client:Pump(100)
  local obs = ns.Collector.Observations(900404)
  eq(obs[1].observer.level, 5)
  local cand = { class = "PRIEST", faction = "Horde", bracket = ns.C.BRACKET_BY_ID["56-59"], slot = "MainHand",
    itemID = 900404, name = "Fixture Endgame Staff",
    source = { type = "dungeon", instance = "Fixture Keep" }, citations = { { url = "https://wowsrc.com/x", checked = "2026-11-30" } } }
  local res = ns.Verify.Evaluate(cand, obs, {})
  eq(res.status, "verified", "red 'Requires Level' for a low observer is not a class failure")
  cand.bracket = ns.C.BRACKET_BY_ID["51-55"]
  eq(ns.Verify.Evaluate(cand, obs, {}).status, "failed", "but the item still fails a bracket below its required level")
end)

test("required level 0 with no tooltip line is a warning, not a silent pass", function()
  local _, ns = boot()
  local obs = { { itemID = 900401, exists = true, loaded = true, name = "Fixture Queued Ring", equipLoc = "INVTYPE_FINGER", minLevel = 0,
    tooltip = { { text = "Fixture Queued Ring", r = 1, g = 1, b = 1 } }, observer = { class = "PRIEST", classLocal = "Priest", faction = "Horde" } } }
  local cand = { class = "PRIEST", faction = "Horde", bracket = ns.C.BRACKET_BY_ID["31-35"], slot = "Finger0", itemID = 900401,
    name = "Fixture Queued Ring", source = { type = "dungeon", instance = "Fixture Keep" }, citations = { { url = "https://wowsrc.com/x", checked = "2026-11-30" } } }
  local res = ns.Verify.Evaluate(cand, obs, {})
  local level
  for _, c in ipairs(res.checks) do if c.id == "level" then level = c end end
  eq(level.result, "warn"); contains(level.detail, "no level requirement")
  eq(res.status, "verified", "a warning does not block")
end)
