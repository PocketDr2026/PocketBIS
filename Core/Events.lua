-- PocketBIS: event handling. All handlers are wrapped in ns.Safe.
-- Events (DOC): ADDON_LOADED, PLAYER_LOGIN, PLAYER_ENTERING_WORLD, PLAYER_LEVEL_UP,
-- PLAYER_EQUIPMENT_CHANGED, PLAYER_REGEN_ENABLED, GET_ITEM_INFO_RECEIVED,
-- ITEM_DATA_LOAD_RESULT, PLAYER_TALENT_UPDATE, ACTIVE_TALENT_GROUP_CHANGED,
-- PLAYER_SPECIALIZATION_CHANGED, CHARACTER_POINTS_CHANGED.
local ADDON_NAME, ns = ...

local Events = {}
ns.Events = Events

local frame = CreateFrame("Frame")
ns.eventFrame = frame
local handlers = {}

local function register(event, fn)
  handlers[event] = fn
  local ok = pcall(frame.RegisterEvent, frame, event)
  if ok then
    ns.diag.eventsRegistered[event] = true
  else
    ns.diag.eventsRejected[event] = true -- unknown to this client build
  end
end

local function refreshPlayer() ns.Player.Refresh() end

register("ADDON_LOADED", function(name)
  if name == ADDON_NAME then
    ns.InitDB(_G.PocketBISDB)
    _G.PocketBISDB = ns.db
    ns.Recommend.ActivateDatabase(ns.GearDatabase)
    ns.loaded = true
  end
  -- Blizzard_UIPanels_Game (character window) may load after us.
  if ns.loaded then ns.CharacterHook.TryInstall() end
end)

register("PLAYER_LOGIN", function()
  ns.Player.Refresh()
  ns.UI.Create()
  ns.CharacterHook.TryInstall()
  if not ns.Recommend.valid then
    -- One-time notice: invalid data is never displayed.
    ns.Print("gear database failed validation; type /pbis validate for details.")
  end
end)

register("PLAYER_ENTERING_WORLD", function()
  refreshPlayer()
  ns.CharacterHook.TryInstall()
end)

register("PLAYER_LEVEL_UP", function(level)
  ns.Player.Refresh()
  -- UnitLevel can lag the event; the event's own level argument wins.
  if type(level) == "number" then
    ns.Player.state.level = level
    ns.Player.state.bracket = ns.C.BracketForLevel(level)
    ns.Fire("PLAYER_STATE")
  end
end)

register("PLAYER_EQUIPMENT_CHANGED", function() ns.Fire("EQUIPMENT") end)
register("GET_ITEM_INFO_RECEIVED", function(itemID) ns.Equipment.OnItemDataLoaded(itemID) end)
register("ITEM_DATA_LOAD_RESULT", function(itemID) ns.Equipment.OnItemDataLoaded(itemID) end)
register("PLAYER_TALENT_UPDATE", refreshPlayer)
register("ACTIVE_TALENT_GROUP_CHANGED", refreshPlayer)
register("PLAYER_SPECIALIZATION_CHANGED", function(unit)
  if unit == nil or unit == "player" then refreshPlayer() end
end)
register("CHARACTER_POINTS_CHANGED", refreshPlayer)
register("PLAYER_REGEN_ENABLED", function()
  if ns.CharacterHook.waitingForCombat then ns.CharacterHook.TryInstall() end
end)

frame:SetScript("OnEvent", function(_, event, ...)
  local fn = handlers[event]
  if fn then ns.Safe("event " .. event, fn, ...) end
end)

Events.handlers = handlers
