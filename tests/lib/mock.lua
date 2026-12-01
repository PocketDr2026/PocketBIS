-- Minimal mock of the WoW: Forever client for offline tests.
-- Only implements what PocketBIS uses; an unknown widget method raises an error so
-- the tests notice when the addon starts depending on something new.
Mock = {}

local KNOWN_EVENTS = {
  ADDON_LOADED = true, PLAYER_LOGIN = true, PLAYER_ENTERING_WORLD = true, PLAYER_LEVEL_UP = true,
  PLAYER_EQUIPMENT_CHANGED = true, PLAYER_REGEN_ENABLED = true, PLAYER_REGEN_DISABLED = true,
  GET_ITEM_INFO_RECEIVED = true, ITEM_DATA_LOAD_RESULT = true, PLAYER_TALENT_UPDATE = true,
  ACTIVE_TALENT_GROUP_CHANGED = true, PLAYER_SPECIALIZATION_CHANGED = true, CHARACTER_POINTS_CHANGED = true,
}
Mock.KNOWN_EVENTS = KNOWN_EVENTS

local SLOT_IDS = {
  AmmoSlot = 0, HeadSlot = 1, NeckSlot = 2, ShoulderSlot = 3, ShirtSlot = 4, ChestSlot = 5, WaistSlot = 6,
  LegsSlot = 7, FeetSlot = 8, WristSlot = 9, HandsSlot = 10, Finger0Slot = 11, Finger1Slot = 12,
  Trinket0Slot = 13, Trinket1Slot = 14, BackSlot = 15, MainHandSlot = 16, SecondaryHandSlot = 17,
  RangedSlot = 18, TabardSlot = 19,
}
Mock.SLOT_IDS = SLOT_IDS
local SLOT_FRAMES = {
  "CharacterHeadSlot", "CharacterNeckSlot", "CharacterShoulderSlot", "CharacterBackSlot", "CharacterChestSlot",
  "CharacterShirtSlot", "CharacterTabardSlot", "CharacterWristSlot", "CharacterHandsSlot", "CharacterWaistSlot",
  "CharacterLegsSlot", "CharacterFeetSlot", "CharacterFinger0Slot", "CharacterFinger1Slot",
  "CharacterTrinket0Slot", "CharacterTrinket1Slot", "CharacterMainHandSlot", "CharacterSecondaryHandSlot",
  "CharacterRangedSlot", "CharacterAmmoSlot",
}
Mock.SLOT_FRAMES = SLOT_FRAMES

-- ---------------------------------------------------------------- widgets
local function newRegion(client, kind, parent, name)
  local r = { __kind = kind, __parent = parent, __shown = true, __points = {}, __scripts = {}, __hooks = {},
              __events = {}, __level = 1, __strata = "MEDIUM", __name = name, __client = client }
  return r
end

local Region = {}
function Region:Show() local was = self:IsVisible(); self.__shown = true; if not was and self:IsVisible() then self:__fire("OnShow") end end
function Region:Hide() local was = self:IsVisible(); self.__shown = false; if was then self:__fire("OnHide") end end
function Region:IsShown() return self.__shown end
function Region:IsVisible()
  if not self.__shown then return false end
  if self.__parent then return self.__parent:IsVisible() end
  return true
end
function Region:SetShown(v) if v then self:Show() else self:Hide() end end
function Region:SetPoint(point, rel, relPoint, x, y)
  if type(rel) == "number" then rel, relPoint, x, y = nil, nil, rel, relPoint end
  self.__points[#self.__points + 1] = { point, rel or self.__parent, relPoint or point, x or 0, y or 0 }
end
function Region:ClearAllPoints() self.__points = {} end
function Region:GetPoint(i)
  local p = self.__points[i or 1]
  if not p then return nil end
  return p[1], p[2], p[3], p[4], p[5]
end
function Region:GetNumPoints() return #self.__points end
function Region:SetAllPoints(rel) self.__points = { { "ALL", rel or self.__parent } } end
function Region:SetWidth(w) self.__w = w end
function Region:SetHeight(h) self.__h = h end
function Region:SetSize(w, h) self.__w, self.__h = w, h end
function Region:GetWidth() return self.__w or 0 end
function Region:GetHeight() return self.__h or 0 end
function Region:GetParent() return self.__parent end
function Region:GetName() return self.__name end
function Region:__fire(script, ...)
  local fn = self.__scripts[script]
  if fn then fn(self, ...) end
  for _, h in ipairs(self.__hooks[script] or {}) do h(self, ...) end
  -- children visibility notifications
  if (script == "OnShow" or script == "OnHide") and self.__children then
    for _, c in ipairs(self.__children) do
      if c.__shown and c.__fire then c:__fire(script) end
    end
  end
end

local Frame = setmetatable({}, { __index = Region })
function Frame:SetScript(s, fn) self.__scripts[s] = fn end
function Frame:GetScript(s) return self.__scripts[s] end
function Frame:HookScript(s, fn)
  self.__hooks[s] = self.__hooks[s] or {}
  table.insert(self.__hooks[s], fn)
end
function Frame:RegisterEvent(e)
  if not KNOWN_EVENTS[e] then error("Attempt to register unknown event \"" .. tostring(e) .. "\"") end
  self.__events[e] = true
end
function Frame:UnregisterEvent(e) self.__events[e] = nil end
function Frame:SetFrameStrata(s) self.__strata = s end
function Frame:GetFrameStrata() return self.__strata end
function Frame:SetFrameLevel(l) self.__level = l end
function Frame:GetFrameLevel() return self.__level end
function Frame:SetToplevel(v) self.__toplevel = v end
function Frame:SetClampedToScreen(v) self.__clamped = v end
function Frame:SetMovable(v) self.__movable = v end
function Frame:EnableMouse(v) self.__mouse = v end
function Frame:RegisterForDrag(...) self.__drag = { ... } end
function Frame:SetScale(s) self.__scale = s end
function Frame:GetScale() return self.__scale or 1 end
function Frame:SetID(id) self.__id = id end
function Frame:GetID() return self.__id or 0 end
function Frame:StartMoving()
  if not self.__movable then error("frame is not movable") end
  self.__moving = true
end
function Frame:StopMovingOrSizing()
  if self.__moving then
    self.__moving = false
    -- Like the client: after moving, the frame is anchored to UIParent.
    local x, y = self.__client.dragTo[1], self.__client.dragTo[2]
    self.__points = { { "TOPLEFT", self.__client.env.UIParent, "BOTTOMLEFT", x, y } }
  end
end
function Frame:SetBackdrop(b) self.__backdrop = b end
function Frame:SetBackdropColor(...) self.__backdropColor = { ... } end
function Frame:CreateFontString(name, layer, template)
  local fs = setmetatable(newRegion(self.__client, "FontString", self, name), { __index = Mock.FontString })
  fs.__template = template
  return fs
end
function Frame:CreateTexture(name, layer)
  return setmetatable(newRegion(self.__client, "Texture", self, name), { __index = Mock.Texture })
end
-- Buttons
function Frame:SetText(t) self.__text = t end
function Frame:GetText() return self.__text end
function Frame:SetEnabled(v) self.__enabled = v and true or false end
function Frame:IsEnabled() return self.__enabled ~= false end
function Frame:LockHighlight() self.__lockedHL = true end
function Frame:UnlockHighlight() self.__lockedHL = false end
function Frame:Click(button)
  self:__fire("OnClick", button or "LeftButton", false)
end
-- Tooltip
function Frame:SetOwner(owner, anchor) self.__owner, self.__lines = owner, {}; self.__client.tooltipCalls[#self.__client.tooltipCalls + 1] = { "SetOwner", anchor } end
function Frame:AddLine(t) self.__lines = self.__lines or {}; table.insert(self.__lines, t) end
function Frame:SetInventoryItem(unit, slot) self.__client.tooltipCalls[#self.__client.tooltipCalls + 1] = { "SetInventoryItem", unit, slot } end
function Frame:SetItemByID(id) self.__client.tooltipCalls[#self.__client.tooltipCalls + 1] = { "SetItemByID", id } end
function Frame:SetHyperlink(l) self.__client.tooltipCalls[#self.__client.tooltipCalls + 1] = { "SetHyperlink", l } end
-- Chat
function Frame:AddMessage(msg) table.insert(self.__client.chat, msg) end

Mock.FontString = setmetatable({}, { __index = Region })
function Mock.FontString:SetText(t) self.__text = t end
function Mock.FontString:SetFormattedText(f, ...) self.__text = string.format(f, ...) end
function Mock.FontString:GetText() return self.__text end
function Mock.FontString:SetJustifyH(j) self.__justify = j end
function Mock.FontString:SetWordWrap(v) self.__wrap = v end
Mock.Texture = setmetatable({}, { __index = Region })
function Mock.Texture:SetTexture(t) self.__texture = t end
function Mock.Texture:GetTexture() return self.__texture end
function Mock.Texture:SetColorTexture(...) self.__color = { ... } end
function Mock.Texture:SetDesaturated(v) self.__desat = v end

-- Strict: unknown methods error (instead of silently returning nil).
local function strict(mt, kind)
  return setmetatable({}, { __index = function(_, k)
    local v = mt[k]
    if v == nil and type(k) == "string" and k:match("^%u") then
      error("mock " .. kind .. ": method '" .. k .. "' not implemented (is it a real widget API?)", 2)
    end
    return v
  end })
end
local StrictFrame = strict(Frame, "Frame")
Mock.FontString = strict(Mock.FontString, "FontString")
Mock.Texture = strict(Mock.Texture, "Texture")

local function newFrame(client, kind, name, parent, template)
  local f = setmetatable(newRegion(client, kind, parent, name), { __index = StrictFrame })
  f.__template = template
  if parent then
    parent.__children = parent.__children or {}
    table.insert(parent.__children, f)
  end
  table.insert(client.frames, f)
  if name then client.env[name] = f end
  return f
end

-- ---------------------------------------------------------------- client
-- opts: class, classID, level, faction, name, realm, equipment = {[slotID] = itemID},
--       items = {[itemID] = {name, quality, icon, itemLevel}}, uncached = {[itemID]=true},
--       specIndex, specName, specEnabled, combat, noCharacterFrame, secret = {value=true}
function Mock.NewClient(opts)
  opts = opts or {}
  local client = { opts = opts, frames = {}, chat = {}, timers = {}, tooltipCalls = {}, itemRequests = {},
                   dragTo = { 100, 500 }, alt = false, combat = opts.combat or false,
                   now = 1000, timerErrors = {} }
  local env = {}
  client.env = env
  for _, k in ipairs({ "pairs", "ipairs", "type", "tostring", "tonumber", "select", "pcall", "error", "next",
      "setmetatable", "getmetatable", "rawget", "rawset", "table", "string", "math", "assert" }) do
    env[k] = _G[k]
  end
  env.unpack = table.unpack
  env._G = env
  env.SlashCmdList = {}

  env.CreateFrame = function(kind, name, parent, template)
    return newFrame(client, kind, name, parent, template)
  end
  env.UIParent = newFrame(client, "Frame", "UIParent", nil)
  env.DEFAULT_CHAT_FRAME = newFrame(client, "Frame", "DEFAULT_CHAT_FRAME", env.UIParent)
  env.GameTooltip = newFrame(client, "GameTooltip", "GameTooltip", env.UIParent)
  env.GameTooltip.__shown = false

  if not opts.noCharacterFrame then Mock.CreateCharacterFrame(client) end

  local items = opts.items or {}
  local uncached = opts.uncached or {}
  local equipment = opts.equipment or {}
  local secret = opts.secret or {}

  env.issecretvalue = function(v) return secret[v] == true end
  env.UnitClass = function(u) return opts.className or "Priest", opts.class or "PRIEST", opts.classID or 5 end
  env.UnitLevel = function() return opts.level or 23 end
  env.UnitFactionGroup = function() local f = opts.faction or "Horde"; return f, f end
  env.UnitName = function() return opts.name or "Tester" end
  env.UnitSex = function() return 2 end
  env.GetRealmName = function() return opts.realm or "Realm" end
  env.GetBuildInfo = function() return "1.60.1", "70959", "Nov 17 2026", 16001 end
  env.InCombatLockdown = function() return client.combat end
  env.IsAltKeyDown = function() return client.alt end
  env.GetInventorySlotInfo = function(name)
    if opts.brokenSlotInfo then error("broken") end
    local id = SLOT_IDS[name]
    if id == nil then error("Invalid inventory slot") end
    return id
  end
  env.GetInventoryItemID = function(_, slot) return equipment[slot] end
  env.GetInventoryItemLink = function(_, slot)
    local id = equipment[slot]
    if not id then return nil end
    local it = items[id]
    return "|cffffffff|Hitem:" .. id .. "::::::::23:::::|h[" .. (it and it.name or "?") .. "]|h|r"
  end
  env.GetInventoryItemTexture = function(_, slot) local id = equipment[slot]; return id and items[id] and items[id].icon end
  env.GetInventoryItemQuality = function(_, slot) local id = equipment[slot]; return id and items[id] and items[id].quality end

  local function idOf(item)
    if type(item) == "number" then return item end
    local id = tonumber(tostring(item):match("item:(%d+)"))
    if id then return id end
    -- By name: like the client, only items whose data is cached answer.
    for itemID, it in pairs(items) do
      if it.name == item and not uncached[itemID] then return itemID end
    end
    return nil
  end
  env.C_Item = {
    GetItemInfo = function(item)
      local id = idOf(item)
      local it = id and items[id]
      if not it or uncached[id] then return nil end
      return it.name, "|Hitem:" .. id .. "|h[" .. it.name .. "]|h", it.quality, it.itemLevel, it.minLevel or 1,
             it.itemType or "Armor", it.itemSubType or "Cloth", 1, it.equipLoc or "INVTYPE_HEAD", it.icon, 100,
             it.classID or 4, it.subclassID or 1, it.bindType or 2, 0, nil, false, ""
    end,
    GetItemInfoInstant = function(item)
      local id = idOf(item)
      if not id then return nil end
      return id, "Armor", "Cloth", "INVTYPE_HEAD", items[id] and items[id].icon or 134400, 4, 1
    end,
    GetItemIconByID = function(id) return items[id] and items[id].icon or 134400 end,
    GetItemNameByID = function(id) if uncached[id] then return nil end return items[id] and items[id].name end,
    RequestLoadItemDataByID = function(id) table.insert(client.itemRequests, id) end,
    GetItemQualityColor = function(q) return 0.5, 0.25, 1, "ffa335ee" end,
    DoesItemExistByID = function(id) return items[id] ~= nil end,
    IsItemDataCachedByID = function(id) return items[id] ~= nil and not uncached[id] end,
    GetItemStats = function(link)
      local it = items[idOf(link)]
      return it and it.stats or {}
    end,
  }
  -- Tooltip data in the shape Forever's own UI reads: data.lines[i].leftText / leftColor.
  env.C_TooltipInfo = {
    GetItemByID = function(id)
      local it = items[id]
      if not it or uncached[id] then return nil end
      local lines = { { leftText = it.name, leftColor = { r = 1, g = 1, b = 1 } } }
      for _, l in ipairs(it.tooltip or {}) do
        lines[#lines + 1] = { leftText = l[1], leftColor = { r = l[2] or 1, g = l[3] or 1, b = l[4] or 1 } }
      end
      return { lines = lines }
    end,
  }
  env.date = function(fmt) return opts.date or "2026-11-21" end
  env.ITEM_MIN_LEVEL = "Requires Level %d"
  env.ITEM_CLASSES_ALLOWED = "Classes: %s"
  env.ITEM_RACES_ALLOWED = "Races: %s"
  env.C_Timer = { After = function(delay, fn) table.insert(client.timers, fn) end }
  env.GetTime = function() return client.now end
  env.C_SpecializationInfo = {
    IsSpecSelectionEnabled = function() return opts.specEnabled ~= false end,
    GetSpecialization = function() return opts.specIndex end,
    GetSpecializationInfo = function(i) return 100 + i, opts.specName end,
  }

  function client:RunTimers()
    local guard = 0
    while #self.timers > 0 and guard < 100 do
      guard = guard + 1
      local list = self.timers
      self.timers = {}
      for _, fn in ipairs(list) do fn() end
    end
  end
  -- Runs timer rounds like the real client: a callback error is reported (timerErrors)
  -- but does not stop the other callbacks. Each round advances the clock by 0.1 s.
  -- Unlike RunTimers it never stops silently: it returns the number of rounds run.
  function client:Pump(rounds)
    local n = 0
    while #self.timers > 0 and n < (rounds or 1000) do
      n = n + 1
      local list = self.timers
      self.timers = {}
      for _, fn in ipairs(list) do
        local good, err = pcall(fn)
        if not good then self.timerErrors[#self.timerErrors + 1] = tostring(err) end
      end
      self.now = self.now + 0.1
    end
    return n
  end
  function client:Fire(event, ...)
    if not KNOWN_EVENTS[event] then error("test fired unknown event " .. event) end
    for _, f in ipairs(self.frames) do
      if f.__events[event] and f.__scripts.OnEvent then f.__scripts.OnEvent(f, event, ...) end
    end
  end
  function client:Slash(msg) return env.SlashCmdList.POCKETBIS(msg) end
  function client:Uncache(id) uncached[id] = true end
  function client:Cache(id) uncached[id] = nil end
  function client:Equip(slot, id) equipment[slot] = id end
  return client
end

function Mock.CreateCharacterFrame(client)
  local env = client.env
  local cf = newFrame(client, "Frame", "CharacterFrame", env.UIParent)
  cf.__shown = false
  local pd = newFrame(client, "Frame", "PaperDollFrame", cf)
  for _, name in ipairs(SLOT_FRAMES) do
    local b = newFrame(client, "ItemButton", name, pd)
    b.__level = 3
    -- Blizzard's own click handler, to prove it still runs first.
    b:SetScript("OnClick", function(self, button) client.blizzardClicks = (client.blizzardClicks or 0) + 1 end)
  end
  return cf
end

-- Loads the addon files in TOC order into the client env, like the game does.
function Mock.LoadAddon(client, savedVariables)
  local env = client.env
  env.PocketBISDB = savedVariables
  local ns = {}
  for _, path in ipairs(TOC_FILES) do
    local chunk, err = load(FILES[path], "@" .. path, "t", env)
    if not chunk then error(err) end
    chunk("PocketBIS", ns)
  end
  client.ns = ns
  client:Fire("ADDON_LOADED", "PocketBIS")
  return ns
end

-- Full startup: load, login, entering world.
function Mock.Boot(opts, saved)
  local client = Mock.NewClient(opts)
  Mock.LoadAddon(client, saved)
  client:Fire("PLAYER_LOGIN")
  client:Fire("PLAYER_ENTERING_WORLD", true, false)
  client:RunTimers()
  return client, client.ns
end

-- Serializes a SavedVariables table to Lua source (like the client on logout).
function Mock.Serialize(v, indent)
  indent = indent or ""
  local t = type(v)
  if t == "string" then return string.format("%q", v) end
  if t == "number" or t == "boolean" or t == "nil" then return tostring(v) end
  if t ~= "table" then error("cannot serialize " .. t) end
  local keys = {}
  for k in pairs(v) do keys[#keys + 1] = k end
  table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
  local parts = { "{\n" }
  for _, k in ipairs(keys) do
    local ks = type(k) == "string" and string.format("[%q]", k) or ("[" .. tostring(k) .. "]")
    parts[#parts + 1] = indent .. "  " .. ks .. " = " .. Mock.Serialize(v[k], indent .. "  ") .. ",\n"
  end
  parts[#parts + 1] = indent .. "}"
  return table.concat(parts)
end

function Mock.Deserialize(src)
  return load("return " .. src, "=saved", "t", {})()
end
