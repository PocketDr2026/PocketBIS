-- PocketBIS: namespace, safe API access and diagnostics. Loads first.
-- Every client API call goes through ns.Call so that a missing function, an error
-- or a secret value yields nil (and a diagnostic entry) instead of a Lua error.
local ADDON_NAME, ns = ...

ns.name = ADDON_NAME or "PocketBIS"
ns.version = "0.2.0-dev"
ns.interface = 16001

ns.diag = {
  missingAPIs = {},   -- [apiPath] = true
  apiErrors = {},     -- [apiPath] = last error message
  errors = {},        -- ring buffer of recent addon errors
  eventsRegistered = {},
  eventsRejected = {},
  hooks = {},         -- [description] = true when installed
  notes = {},
}

local MAX_ERRORS = 20
local unpackFn = unpack or table.unpack

function ns.RecordError(where, msg)
  local list = ns.diag.errors
  list[#list + 1] = tostring(where) .. ": " .. tostring(msg)
  while #list > MAX_ERRORS do table.remove(list, 1) end
end

-- Resolve "C_Item.GetItemInfo" or "UnitClass" to a function without erroring.
local function resolve(path)
  local value = _G
  for part in string.gmatch(path, "[^%.]+") do
    if type(value) ~= "table" then return nil end
    value = value[part]
  end
  return value
end
ns.Resolve = resolve

function ns.HasAPI(path)
  return type(resolve(path)) == "function"
end

local function isSecret(v)
  local check = _G.issecretvalue
  if type(check) == "function" then
    local ok, secret = pcall(check, v)
    return ok and secret
  end
  return false
end

-- Packs results and replaces any secret value with nil.
local function scrub(ok, ...)
  if not ok then return false, ... end
  local n = select("#", ...)
  local out = { ... }
  for i = 1, n do
    if isSecret(out[i]) then out[i] = nil end
  end
  return true, n, out
end

-- ns.Call("C_Item.GetItemInfo", itemID) -> results or nil
function ns.Call(path, ...)
  local fn = resolve(path)
  if type(fn) ~= "function" then
    ns.diag.missingAPIs[path] = true
    return nil
  end
  local ok, n, out = scrub(pcall(fn, ...))
  if not ok then
    ns.diag.apiErrors[path] = tostring(n)
    return nil
  end
  return unpackFn(out, 1, n)
end

-- Run addon code protected; errors are recorded, never thrown into the client.
function ns.Safe(where, fn, ...)
  local ok, err = pcall(fn, ...)
  if not ok then ns.RecordError(where, err) end
  return ok
end

local PREFIX = "|cff66ccffPocketBIS|r: "

-- The only place the addon writes to chat. Called from slash commands and from
-- one-time notices; never from events or OnUpdate.
function ns.Print(msg)
  local frame = _G.DEFAULT_CHAT_FRAME
  if frame and frame.AddMessage then
    frame:AddMessage(PREFIX .. tostring(msg))
  end
end

function ns.Debug(msg)
  if ns.db and ns.db.settings and ns.db.settings.debug then
    ns.Print("|cff999999[debug]|r " .. tostring(msg))
  end
end

function ns.InCombat()
  return ns.Call("InCombatLockdown") and true or false
end

-- Simple publish/subscribe so data modules can notify the UI without knowing it.
local listeners = {}
function ns.On(message, fn)
  listeners[message] = listeners[message] or {}
  table.insert(listeners[message], fn)
end
function ns.Fire(message, ...)
  local list = listeners[message]
  if not list then return end
  for i = 1, #list do
    ns.Safe("listener " .. message, list[i], ...)
  end
end

_G.PocketBIS = ns -- exposed for /dump diagnostics only; other addons must not depend on it
