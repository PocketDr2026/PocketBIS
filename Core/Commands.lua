-- PocketBIS: /pbis slash command. Output only in response to the user typing it.
local _, ns = ...

local Commands = {}
ns.Commands = Commands

local function yesno(v) return v and "yes" or "no" end

local function sortedKeys(t)
  local keys = {}
  for k in pairs(t) do keys[#keys + 1] = tostring(k) end
  table.sort(keys)
  return keys
end

-- APIs PocketBIS relies on; status reports which ones this client lacks.
Commands.REQUIRED_APIS = {
  "UnitClass", "UnitLevel", "UnitFactionGroup", "UnitName", "GetRealmName", "InCombatLockdown",
  "GetInventorySlotInfo", "GetInventoryItemID", "GetInventoryItemLink", "GetInventoryItemTexture",
  "GetInventoryItemQuality", "C_Item.GetItemInfo", "C_Item.GetItemInfoInstant",
  "C_Item.RequestLoadItemDataByID", "C_Item.GetItemQualityColor", "C_Timer.After",
  "C_SpecializationInfo.GetSpecialization", "C_SpecializationInfo.GetSpecializationInfo",
  "IsAltKeyDown",
}

-- APIs only /pbis verify needs; the panel works without them.
Commands.VERIFY_APIS = {
  "C_Item.DoesItemExistByID", "C_Item.IsItemDataCachedByID", "C_TooltipInfo.GetItemByID", "C_Item.GetItemStats", "date",
  "C_Item.GetItemNameByID", "GetTime",
}

-- Stops whichever run is in progress (verify or resolve share one run slot) and says
-- which one it was and what was kept.
function Commands.StopMessage(asked)
  local stopped, collected, saved, kind = ns.Collector.Stop()
  if not stopped then return asked .. ": no run in progress" end
  if not saved then return kind .. ": stopped (nothing collected yet, nothing saved)" end
  if collected > 0 then
    return kind .. ": stopped; " .. collected .. " item(s) collected so far were saved (/reload writes them to disk)"
  end
  return kind .. ": stopped; the names resolved so far were saved (/reload writes them to disk)"
end

function Commands.StatusLines()
  local lines = {}
  local function add(s) lines[#lines + 1] = s end
  local s = ns.Player.state
  local build, buildNum, _, tocVersion = ns.Call("GetBuildInfo")
  add("PocketBIS " .. ns.version .. " - client " .. tostring(build) .. " (" .. tostring(buildNum) .. "), interface " .. tostring(tocVersion))
  add("Player: " .. ns.Player.Describe() .. ", bracket " .. tostring(s.bracket and s.bracket.id or "?"))
  add("Spec: " .. tostring(s.specKey) .. " (" .. tostring(s.specSource) .. "); client reports " .. tostring(s.clientSpec) .. " via " .. tostring(s.clientSpecHow))
  local R = ns.Recommend
  local stats = R.stats or {}
  add(string.format("Database: schema %s, data %s, valid %s, %d recommendations",
    tostring(ns.GearDatabase.schemaVersion), tostring(ns.GearDatabase.dataVersion), yesno(R.valid), stats.recommendations or 0))
  local filled, total = ns.Schema.Coverage(ns.GearDatabase)
  add(string.format("Coverage: %d of %d class/spec/faction/bracket/slot cells", filled, total))
  local H = ns.CharacterHook
  add("Character window hooks: " .. yesno(H.installed) .. ", slot buttons hooked " .. H.slotHooks .. "/" .. #ns.C.SLOTS ..
    (H.waitingForCombat and " (waiting for combat to end)" or ""))
  if #H.missingSlots > 0 then add("Missing slot buttons: " .. table.concat(H.missingSlots, ", ")) end
  local fallbacks = sortedKeys(ns.Equipment.slotIDFallbacks)
  if #fallbacks > 0 then add("Slot IDs from fallback table: " .. table.concat(fallbacks, ", ")) end
  local missing = {}
  for _, api in ipairs(Commands.REQUIRED_APIS) do
    if not ns.HasAPI(api) then missing[#missing + 1] = api end
  end
  add("Missing APIs: " .. (#missing > 0 and table.concat(missing, ", ") or "none"))
  local apiErr = sortedKeys(ns.diag.apiErrors)
  if #apiErr > 0 then add("API errors: " .. table.concat(apiErr, ", ")) end
  local rejected = sortedKeys(ns.diag.eventsRejected)
  if #rejected > 0 then add("Events rejected by client: " .. table.concat(rejected, ", ")) end
  add("Panel: shown " .. yesno(ns.UI.frame and ns.UI.frame:IsShown()) .. ", attached " .. yesno(ns.db.settings.attached) ..
    ", locked " .. yesno(ns.db.settings.locked) .. ", in combat " .. yesno(ns.InCombat()))
  -- The panel's own item requests; a verification run's requests are on its progress line.
  add("Item data requests pending (panel): " .. ns.Equipment.PendingCount())
  local missingVerify = {}
  for _, api in ipairs(Commands.VERIFY_APIS) do
    if not ns.HasAPI(api) then missingVerify[#missingVerify + 1] = api end
  end
  local q = ns.VerifyQueue
  add(string.format("Verification: queue %s (%d item IDs, %d names need an ID), saved runs %d%s, missing APIs: %s",
    tostring(q and q.generated), #ns.Collector.QueueIDs(), ns.Collector.WantedCount(), #(ns.db.evidence and ns.db.evidence.runs or {}),
    ns.Collector.Running() and ", run in progress" or "", #missingVerify > 0 and table.concat(missingVerify, ", ") or "none"))
  if ns.Collector.Running() then add("Verification run in progress: " .. ns.Collector.ProgressLine()) end
  for _, n in ipairs(ns.diag.notes) do add("Note: " .. n) end
  add("Recent errors: " .. #ns.diag.errors)
  if #ns.diag.errors > 0 then add("Last error: " .. ns.diag.errors[#ns.diag.errors]) end
  for i = math.max(1, #ns.diag.errors - 4), #ns.diag.errors do add("  " .. ns.diag.errors[i]) end
  return lines
end

local HELP = {
  "/pbis - show or hide the panel",
  "/pbis spec <name> - choose your specialization (e.g. /pbis spec shadow)",
  "/pbis spec auto - use the spec the client reports",
  "/pbis lock | unlock - lock or unlock the panel position",
  "/pbis reset - re-attach the panel beside the character window",
  "/pbis auto on|off - open the panel with the character window",
  "/pbis status - diagnostics",
  "/pbis validate - check the gear database",
  "/pbis debug - toggle debug messages",
  "/pbis verify - check every queued recommendation's item on this client",
  "/pbis verify <itemID or shift-clicked item link> - check specific items",
  "/pbis verify report | clear | stop - repeat the last summary / delete saved results / cancel (keeps results so far)",
  "/pbis verify progress - progress of the run in progress",
  "/pbis verify all - resolve every curated name without an ID and check every queued item, in one run",
  "/pbis resolve [from-to] - find client item IDs for curated items that have none yet",
  "/pbis find <item name> - item ID of an item this client has already seen",
}

function Commands.Handle(msg)
  msg = type(msg) == "string" and msg or ""
  local cmd, rest = msg:match("^%s*(%S*)%s*(.-)%s*$")
  cmd = (cmd or ""):lower()
  local settings = ns.db.settings

  if cmd == "" or cmd == "toggle" then
    ns.UI.Toggle()
  elseif cmd == "show" then
    ns.UI.Show()
  elseif cmd == "hide" then
    ns.UI.Hide(true)
  elseif cmd == "help" or cmd == "?" then
    for _, l in ipairs(HELP) do ns.Print(l) end
  elseif cmd == "spec" then
    if rest == "" then
      local s = ns.Player.state
      local names = {}
      for _, spec in ipairs(s.class and s.class.specs or {}) do names[#names + 1] = spec.key end
      ns.Print("spec: " .. tostring(s.specKey) .. " (" .. tostring(s.specSource) .. "). Options: " .. table.concat(names, ", ") .. ", auto")
    elseif rest:lower() == "auto" then
      ns.Player.SetSpec(nil)
      ns.Print("specialization set to automatic: " .. tostring(ns.Player.state.specKey))
    else
      local ok, why = ns.Player.SetSpec(rest)
      ns.Print(ok and ("specialization set to " .. ns.Player.state.spec.name) or why)
    end
  elseif cmd == "lock" or cmd == "unlock" then
    ns.UI.SetLocked(cmd == "lock")
    ns.Print("panel " .. (settings.locked and "locked" or "unlocked"))
  elseif cmd == "reset" then
    settings.attached = true
    settings.point = nil
    settings.scale = 1
    ns.UI.ApplyPosition()
    ns.Print("panel re-attached to the character window")
  elseif cmd == "auto" then
    local v = rest:lower()
    if v == "on" or v == "off" then settings.showWithCharacter = (v == "on") end
    ns.Print("open with character window: " .. (settings.showWithCharacter and "on" or "off"))
  elseif cmd == "status" then
    for _, l in ipairs(Commands.StatusLines()) do ns.Print(l) end
  elseif cmd == "validate" then
    local ok, errors, stats = ns.Schema.Validate(ns.GearDatabase)
    ns.Print(string.format("database %s: %d error(s), %d recommendations, %d alternatives",
      ok and "valid" or "INVALID", #errors, stats.recommendations, stats.alternatives))
    for i = 1, math.min(10, #errors) do ns.Print("  " .. errors[i]) end
    if #errors > 10 then ns.Print("  ... " .. (#errors - 10) .. " more") end
  elseif cmd == "verify" then
    local C = ns.Collector
    local sub = rest:lower()
    if sub == "stop" then
      ns.Print(Commands.StopMessage("verify"))
    elseif sub == "progress" then
      ns.Print("verify: " .. C.ProgressLine())
    elseif sub == "report" then
      for _, l in ipairs(C.lastSummary or { "verify: no run this session" }) do ns.Print(l) end
    elseif sub == "clear" then
      C.Clear()
      ns.Print("verify: saved results deleted")
    elseif sub == "all" then
      -- One bounded run: resolve every curated name without an ID, and check every queued ID.
      if C.WantedCount() == 0 then
        local started, info = C.Start(C.QueueIDs(), "queue")
        ns.Print(started and ("verify: no names need an ID; checking " .. info .. " queued item(s)...") or ("verify: " .. info))
      else
        local started, info = C.Resolve(nil, C.QueueIDs())
        ns.Print(started and string.format("verify: finding item IDs for %d curated name(s) and checking %d queued item(s); this can take a few minutes. /pbis verify progress shows progress, /pbis verify stop cancels (keeps results so far).",
          info, #C.QueueIDs()) or ("verify: " .. info))
      end
    else
      local ids, label = C.ParseIDs(rest), "manual"
      if rest == "" then ids, label = C.QueueIDs(), "queue" end
      local started, info = C.Start(ids, label)
      if started then
        local wanted = label == "queue" and C.WantedCount() or 0
        ns.Print("verify: checking " .. info .. " item(s) on this client..." ..
          (wanted > 0 and (" " .. wanted .. " curated name(s) have no item ID yet; /pbis verify all finds and checks them too.") or ""))
      else
        ns.Print("verify: " .. info)
      end
    end
  elseif cmd == "resolve" then
    local C = ns.Collector
    if rest:lower() == "stop" then
      ns.Print(Commands.StopMessage("resolve"))
    elseif rest:lower() == "progress" then
      ns.Print("resolve: " .. C.ProgressLine())
    else
      local ranges = C.ParseRanges(rest)
      if rest ~= "" and not ranges then
        ns.Print("usage: /pbis resolve [from-to ...], e.g. /pbis resolve 1-30000")
      else
        local started, info = C.Resolve(ranges)
        ns.Print(started and ("resolve: looking for " .. info .. " curated item name(s) on this client; this can take a few minutes. /pbis resolve stop cancels.")
          or ("resolve: " .. info))
      end
    end
  elseif cmd == "find" then
    if rest == "" then
      ns.Print("usage: /pbis find <exact item name>")
    else
      local id, name = ns.Collector.FindByName(rest)
      ns.Print(id and ("find: " .. name .. " = item " .. id .. " (now run /pbis verify " .. id .. ")")
        or ("find: '" .. rest .. "' is not in this client's item cache. Shift-click the item into /pbis verify instead."))
    end
  elseif cmd == "debug" then
    settings.debug = not settings.debug
    ns.Print("debug " .. (settings.debug and "on" or "off"))
  else
    ns.Print("unknown command '" .. cmd .. "'. Type /pbis help")
  end
end

_G.SLASH_POCKETBIS1 = "/pbis"
_G.SLASH_POCKETBIS2 = "/pocketbis"
_G.SlashCmdList = _G.SlashCmdList or {}
_G.SlashCmdList.POCKETBIS = function(msg)
  if not ns.loaded then return end
  if not ns.Safe("slash", Commands.Handle, msg) then ns.Print("command failed; see /pbis status") end
end
