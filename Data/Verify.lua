-- PocketBIS: recommendation verification rules. Pure Lua with no client API calls.
-- The same file runs in game (/pbis verify) and offline (tools/pbis-data.js), so a
-- recommendation passes or fails for exactly the same reasons in both places.
--
-- Input "facts" are what the WoW: Forever client reported for one item ID to one
-- observing character (collected by Data/Collector.lua):
--   { itemID, exists, loaded, name, quality, itemLevel, minLevel, equipLoc, classID,
--     subclassID, bindType, tooltip = { { text, r, g, b }, ... },
--     observer = { class, classLocal, faction, level, build, date } }
-- A recommendation is only "verified" when every check passes on client facts.
local _, ns = ...

local Verify = {}
ns.Verify = Verify

-- Inventory types (C_Item.GetItemInfo itemEquipLoc) accepted per PocketBIS slot.
Verify.SLOT_EQUIPLOCS = {
  Head = { INVTYPE_HEAD = true },
  Neck = { INVTYPE_NECK = true },
  Shoulder = { INVTYPE_SHOULDER = true },
  Back = { INVTYPE_CLOAK = true },
  Chest = { INVTYPE_CHEST = true, INVTYPE_ROBE = true },
  Wrist = { INVTYPE_WRIST = true },
  Hands = { INVTYPE_HAND = true },
  Waist = { INVTYPE_WAIST = true },
  Legs = { INVTYPE_LEGS = true },
  Feet = { INVTYPE_FEET = true },
  Finger0 = { INVTYPE_FINGER = true },
  Finger1 = { INVTYPE_FINGER = true },
  Trinket0 = { INVTYPE_TRINKET = true },
  Trinket1 = { INVTYPE_TRINKET = true },
  MainHand = { INVTYPE_WEAPON = true, INVTYPE_2HWEAPON = true, INVTYPE_WEAPONMAINHAND = true },
  SecondaryHand = { INVTYPE_WEAPONOFFHAND = true, INVTYPE_SHIELD = true, INVTYPE_HOLDABLE = true },
  Ranged = { INVTYPE_RANGED = true, INVTYPE_RANGEDRIGHT = true, INVTYPE_THROWN = true, INVTYPE_RELIC = true },
}
-- A one-hand weapon in the off hand needs dual wield, which the client must confirm.
Verify.OFFHAND_NEEDS_DUAL_WIELD = { INVTYPE_WEAPON = true }

-- enUS client strings, used only when a run did not record the client's own.
Verify.FALLBACK_FORMATS = {
  ITEM_MIN_LEVEL = "Requires Level %d",
  ITEM_CLASSES_ALLOWED = "Classes: %s",
  ITEM_RACES_ALLOWED = "Races: %s",
  ITEM_REQ_REPUTATION = "Requires %s - %s",
  ITEM_REQ_SKILL = "Requires %s",
}

-- "Requires Level %d" -> "^Requires Level (%d+)$"
function Verify.FormatToPattern(fmt)
  if type(fmt) ~= "string" then return nil end
  local p = fmt:gsub("%%%d?%$?[ds]", "\1")
  p = p:gsub("([%^%$%(%)%%%.%[%]%*%+%-%?])", "%%%1")
  p = p:gsub("\1", "(.+)")
  return "^" .. p .. "$"
end

local function isRed(line)
  return type(line.r) == "number" and line.r > 0.9 and (line.g or 1) < 0.3 and (line.b or 1) < 0.3
end

-- Classify the client's tooltip lines into requirement kinds.
function Verify.TooltipRequirements(facts, formats)
  formats = formats or {}
  local pats = {}
  for key, fallback in pairs(Verify.FALLBACK_FORMATS) do
    pats[key] = Verify.FormatToPattern(formats[key] or fallback)
  end
  local out = { red = {}, classes = nil, races = nil, reputation = nil, minLevelText = nil }
  for i, line in ipairs(type(facts.tooltip) == "table" and facts.tooltip or {}) do
    local text = type(line.text) == "string" and line.text or ""
    local kind = "other"
    if i == 1 then
      kind = "name"
    elseif text:match(pats.ITEM_MIN_LEVEL) then
      kind = "level"; out.minLevelText = tonumber(text:match(pats.ITEM_MIN_LEVEL))
    elseif text:match(pats.ITEM_CLASSES_ALLOWED) then
      kind = "classes"; out.classes = text:match(pats.ITEM_CLASSES_ALLOWED)
    elseif text:match(pats.ITEM_RACES_ALLOWED) then
      kind = "races"; out.races = text:match(pats.ITEM_RACES_ALLOWED)
    elseif text:match(pats.ITEM_REQ_REPUTATION) then
      kind = "reputation"; out.reputation = text
    end
    if isRed(line) and kind ~= "name" then out.red[#out.red + 1] = { kind = kind, text = text } end
  end
  return out
end

local function check(list, id, result, detail)
  list[#list + 1] = { id = id, result = result, detail = detail }
end

local function listHas(csv, word)
  if type(csv) ~= "string" or type(word) ~= "string" then return false end
  for part in csv:gmatch("[^,]+") do
    if part:match("^%s*(.-)%s*$") == word then return true end
  end
  return false
end

-- Evaluate one candidate against every observation of its item.
-- candidate = { class, faction, bracket = { id, min, max }, slot, itemID, name, source, citations }
-- observations = list of facts (any characters); formats = client tooltip format strings.
-- Returns { status = "verified"|"failed"|"pending", checks = { {id, result, detail} } }
-- where result is "pass", "fail", "warn" (passes, but worth reading) or "pending".
function Verify.Evaluate(candidate, observations, formats)
  local checks = {}
  observations = observations or {}
  local seen, present = nil, false
  for _, f in ipairs(observations) do
    if f.exists == false and seen == nil then seen = f end
    if f.exists and f.loaded then present = true; seen = f end
  end

  -- 1. Item exists on the client and its data loaded.
  if type(candidate.itemID) ~= "number" then
    check(checks, "itemID", "pending", "no item ID yet")
  elseif #observations == 0 then
    check(checks, "itemID", "pending", "not checked on the client yet (/pbis verify)")
  elseif not present then
    if seen and seen.exists == false then
      check(checks, "itemID", "fail", "item " .. candidate.itemID .. " does not exist on this client")
    else
      check(checks, "itemID", "pending", "client did not load item data; retry /pbis verify")
    end
  else
    check(checks, "itemID", "pass", "exists on client build " .. tostring(seen.observer and seen.observer.build))
  end

  local f = present and seen or nil
  local function needFacts(id)
    if not f then check(checks, id, "pending", "needs client facts"); return false end
    return true
  end

  -- 2. Name matches what the client calls this item ID.
  if needFacts("name") then
    if f.name == candidate.name then
      check(checks, "name", "pass", f.name)
    else
      check(checks, "name", "fail", "client name is '" .. tostring(f.name) .. "', curated name is '" .. tostring(candidate.name) .. "'")
    end
  end

  -- 3. Equipment slot.
  if needFacts("slot") then
    local allowed = Verify.SLOT_EQUIPLOCS[candidate.slot]
    if not allowed then
      check(checks, "slot", "fail", "unknown slot " .. tostring(candidate.slot))
    elseif allowed[f.equipLoc] then
      check(checks, "slot", "pass", tostring(f.equipLoc))
    elseif candidate.slot == "SecondaryHand" and Verify.OFFHAND_NEEDS_DUAL_WIELD[f.equipLoc] then
      check(checks, "slot", "warn", "one-hand weapon in the off hand: needs dual wield")
    else
      check(checks, "slot", "fail", tostring(f.equipLoc) .. " cannot go in " .. candidate.slot)
    end
  end

  -- 4. Required level fits the bracket.
  local req = f and Verify.TooltipRequirements(f, formats) or nil
  if needFacts("level") then
    local minLevel = type(f.minLevel) == "number" and f.minLevel or req.minLevelText
    local b = candidate.bracket or {}
    if type(minLevel) ~= "number" or type(b.max) ~= "number" then
      check(checks, "level", "pending", "required level unknown")
    elseif minLevel > b.max then
      check(checks, "level", "fail", "requires level " .. minLevel .. ", above bracket " .. tostring(b.id))
    elseif minLevel == 0 and not req.minLevelText then
      -- Forever has reported 0 with no "Requires Level" line for items that likely had one.
      check(checks, "level", "warn", "client reports no level requirement (required level 0, none in the tooltip)")
    elseif type(b.min) == "number" and minLevel > b.min then
      check(checks, "level", "warn", "requires level " .. minLevel .. " (usable from " .. minLevel .. " within " .. tostring(b.id) .. ")")
    else
      check(checks, "level", "pass", "requires level " .. minLevel)
    end
  end

  -- 5. Class can use it: needs an observation by a character of that class.
  if needFacts("class") then
    local own = nil
    for _, o in ipairs(observations) do
      if o.loaded and o.observer and o.observer.class == candidate.class then own = o end
    end
    if not own then
      check(checks, "class", "pending", "verify on a " .. tostring(candidate.class) .. " character")
    else
      local r = Verify.TooltipRequirements(own, formats)
      local bad = nil
      for _, line in ipairs(r.red) do
        if line.kind ~= "level" and line.kind ~= "reputation" and line.kind ~= "races" then bad = line.text; break end
      end
      if r.classes and not listHas(r.classes, own.observer.classLocal) then
        check(checks, "class", "fail", "restricted to " .. r.classes)
      elseif bad then
        check(checks, "class", "fail", "client marks a requirement unmet: " .. bad)
      else
        check(checks, "class", "pass", "usable by " .. tostring(own.observer.classLocal or own.observer.class))
      end
    end
  end

  -- 6. Faction.
  local srcFaction = type(candidate.source) == "table" and candidate.source.faction or nil
  if srcFaction and candidate.faction ~= "Both" and srcFaction ~= candidate.faction then
    check(checks, "faction", "fail", "source is " .. srcFaction .. " only")
  elseif srcFaction and candidate.faction == "Both" then
    check(checks, "faction", "fail", "source is " .. srcFaction .. " only; cannot be listed for Both")
  elseif needFacts("faction") then
    local factions = candidate.faction == "Both" and { "Alliance", "Horde" } or { candidate.faction }
    local result, detail = "pass", nil
    for _, want in ipairs(factions) do
      local obs = nil
      for _, o in ipairs(observations) do
        if o.loaded and o.observer and o.observer.faction == want then obs = o end
      end
      if not obs then
        result, detail = "pending", "verify on a " .. want .. " character"
        break
      end
      local r = Verify.TooltipRequirements(obs, formats)
      for _, line in ipairs(r.red) do
        if line.kind == "races" then result, detail = "fail", want .. " cannot use it: " .. line.text end
      end
      if result == "fail" then break end
      detail = (detail and detail .. ", " or "usable by ") .. want
    end
    check(checks, "faction", result, detail)
  end
  if req and req.reputation then check(checks, "reputation", "warn", req.reputation) end

  -- 7. Acquisition source is recorded and cited (the client cannot confirm drops).
  local src = candidate.source
  local cites = type(candidate.citations) == "table" and candidate.citations or {}
  local cited = 0
  for _, c in ipairs(cites) do
    if type(c) == "table" and type(c.url) == "string" and type(c.checked) == "string" then cited = cited + 1 end
  end
  if type(src) ~= "table" or not ns.C.SOURCE_TYPES[src.type] then
    check(checks, "source", "pending", "no acquisition source recorded")
  elseif cited == 0 then
    check(checks, "source", "pending", "source has no citation")
  else
    check(checks, "source", "pass", src.type .. " (" .. cited .. " citation" .. (cited > 1 and "s" or "") .. ")")
  end

  local status = "verified"
  for _, c in ipairs(checks) do
    if c.result == "fail" then status = "failed"; break end
    if c.result == "pending" then status = "pending" end
  end
  return { status = status, checks = checks }
end
