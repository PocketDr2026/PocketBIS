-- PocketBIS: SavedVariables (PocketBISDB), defaults and migrations.
local _, ns = ...

ns.DB_VERSION = 1

local DEFAULT_SETTINGS = {
  showWithCharacter = true, -- open the panel together with the character window
  attached = true,          -- anchored beside the character window (false = free position)
  locked = false,           -- when locked the panel cannot be dragged
  point = nil,              -- { point, relativePoint, x, y } relative to UIParent when detached
  scale = 1,
  hoverPreview = true,      -- hovering a character slot previews it
  debug = false,
}

local function copyDefaults(target, defaults)
  for k, v in pairs(defaults) do
    if target[k] == nil then
      if type(v) == "table" then
        target[k] = {}
        copyDefaults(target[k], v)
      else
        target[k] = v
      end
    end
  end
end

local migrations = {
  -- [toVersion] = function(db) ... end
}

-- Initialise or repair the saved table. Accepts a table (or nil) and returns the db.
function ns.InitDB(saved)
  local db = type(saved) == "table" and saved or {}
  if type(db.dbVersion) ~= "number" then db.dbVersion = ns.DB_VERSION end
  if db.dbVersion > ns.DB_VERSION then
    -- Saved by a newer PocketBIS: keep the data, but don't let migrations touch it.
    ns.diag.notes[#ns.diag.notes + 1] = "SavedVariables are from a newer PocketBIS (v" .. db.dbVersion .. ")"
  else
    for v = db.dbVersion + 1, ns.DB_VERSION do
      if migrations[v] then ns.Safe("migration " .. v, migrations[v], db) end
      db.dbVersion = v
    end
  end
  if type(db.settings) ~= "table" then db.settings = {} end
  copyDefaults(db.settings, DEFAULT_SETTINGS)
  if type(db.characters) ~= "table" then db.characters = {} end
  -- Client item facts from /pbis verify, read offline by tools/pbis-data.js ingest.
  if type(db.evidence) ~= "table" then db.evidence = {} end
  if type(db.evidence.runs) ~= "table" then db.evidence.runs = {} end
  ns.db = db
  return db
end

function ns.CharacterKey()
  local name = ns.Call("UnitName", "player") or "Unknown"
  local realm = ns.Call("GetRealmName") or "Unknown"
  return name .. "-" .. realm
end

-- Per-character settings (the manually chosen specialization lives here).
function ns.CharDB()
  if not ns.db then return {} end
  local key = ns.CharacterKey()
  local c = ns.db.characters[key]
  if type(c) ~= "table" then
    c = {}
    ns.db.characters[key] = c
  end
  return c
end

function ns.ResetSettings()
  if not ns.db then return end
  ns.db.settings = {}
  copyDefaults(ns.db.settings, DEFAULT_SETTINGS)
end

ns.DEFAULT_SETTINGS = DEFAULT_SETTINGS
