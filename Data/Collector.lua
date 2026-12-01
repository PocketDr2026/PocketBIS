-- PocketBIS: collects item facts from the WoW: Forever client for verification.
-- Runs only when the user types /pbis verify or /pbis find. Results are stored in
-- PocketBISDB.evidence (written to disk on /reload or logout) and read offline by
-- tools/pbis-data.js ingest. Nothing here changes game state.
-- APIs (DOC ItemDocumentation / TooltipInfoDocumentation, CAP): C_Item.DoesItemExistByID,
-- C_Item.IsItemDataCachedByID, C_Item.RequestLoadItemDataByID, C_Item.GetItemInfo,
-- C_TooltipInfo.GetItemByID (SRC reads .lines[].leftText / leftColor), C_Item.GetItemStats,
-- C_Timer.After, GetTime, date (CAP), GetBuildInfo.
--
-- Run lifecycle: Start/Resolve create a run and schedule step(run). Each step is bound
-- to its run, so a leftover timer from a stopped run never drives a newer one. A run
-- always ends through finalize(): complete, stopped (/pbis verify stop), timeout (phase
-- budget used up), error (a Lua error inside a step) or stalled (its timer stopped firing).
-- Evidence collected before the end is saved; items never observed are listed as
-- unfinished, never stored as facts.
local _, ns = ...

local Collector = {}
ns.Collector = Collector

Collector.BATCH = 20              -- items started per tick
Collector.TICK = 0.1              -- seconds between ticks
Collector.MAX_WAIT = 40           -- per item: ticks to wait for item data before giving up on it
Collector.MAX_COLLECT_TICKS = 3000 -- whole fact-collection phase (at least 5 minutes); then the run times out
Collector.MAX_SCAN_TICKS = 9000   -- whole /pbis resolve scan (at least 15 minutes); then found names are collected
Collector.STALL_SECONDS = 15      -- no step this long, outside combat: the timer chain died
Collector.MAX_RUNS = 10           -- runs kept in SavedVariables

Collector.FORMAT_GLOBALS = { "ITEM_MIN_LEVEL", "ITEM_CLASSES_ALLOWED", "ITEM_RACES_ALLOWED", "ITEM_REQ_REPUTATION", "ITEM_REQ_SKILL" }

local active = nil -- the run in progress

local function now()
  local t = ns.Call("GetTime")
  return type(t) == "number" and t or nil
end

-- "verify" or "resolve": the command that owns a run.
function Collector.Kind(run)
  run = run or active
  return run and run.label == "resolve" and "resolve" or "verify"
end

local function today()
  local d = ns.Call("date", "%Y-%m-%d")
  return type(d) == "string" and d or nil
end

local function observer()
  local s = ns.Player.state
  local _, buildNum = ns.Call("GetBuildInfo")
  local classLocal = ns.Call("UnitClass", "player")
  return {
    class = s.classToken, classLocal = classLocal, faction = s.faction, level = s.level,
    build = buildNum and tostring(buildNum) or nil, date = today(),
  }
end

local function clientFormats()
  local out = {}
  out.ITEM_MIN_LEVEL = ns.Resolve("ITEM_MIN_LEVEL")
  out.ITEM_CLASSES_ALLOWED = ns.Resolve("ITEM_CLASSES_ALLOWED")
  out.ITEM_RACES_ALLOWED = ns.Resolve("ITEM_RACES_ALLOWED")
  out.ITEM_REQ_REPUTATION = ns.Resolve("ITEM_REQ_REPUTATION")
  out.ITEM_REQ_SKILL = ns.Resolve("ITEM_REQ_SKILL")
  for k, v in pairs(out) do if type(v) ~= "string" then out[k] = nil end end
  return out
end

local function tooltipLines(itemID)
  local data = ns.Call("C_TooltipInfo.GetItemByID", itemID)
  local lines = {}
  if type(data) ~= "table" or type(data.lines) ~= "table" then return nil end
  for _, line in ipairs(data.lines) do
    if type(line) == "table" and type(line.leftText) == "string" then
      local c = type(line.leftColor) == "table" and line.leftColor or {}
      lines[#lines + 1] = { text = line.leftText, r = c.r, g = c.g, b = c.b }
    end
  end
  return lines
end

-- Facts for an item whose data is loaded.
function Collector.Facts(itemID)
  local name, link, quality, itemLevel, minLevel, itemType, itemSubType, _, equipLoc, _, _, classID, subclassID, bindType =
    ns.Call("C_Item.GetItemInfo", itemID)
  if not name then return nil end
  local f = {
    itemID = itemID, exists = true, loaded = true, name = name, quality = quality, itemLevel = itemLevel,
    minLevel = minLevel, itemType = itemType, itemSubType = itemSubType, equipLoc = equipLoc,
    classID = classID, subclassID = subclassID, bindType = bindType, tooltip = tooltipLines(itemID),
  }
  if link then
    local stats = ns.Call("C_Item.GetItemStats", link)
    if type(stats) == "table" then
      f.stats = {}
      for k, v in pairs(stats) do if type(k) == "string" and type(v) == "number" then f.stats[k] = v end end
    end
  end
  return f
end

local function count(t)
  local n = 0
  for _ in pairs(t or {}) do n = n + 1 end
  return n
end

-- Ends the resolve scan phase. reason (nil when every ID was checked): "timeout" when the
-- scan budget ran out, or the outcome of a run that ended mid-scan. Found names are kept.
local function endScan(run, reason)
  local sc = run.scan
  if not sc then return end
  run.scanned = { existing = sc.existing, unnamed = sc.unnamed, ranges = sc.ranges }
  if reason then
    run.scanned.incomplete = true
    run.scanned.reason = reason
    run.scanned.stoppedAt = sc.range and sc.next or nil
    run.scanned.unchecked = #sc.queue + count(sc.wait)
    if sc.range then -- the ID ranges not checked yet, as /pbis resolve arguments
      local left = {}
      for i = sc.range, #sc.ranges do
        local from = i == sc.range and sc.next or sc.ranges[i][1]
        if from <= sc.ranges[i][2] then left[#left + 1] = from .. "-" .. sc.ranges[i][2] end
      end
      run.scanned.remaining = #left > 0 and table.concat(left, " ") or nil
    end
  end
  run.scan = nil
end

-- Item IDs the run had not observed when it ended.
local function unfinishedIDs(run)
  local ids, seen = {}, {}
  for _, id in ipairs(run.todo or {}) do if not seen[id] then seen[id] = true; ids[#ids + 1] = id end end
  for id in pairs(run.waiting or {}) do if not seen[id] then seen[id] = true; ids[#ids + 1] = id end end
  table.sort(ids)
  return ids
end

local OUTCOME_TEXT = {
  timeout = "timed out (the run used its time budget)",
  error = "stopped by an error",
  stalled = "ended because it stalled (its timer stopped firing)",
  stopped = "stopped",
}

-- The single way a run ends. Saves what was collected (a run that observed nothing and
-- resolved nothing is not saved), builds the summary and, when announce is set, prints it.
-- Returns the number of items collected and whether the run was saved.
local function finalize(run, outcome, detail, announce)
  if run.outcome then return count(run.items), run.saved end
  if active == run then active = nil end
  endScan(run, outcome)
  run.outcome = outcome
  run.finished = outcome == "complete"
  if outcome ~= "complete" then
    run.incomplete = { reason = outcome, detail = detail and tostring(detail) or nil, unfinished = unfinishedIDs(run) }
  end
  -- Transient state; startedAt is GetTime() of one session and means nothing after it.
  run.todo, run.waiting, run.lastStep, run.paused, run.queued, run.startedAt = nil, nil, nil, nil, nil, nil
  local collected = count(run.items)
  run.saved = outcome == "complete" or collected > 0 or count(run.resolved) > 0
  local ev = ns.db and ns.db.evidence
  if run.saved and ev and type(ev.runs) == "table" then
    ev.runs[#ev.runs + 1] = run
    while #ev.runs > Collector.MAX_RUNS do table.remove(ev.runs, 1) end
  end

  local kind = Collector.Kind(run)
  local lines = {}
  if outcome ~= "complete" then
    local left = #run.incomplete.unfinished
    lines[1] = string.format("%s: %s%s; %d item(s) collected, %d not checked.%s", kind, OUTCOME_TEXT[outcome] or outcome,
      (outcome == "error" or outcome == "stalled") and detail and (" (" .. tostring(detail) .. ")") or "", collected, left,
      run.saved and " Results so far are saved." or " Nothing saved.")
  end
  local summary = nil
  if run.saved then ns.Safe("verify summary", function() summary = Collector.Summarize(run) end) end
  for _, l in ipairs(summary or (run.saved and { kind .. ": summary failed; see /pbis status" } or {})) do lines[#lines + 1] = l end
  Collector.lastSummary = lines

  if announce then
    ns.Safe("verify announce", function()
      if lines[1] and outcome ~= "complete" then ns.Print(lines[1]) end
      if run.label == "manual" then
        local ids = {}
        for id in pairs(run.items) do ids[#ids + 1] = id end
        table.sort(ids)
        for i = 1, math.min(10, #ids) do ns.Print(Collector.Describe(run.items[ids[i]])) end
      end
      for i = outcome ~= "complete" and 2 or 1, #lines do ns.Print(lines[i]) end
    end)
  end
  ns.Fire("VERIFY_DONE", run)
  return collected, run.saved
end

-- Name matching for /pbis resolve: walk the client's item IDs (DoesItemExistByID is answered
-- from the client's own data), read names, and match the curated names that still lack an ID.
Collector.SCAN_RANGES = { { 1, 30000 }, { 200000, 300000 } }
Collector.SCAN_PER_TICK = 2000  -- existence checks per tick (local)
Collector.NAME_IN_FLIGHT = 10   -- item data requests outstanding at once (server)

local function match(run, id, name)
  if run.wanted[name] then
    run.resolved[name] = run.resolved[name] or {}
    table.insert(run.resolved[name], id)
    run.queued = run.queued or {}
    if not run.queued[id] then -- already queued when /pbis verify all seeded it
      run.queued[id] = true
      run.todo[#run.todo + 1] = id
      run.total = run.total + 1
    end
  end
end

-- Returns true while the scan phase still has work.
local function scanStep(run)
  local sc = run.scan
  if not sc then return false end
  local n = 0
  while sc.range and n < Collector.SCAN_PER_TICK do
    local r = sc.ranges[sc.range]
    if sc.next > r[2] then
      sc.range = sc.ranges[sc.range + 1] and sc.range + 1 or nil
      if sc.range then sc.next = sc.ranges[sc.range][1] end
    else
      local id = sc.next
      sc.next = id + 1
      n = n + 1
      if ns.Call("C_Item.DoesItemExistByID", id) then
        sc.existing = sc.existing + 1
        local name = ns.Call("C_Item.GetItemNameByID", id)
        if name then match(run, id, name) else sc.queue[#sc.queue + 1] = id end
      end
    end
  end
  local inFlight = 0
  for id, ticks in pairs(sc.wait) do
    local name = ns.Call("C_Item.GetItemNameByID", id)
    if name then
      sc.wait[id] = nil
      match(run, id, name)
    elseif ticks >= Collector.MAX_WAIT then
      sc.wait[id] = nil
      sc.unnamed = sc.unnamed + 1
    else
      sc.wait[id] = ticks + 1
      inFlight = inFlight + 1
    end
  end
  while inFlight < Collector.NAME_IN_FLIGHT and #sc.queue > 0 do
    local id = table.remove(sc.queue)
    sc.wait[id] = 0
    ns.Call("C_Item.RequestLoadItemDataByID", id)
    inFlight = inFlight + 1
  end
  if not sc.range and #sc.queue == 0 and next(sc.wait) == nil then
    endScan(run, nil)
    return false
  end
  return true
end

-- One tick of work. Returns nil while there is more to do, or the outcome that ends the run.
local function advance(run)
  if run.scan then
    run.scanTicks = run.scanTicks + 1
    if run.scanTicks > Collector.MAX_SCAN_TICKS then
      endScan(run, "timeout") -- budget used up: collect facts for the names found so far
    elseif scanStep(run) then
      return nil
    end
  end
  run.collectTicks = run.collectTicks + 1
  if run.collectTicks > Collector.MAX_COLLECT_TICKS then return "timeout" end
  local started = 0
  while started < Collector.BATCH and #run.todo > 0 do
    local id = table.remove(run.todo, 1)
    started = started + 1
    if ns.Call("C_Item.DoesItemExistByID", id) == false then
      run.items[id] = { itemID = id, exists = false, loaded = false }
    else
      run.waiting[id] = 0
      if not ns.Call("C_Item.IsItemDataCachedByID", id) then ns.Call("C_Item.RequestLoadItemDataByID", id) end
    end
  end
  for id, ticks in pairs(run.waiting) do
    local f = Collector.Facts(id)
    if f then
      run.items[id] = f
      run.waiting[id] = nil
    elseif ticks >= Collector.MAX_WAIT then
      run.items[id] = { itemID = id, exists = true, loaded = false }
      run.waiting[id] = nil
    else
      run.waiting[id] = ticks + 1
    end
  end
  if #run.todo == 0 and next(run.waiting) == nil then return "complete" end
  return nil
end

local schedule

-- Bound to one run: a timer left over from a run that already ended does nothing.
-- Work runs protected, so a Lua error ends the run (recorded in /pbis status) instead of
-- killing the timer chain and leaving the run "in progress" forever.
local function step(run)
  if active ~= run or run.outcome then return end
  run.lastStep = now()
  if ns.InCombat() then run.paused = "combat"; schedule(run, 1); return end
  run.paused = nil
  run.ticks = run.ticks + 1
  local result = nil
  if not ns.Safe(Collector.Kind(run) .. " step", function() result = advance(run) end) then
    local errs = ns.diag.errors
    finalize(run, "error", errs[#errs], true)
  elseif result then
    finalize(run, result, nil, true)
  else
    schedule(run, Collector.TICK)
  end
end

schedule = function(run, delay)
  ns.Call("C_Timer.After", delay, function() step(run) end)
end

-- Progress of the run in progress, or nil. stalled: no step for STALL_SECONDS (combat
-- pauses still step once a second, so they never count as stalls).
function Collector.Progress()
  local run = active
  if not run then return nil end
  local t = now()
  local p = {
    kind = Collector.Kind(run), label = run.label, ticks = run.ticks, paused = run.paused,
    elapsed = t and run.startedAt and (t - run.startedAt) or nil,
    idle = t and run.lastStep and (t - run.lastStep) or nil,
  }
  p.stalled = p.idle ~= nil and p.idle > Collector.STALL_SECONDS
  local sc = run.scan
  if sc then
    p.phase = "scan"
    local total, done = 0, 0
    for i, r in ipairs(sc.ranges) do
      local size = r[2] - r[1] + 1
      total = total + size
      if not sc.range or i < sc.range then done = done + size
      elseif i == sc.range then done = done + math.max(0, math.min(size, sc.next - r[1])) end
    end
    p.scanDone, p.scanTotal, p.at = done, total, sc.range and sc.next or nil
    p.existing, p.namesLoading, p.namesQueued = sc.existing, count(sc.wait), #sc.queue
    p.found = count(run.resolved)
    p.wanted = count(run.wanted)
  else
    p.phase = "collect"
    p.done, p.total, p.waiting = count(run.items), run.total, count(run.waiting)
  end
  return p
end

function Collector.ProgressLine()
  local p = Collector.Progress()
  if not p then return "no run in progress" end
  local s
  if p.phase == "scan" then
    s = string.format("resolve, scanning item IDs %d%% (%d of %d%s), %d existing, %d of %d name(s) found, %d name(s) loading, %d queued",
      math.floor(100 * p.scanDone / math.max(1, p.scanTotal)), p.scanDone, p.scanTotal, p.at and (", at " .. p.at) or "",
      p.existing, p.found, p.wanted, p.namesLoading, p.namesQueued)
  else
    s = string.format("%s, collecting %d of %d item(s), %d waiting for item data",
      p.kind == "resolve" and "resolve" or ("verify (" .. tostring(p.label) .. ")"), p.done, p.total, p.waiting)
  end
  s = s .. string.format(", %d tick(s)%s", p.ticks, p.elapsed and string.format(", %d s", math.floor(p.elapsed)) or "")
  if p.paused == "combat" then s = s .. "; paused: in combat" end
  if p.stalled then s = s .. string.format("; stalled: no progress for %d s (/pbis %s stop)", math.floor(p.idle), p.kind) end
  return s
end

-- Makes room for a new run: refuses while a healthy run is active, ends a stalled one.
local function claim()
  if not active then return true end
  local p = Collector.Progress()
  if p and p.stalled then
    finalize(active, "stalled", "no progress for " .. math.floor(p.idle) .. " s", true)
    return true
  end
  local kind = Collector.Kind(active)
  return false, "a " .. kind .. " run is already in progress (" .. Collector.ProgressLine() .. "); /pbis " .. kind .. " stop cancels it"
end

local function missingAPI(list)
  for _, api in ipairs(list) do
    if not ns.HasAPI(api) then return api .. " is missing on this client" end
  end
  return nil
end

local function begin(run)
  run.observer, run.formats, run.items, run.waiting = observer(), clientFormats(), {}, {}
  run.ticks, run.scanTicks, run.collectTicks = 0, 0, 0
  run.startedAt = now()
  run.lastStep = run.startedAt
  active = run
  schedule(run, 0)
end

-- Start collecting facts for a list of item IDs.
function Collector.Start(ids, label)
  local free, why = claim()
  if not free then return false, why end
  local todo, seen = {}, {}
  for _, id in ipairs(ids) do
    if type(id) == "number" and id > 0 and not seen[id] then seen[id] = true; todo[#todo + 1] = id end
  end
  if #todo == 0 then return false, "nothing to verify" end
  local missing = missingAPI({ "C_Timer.After" })
  if missing then return false, missing end
  table.sort(todo)
  begin({ label = label, todo = todo, total = #todo })
  return true, #todo
end

-- Curated names in the queue that still need a client item ID.
function Collector.WantedCount()
  local q = ns.VerifyQueue
  local n = 0
  for name in pairs(type(q) == "table" and type(q.wanted) == "table" and q.wanted or {}) do
    if type(name) == "string" then n = n + 1 end
  end
  return n
end

-- Find client item IDs for the curated names that have none yet (ns.VerifyQueue.wanted),
-- then collect facts for every match. ranges: optional { {from, to}, ... }.
-- seedIDs: optional item IDs collected in the same run (/pbis verify all passes the queue),
-- so one bounded run covers both the named and the already identified items.
function Collector.Resolve(ranges, seedIDs)
  local free, why = claim()
  if not free then return false, why end
  local q = ns.VerifyQueue
  local wanted, n = {}, 0
  for name in pairs(type(q) == "table" and type(q.wanted) == "table" and q.wanted or {}) do
    if type(name) == "string" then wanted[name] = true; n = n + 1 end
  end
  if n == 0 then return false, "no curated item is waiting for an ID" end
  -- Without the name lookup every existing ID would wait out MAX_WAIT for a name.
  local missing = missingAPI({ "C_Timer.After", "C_Item.DoesItemExistByID", "C_Item.GetItemNameByID" })
  if missing then return false, missing end
  ranges = ranges or Collector.SCAN_RANGES
  local todo, queued = {}, {}
  for _, id in ipairs(seedIDs or {}) do
    if type(id) == "number" and id > 0 and not queued[id] then queued[id] = true; todo[#todo + 1] = id end
  end
  table.sort(todo)
  begin({
    label = "resolve", todo = todo, total = #todo, queued = queued, seeded = #todo, wanted = wanted, resolved = {},
    scan = { ranges = ranges, range = 1, next = ranges[1][1], queue = {}, wait = {}, existing = 0, unnamed = 0 },
  })
  return true, n
end

-- Ends the run in progress now, whether or not its timer is still firing, and saves the
-- evidence collected so far. Returns stopped, items collected, saved, kind.
function Collector.Stop()
  local run = active
  if not run then return false end
  local collected, saved = finalize(run, "stopped", "stopped by the user", false)
  return true, collected, saved, Collector.Kind(run)
end

-- "1-30000 200000-300000" -> ranges, or nil
function Collector.ParseRanges(msg)
  local ranges = {}
  for a, b in tostring(msg or ""):gmatch("(%d+)%s*%-%s*(%d+)") do
    a, b = tonumber(a), tonumber(b)
    if a and b and a >= 1 and b >= a and b - a <= 500000 then ranges[#ranges + 1] = { a, b } end
  end
  return #ranges > 0 and ranges or nil
end

function Collector.Running() return active ~= nil end

-- Item IDs the generated queue asks to verify.
function Collector.QueueIDs()
  local ids = {}
  local q = ns.VerifyQueue
  for id in pairs(type(q) == "table" and type(q.items) == "table" and q.items or {}) do
    if type(id) == "number" then ids[#ids + 1] = id end
  end
  table.sort(ids)
  return ids
end

-- Every saved observation of an item, plus the active run's.
function Collector.Observations(itemID)
  local out = {}
  for _, run in ipairs(ns.db and ns.db.evidence and ns.db.evidence.runs or {}) do
    local f = run.items and run.items[itemID]
    if f then
      local copy = {}
      for k, v in pairs(f) do copy[k] = v end
      copy.observer = run.observer
      out[#out + 1] = copy
    end
  end
  return out
end

local CLIENT_CHECKS = { itemID = true, name = true, slot = true, level = true, class = true, faction = true }

-- Chat summary for a finished run: client checks of the queued recommendations.
function Collector.Summarize(run)
  local lines = {}
  local found, missing, unloaded = 0, 0, 0
  for _, f in pairs(run.items) do
    if f.loaded then found = found + 1 elseif f.exists == false then missing = missing + 1 else unloaded = unloaded + 1 end
  end
  if run.resolved then
    local names, ids, multi = 0, 0, 0
    for _, list in pairs(run.resolved) do
      names = names + 1
      ids = ids + #list
      if #list > 1 then multi = multi + 1 end
    end
    local wanted = 0
    for _ in pairs(run.wanted or {}) do wanted = wanted + 1 end
    lines[#lines + 1] = string.format("resolve: %d of %d curated name(s) found on the client (%d item IDs; %d name(s) match more than one ID). %d existing item(s) scanned, %d without a name.",
      names, wanted, ids, multi, run.scanned and run.scanned.existing or 0, run.scanned and run.scanned.unnamed or 0)
    local sc = run.scanned
    if sc and sc.incomplete then
      lines[#lines + 1] = string.format("resolve: scan %s before every item ID was checked (%s%d name(s) still loading).%s",
        sc.reason == "timeout" and "timed out" or "ended", sc.stoppedAt and ("stopped at " .. sc.stoppedAt .. ", ") or "",
        sc.unchecked or 0, sc.remaining and (" /pbis resolve " .. sc.remaining .. " continues it.") or "")
    end
  end
  lines[#lines + 1] = string.format("verify: %s item(s) checked as %s %s level %s: %d found, %d not on this client, %d did not load.",
    run.incomplete and (found + missing + unloaded) .. " of " .. run.total or tostring(run.total),tostring(run.observer.faction), tostring(run.observer.class), tostring(run.observer.level), found, missing, unloaded)
  local problems = {}
  local q = ns.VerifyQueue
  local entries = type(q) == "table" and type(q.items) == "table" and q.items or {}
  for id in pairs(run.items) do
    local entry = entries[id]
    for _, use in ipairs(entry and entry.uses or {}) do
      if use.role ~= "inspect" then -- inspect entries only collect facts; nothing to check
        local cand = {
          class = use.class, faction = use.faction, bracket = ns.C.BRACKET_BY_ID[use.bracket], slot = use.slot,
          itemID = id, name = entry.name, source = use.sourceFaction and { faction = use.sourceFaction } or nil,
        }
        local res = ns.Verify.Evaluate(cand, Collector.Observations(id), run.formats)
        for _, c in ipairs(res.checks) do
          if CLIENT_CHECKS[c.id] and c.result == "fail" then
            problems[#problems + 1] = string.format("  %d %s (%s %s %s): %s - %s", id, tostring(entry.name), use.bracket, use.slot, use.faction, c.id, c.detail)
          end
        end
      end
    end
  end
  table.sort(problems)
  lines[#lines + 1] = #problems == 0 and "verify: no client check failed." or ("verify: " .. #problems .. " client check(s) failed:")
  for i = 1, math.min(10, #problems) do lines[#lines + 1] = problems[i] end
  if #problems > 10 then lines[#lines + 1] = "  ... " .. (#problems - 10) .. " more (see the offline report)" end
  lines[#lines + 1] = "verify: type /reload to save the results, then run the offline ingest."
  return lines
end

-- One-line description of one item's facts, for /pbis verify <id>.
function Collector.Describe(f)
  if not f then return "no data" end
  if f.exists == false then return tostring(f.itemID) .. ": does not exist on this client" end
  if not f.loaded then return tostring(f.itemID) .. ": exists, item data did not load" end
  local red = {}
  for _, l in ipairs(f.tooltip or {}) do
    if type(l.r) == "number" and l.r > 0.9 and (l.g or 1) < 0.3 and (l.b or 1) < 0.3 then red[#red + 1] = l.text end
  end
  return string.format("%d: %s, %s, item level %s, requires %s, quality %s, %s/%s%s", f.itemID, tostring(f.name),
    tostring(f.equipLoc), tostring(f.itemLevel), tostring(f.minLevel), tostring(f.quality), tostring(f.itemType),
    tostring(f.itemSubType), #red > 0 and (", unmet: " .. table.concat(red, "; ")) or "")
end

-- Item IDs from item links or plain numbers in a message.
function Collector.ParseIDs(msg)
  local ids = {}
  for id in tostring(msg or ""):gmatch("item:(%d+)") do ids[#ids + 1] = tonumber(id) end
  local stripped = tostring(msg or ""):gsub("|H.-|h.-|h", "")
  for id in stripped:gmatch("%f[%w](%d+)%f[%W]") do ids[#ids + 1] = tonumber(id) end
  return ids
end

-- Looks up an item by name in the client's item cache (works only for items the
-- client has already seen this session, e.g. in loot, bags or a chat link).
function Collector.FindByName(name)
  local itemName, link = ns.Call("C_Item.GetItemInfo", name)
  if not itemName or not link then return nil end
  return tonumber(link:match("item:(%d+)")), itemName
end

function Collector.Clear()
  if ns.db and ns.db.evidence then ns.db.evidence.runs = {} end
  Collector.lastSummary = nil
end
