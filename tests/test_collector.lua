-- In-game fact collection (/pbis verify, /pbis resolve, /pbis find). Synthetic items only.

local ITEMS = {
  [900201] = { name = "Fixture Cowl", quality = 3, icon = 1, itemLevel = 34, minLevel = 30, equipLoc = "INVTYPE_HEAD",
               tooltip = { { "Cloth" }, { "Requires Level 30" } }, stats = { ITEM_MOD_INTELLECT_SHORT = 8 } },
  [900202] = { name = "Fixture Mail Coif", quality = 2, icon = 2, itemLevel = 34, minLevel = 30, equipLoc = "INVTYPE_HEAD",
               itemSubType = "Mail", subclassID = 3, tooltip = { { "Mail", 1, 0.125, 0.125 } } },
  [900203] = { name = "Fixture Greatstaff", quality = 3, icon = 3, itemLevel = 40, minLevel = 38, equipLoc = "INVTYPE_2HWEAPON",
               tooltip = { { "Staff" }, { "Requires Level 38", 1, 0.125, 0.125 } } },
}

local function boot(opts)
  opts = opts or {}
  opts.class = opts.class or "PRIEST"
  opts.faction = opts.faction or "Horde"
  opts.level = opts.level or 33
  opts.items = opts.items or ITEMS
  local client, ns = Mock.Boot(opts)
  ns.VerifyQueue = {
    generated = "test",
    items = {
      [900201] = { name = "Fixture Cowl", uses = { { class = "PRIEST", spec = "shadow", faction = "Horde", bracket = "31-35", slot = "Head", role = "pick" } } },
      [900202] = { name = "Fixture Mail Coif", uses = { { class = "PRIEST", spec = "shadow", faction = "Horde", bracket = "31-35", slot = "Head", role = "alt1" } } },
      [900203] = { name = "Fixture Greatstaff", uses = { { class = "PRIEST", spec = "shadow", faction = "Horde", bracket = "31-35", slot = "MainHand", role = "pick" } } },
      [900299] = { name = "Fixture Missing", uses = { { class = "PRIEST", spec = "shadow", faction = "Horde", bracket = "31-35", slot = "Neck", role = "pick" } } },
      [900204] = { name = "Fixture Inspect", uses = { { class = "PRIEST", spec = "shadow", faction = "Horde", bracket = "31-35", slot = "inspect", role = "inspect" } } },
    },
    wanted = { ["Fixture Cowl"] = true, ["Fixture Greatstaff"] = true, ["Nonexistent Thing"] = true },
  }
  client.chat = {}
  return client, ns
end

test("/pbis verify collects client facts for the whole queue and saves them", function()
  local client, ns = boot()
  client:Slash("verify")
  client:RunTimers()
  local run = ns.db.evidence.runs[1]
  ok(run, "run saved")
  eq(run.observer.class, "PRIEST"); eq(run.observer.faction, "Horde"); eq(run.observer.level, 33)
  eq(run.observer.build, "70959"); eq(run.observer.date, "2026-11-21")
  eq(run.formats.ITEM_MIN_LEVEL, "Requires Level %d")
  local f = run.items[900201]
  eq(f.name, "Fixture Cowl"); eq(f.minLevel, 30); eq(f.equipLoc, "INVTYPE_HEAD"); eq(f.loaded, true)
  eq(f.tooltip[1].text, "Fixture Cowl"); eq(f.tooltip[3].text, "Requires Level 30")
  eq(f.stats.ITEM_MOD_INTELLECT_SHORT, 8)
  eq(run.items[900299].exists, false)
  ok(run.items[900204], "inspect items are collected too")
end)

test("the summary reports failed client checks and nothing else is printed", function()
  local client, ns = boot()
  client:Slash("verify")
  client:RunTimers()
  anyContains(client.chat, "checking 5 item(s)")
  anyContains(client.chat, "5 item(s) checked as Horde PRIEST level 33: 3 found, 2 not on this client, 0 did not load")
  anyContains(client.chat, "900202 Fixture Mail Coif (31-35 Head Horde): class")
  anyContains(client.chat, "900203 Fixture Greatstaff (31-35 MainHand Horde): level")
  anyContains(client.chat, "900299 Fixture Missing (31-35 Neck Horde): itemID")
  for _, l in ipairs(client.chat) do no(l:find("900204", 1, true), "inspect item reported: " .. l) end
  ok(#client.chat <= 10, "chat lines: " .. #client.chat)
end)

test("items the client has not loaded are requested and collected when they arrive", function()
  local client, ns = boot()
  client:Uncache(900201)
  ns.Collector.Start({ 900201 }, "manual")
  for _ = 1, 3 do local list = client.timers; client.timers = {}; for _, fn in ipairs(list) do fn() end end
  ok(#client.itemRequests > 0, "requested")
  client:Cache(900201)
  client:RunTimers()
  eq(ns.db.evidence.runs[1].items[900201].loaded, true)
end)

test("items that never load are recorded as not loaded, not as facts", function()
  local client, ns = boot()
  client:Uncache(900201)
  ns.Collector.MAX_WAIT = 3
  ns.Collector.Start({ 900201 }, "manual")
  client:RunTimers()
  ns.Collector.MAX_WAIT = 40
  local f = ns.db.evidence.runs[1].items[900201]
  eq(f.exists, true); eq(f.loaded, false); eq(f.name, nil)
end)

test("/pbis verify with a shift-clicked link checks that item and describes it", function()
  local client, ns = boot()
  client:Slash("verify |cff0070dd|Hitem:900201::::::::33:::::|h[Fixture Cowl]|h|r")
  client:RunTimers()
  anyContains(client.chat, "900201: Fixture Cowl, INVTYPE_HEAD, item level 34, requires 30")
  eq(ns.db.evidence.runs[1].total, 1)
end)

test("ParseIDs reads links and plain numbers", function()
  local _, ns = boot()
  local ids = ns.Collector.ParseIDs("|Hitem:123:0|h[A]|h 456 x789")
  eq(ids[1], 123); eq(ids[2], 456); eq(#ids, 2)
end)

test("only one run at a time; stop cancels without saving", function()
  local client, ns = boot()
  client:Slash("verify")
  client:Slash("verify")
  anyContains(client.chat, "already in progress")
  client:Slash("verify stop")
  client:RunTimers()
  eq(#ns.db.evidence.runs, 0)
  no(ns.Collector.Running())
end)

test("collection pauses in combat", function()
  local client, ns = boot()
  client.combat = true
  ns.Collector.Start({ 900201 }, "manual")
  for _ = 1, 5 do local list = client.timers; client.timers = {}; for _, fn in ipairs(list) do fn() end end
  eq(#ns.db.evidence.runs, 0)
  client.combat = false
  client:RunTimers()
  eq(#ns.db.evidence.runs, 1)
end)

test("saved runs are capped and survive a reload", function()
  local client, ns = boot()
  for i = 1, ns.Collector.MAX_RUNS + 2 do ns.Collector.Start({ 900201 }, "manual"); client:RunTimers() end
  eq(#ns.db.evidence.runs, ns.Collector.MAX_RUNS)
  local saved = Mock.Deserialize(Mock.Serialize(client.env.PocketBISDB))
  local _, ns2 = Mock.Boot({ items = ITEMS }, saved)
  eq(#ns2.db.evidence.runs, ns2.Collector.MAX_RUNS)
  eq(ns2.db.evidence.runs[1].items[900201].name, "Fixture Cowl")
end)

test("/pbis resolve finds client IDs for wanted names and collects their facts", function()
  local client, ns = boot()
  client:Uncache(900203) -- name arrives only after a request
  local started = ns.Collector.Resolve({ { 900190, 900210 } })
  ok(started)
  for _ = 1, 3 do local list = client.timers; client.timers = {}; for _, fn in ipairs(list) do fn() end end
  client:Cache(900203)
  client:RunTimers()
  local run = ns.db.evidence.runs[1]
  eq(run.resolved["Fixture Cowl"][1], 900201)
  eq(run.resolved["Fixture Greatstaff"][1], 900203)
  eq(run.resolved["Nonexistent Thing"], nil)
  eq(run.items[900201].name, "Fixture Cowl")
  eq(run.items[900202], nil, "unwanted names are not collected")
  anyContains(client.chat, "resolve: 2 of 3 curated name(s) found on the client")
end)

test("/pbis resolve validates ranges and needs wanted names", function()
  local client, ns = boot()
  client:Slash("resolve abc")
  anyContains(client.chat, "usage: /pbis resolve")
  local r = ns.Collector.ParseRanges("1-30000 200000-300000")
  eq(#r, 2); eq(r[2][1], 200000)
  ns.VerifyQueue.wanted = {}
  local started, why = ns.Collector.Resolve()
  no(started); contains(why, "no curated item")
end)

test("/pbis find uses the client item cache", function()
  local client = boot()
  client:Slash("find Fixture Cowl")
  anyContains(client.chat, "Fixture Cowl = item 900201")
  client:Slash("find Unknown Item")
  anyContains(client.chat, "not in this client's item cache")
end)

test("status reports verification state and missing verification APIs", function()
  local client, ns = boot()
  client.env.C_TooltipInfo = nil
  anyContains(ns.Commands.StatusLines(), "Verification: queue test (5 item IDs, 3 names need an ID), saved runs 0, missing APIs: C_TooltipInfo.GetItemByID")
end)
