-- Regression tests for the stuck "/pbis verify" run (status showed "run in progress"
-- for minutes with 0 saved runs and 0 recent errors). Every run must end on its own,
-- report why, keep what it collected, and be cancellable even when its timer died.
-- client:Pump() runs timers like the real client (callback errors are swallowed and
-- recorded) and, unlike RunTimers, never stops silently.

local ITEMS = {
  [900201] = { name = "Fixture Cowl", quality = 3, icon = 1, itemLevel = 34, minLevel = 30, equipLoc = "INVTYPE_HEAD",
               tooltip = { { "Cloth" }, { "Requires Level 30" } } },
  [900202] = { name = "Fixture Mail Coif", quality = 2, icon = 2, itemLevel = 34, minLevel = 30, equipLoc = "INVTYPE_HEAD" },
  [900203] = { name = "Fixture Greatstaff", quality = 3, icon = 3, itemLevel = 40, minLevel = 38, equipLoc = "INVTYPE_2HWEAPON" },
}

local DEFAULTS = { "MAX_WAIT", "MAX_COLLECT_TICKS", "MAX_SCAN_TICKS", "STALL_SECONDS" }

local function boot()
  local client, ns = Mock.Boot({ class = "PRIEST", faction = "Horde", level = 33, items = ITEMS })
  ns.VerifyQueue = {
    generated = "test",
    items = {
      [900201] = { name = "Fixture Cowl", uses = { { class = "PRIEST", spec = "shadow", faction = "Horde", bracket = "31-35", slot = "inspect", role = "inspect" } } },
      [900202] = { name = "Fixture Mail Coif", uses = { { class = "PRIEST", spec = "shadow", faction = "Horde", bracket = "31-35", slot = "inspect", role = "inspect" } } },
    },
    wanted = { ["Fixture Cowl"] = true, ["Fixture Greatstaff"] = true },
  }
  client.chat = {}
  return client, ns
end

local function finishes(client, ns, rounds)
  local n = client:Pump(rounds or 1000)
  no(ns.Collector.Running(), "run still in progress after " .. n .. " timer rounds")
  return n
end

test("a 6-item inspect queue like 2026.11.19-empty finishes and is saved", function()
  local client, ns = boot()
  local items = {}
  for id = 6748, 6753 do
    ITEMS[id] = { name = "Ring " .. id, quality = 2, icon = 1, itemLevel = 30, minLevel = 25, equipLoc = "INVTYPE_FINGER" }
    items[id] = { name = "Ring " .. id, uses = { { class = "PRIEST", spec = "shadow", faction = "Horde", bracket = "31-35", slot = "inspect", role = "inspect" } } }
  end
  ns.VerifyQueue.items = items
  client:Slash("verify")
  finishes(client, ns, 60)
  eq(#ns.db.evidence.runs, 1)
  eq(ns.db.evidence.runs[1].outcome, "complete")
  eq(#client.timerErrors, 0)
  for id = 6748, 6753 do ITEMS[id] = nil end
end)

test("a Lua error inside a step ends the run, is recorded, and keeps the evidence so far", function()
  local client, ns = boot()
  local realFacts = ns.Collector.Facts
  local calls = 0
  ns.Collector.Facts = function(id) -- 900202: not loaded on the first tick, then an error
    if id == 900202 then
      calls = calls + 1
      if calls >= 2 then error("boom in Facts") end
      return nil
    end
    return realFacts(id)
  end
  ns.Collector.Start({ 900201, 900202 }, "manual")
  finishes(client, ns, 50)
  ns.Collector.Facts = realFacts
  local run = ns.db.evidence.runs[1]
  ok(run, "partial run saved")
  eq(run.outcome, "error")
  eq(run.items[900201].name, "Fixture Cowl", "evidence collected before the error is kept")
  eq(run.items[900202], nil, "an item that was never observed is not saved as a fact")
  eq(run.incomplete.unfinished[1], 900202)
  local errs = table.concat(ns.diag.errors, "\n")
  contains(errs, "boom in Facts")
  anyContains(client.chat, "verify: stopped by an error")
end)

test("stop releases a run whose timer never fired (dead chain) and the next run starts", function()
  local client, ns = boot()
  ns.Collector.Start({ 900201 }, "manual")
  client.timers = {} -- the client dropped the callback: the old code stayed 'in progress' forever
  ok(ns.Collector.Running())
  ok(ns.Collector.Stop())
  no(ns.Collector.Running(), "stop must not wait for the dead timer chain")
  ok(ns.Collector.Start({ 900201 }, "manual"))
  finishes(client, ns, 50)
  eq(ns.db.evidence.runs[1].outcome, "complete")
end)

test("a run that stops stepping is reported as stalled and can be replaced", function()
  local client, ns = boot()
  ns.Collector.Start({ 900201 }, "manual")
  client.timers = {}
  client.now = client.now + ns.Collector.STALL_SECONDS + 1
  local p = ns.Collector.Progress()
  ok(p.stalled, "stalled")
  anyContains(ns.Commands.StatusLines(), "stalled")
  local started = ns.Collector.Start({ 900201 }, "manual")
  ok(started, "a stalled run does not block a new one")
  finishes(client, ns, 50)
  eq(ns.db.evidence.runs[#ns.db.evidence.runs].outcome, "complete")
end)

test("items that never load end at the overall budget even with a huge per-item wait", function()
  local client, ns = boot()
  ns.Collector.MAX_WAIT = 1e9
  ns.Collector.MAX_COLLECT_TICKS = 20
  client:Uncache(900202)
  ns.Collector.Start({ 900201, 900202 }, "manual")
  finishes(client, ns, 100)
  local run = ns.db.evidence.runs[1]
  eq(run.outcome, "timeout")
  eq(run.items[900201].loaded, true, "loaded item kept")
  eq(run.items[900202], nil)
  eq(run.incomplete.unfinished[1], 900202)
  anyContains(client.chat, "timed out")
  anyContains(client.chat, "1 of 2 item(s) checked")
end)

test("resolve with names that never arrive is bounded and still collects what it found", function()
  local client, ns = boot()
  ns.Collector.MAX_SCAN_TICKS = 30
  client:Uncache(900203) -- name request never answered
  ok(ns.Collector.Resolve({ { 900190, 900210 } }))
  ns.Collector.MAX_WAIT = 1e9
  finishes(client, ns, 200)
  local run = ns.db.evidence.runs[1]
  eq(run.resolved["Fixture Cowl"][1], 900201)
  eq(run.scanned.incomplete, true)
  eq(run.items[900201].name, "Fixture Cowl")
  anyContains(client.chat, "scan timed out")
end)

test("a stopped run's leftover timer does not drive the next run", function()
  local client, ns = boot()
  client:Uncache(900201)
  ns.Collector.Start({ 900201 }, "manual")
  client:Pump(2)
  ns.Collector.Stop()
  ns.Collector.Start({ 900201 }, "manual")
  client:Pump(1)
  eq(#client.timers, 1, "exactly one timer chain")
end)

test("stopping keeps the evidence collected so far", function()
  local client, ns = boot()
  client:Uncache(900202)
  ns.Collector.Start({ 900201, 900202 }, "manual")
  client:Pump(3)
  client:Slash("verify stop")
  local run = ns.db.evidence.runs[1]
  eq(run.outcome, "stopped")
  eq(run.items[900201].name, "Fixture Cowl")
  anyContains(client.chat, "1 item(s) collected so far were saved")
end)

test("verify and resolve name the run that is actually in progress", function()
  local client, ns = boot()
  client:Slash("resolve 900190-900210")
  client.chat = {}
  client:Slash("verify")
  anyContains(client.chat, "a resolve run is already in progress")
  client:Slash("verify stop")
  anyContains(client.chat, "resolve: stopped")
end)

test("status shows the active run's phase and progress, and a combat pause", function()
  local client, ns = boot()
  client:Uncache(900202)
  ns.Collector.Start({ 900201, 900202 }, "manual")
  client:Pump(2)
  anyContains(ns.Commands.StatusLines(), "run in progress: verify (manual), collecting 1 of 2")
  client.combat = true
  client:Pump(1)
  anyContains(ns.Commands.StatusLines(), "paused: in combat")
  client.combat = false
  client:Cache(900202)
  finishes(client, ns, 50)
end)

test("resolve refuses to start without the name lookup API", function()
  local client, ns = boot()
  client.env.C_Item.GetItemNameByID = nil
  local started, why = ns.Collector.Resolve({ { 900190, 900210 } })
  no(started); contains(why, "C_Item.GetItemNameByID")
  no(ns.Collector.Running())
end)

test("collector budgets have sane defaults", function()
  local _, ns = boot() -- Mock.Boot reloads the addon, so constants changed above do not leak here
  for _, k in ipairs(DEFAULTS) do ok(type(ns.Collector[k]) == "number" and ns.Collector[k] > 0, k) end
  ok(ns.Collector.MAX_COLLECT_TICKS * ns.Collector.TICK <= 600, "collect budget at most ~10 minutes of ticks")
end)
