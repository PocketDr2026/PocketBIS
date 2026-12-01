-- PocketBIS: gear database validator. Pure Lua, no client API, so it runs
-- identically in-game (/pbis validate) and in the offline tests.
local _, ns = ...

local Schema = {}
ns.Schema = Schema

Schema.SUPPORTED_VERSION = 1
Schema.MAX_ERRORS = 200

local function isPositiveInt(v)
  return type(v) == "number" and v > 0 and v == math.floor(v) and v < 2 ^ 31
end

local function isNonEmptyString(v)
  return type(v) == "string" and v:match("%S") ~= nil
end

local function isDate(v)
  if type(v) ~= "string" then return false end
  local y, m, d = v:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)$")
  if not y then return false end
  m, d = tonumber(m), tonumber(d)
  return m >= 1 and m <= 12 and d >= 1 and d <= 31
end

local function validateSource(src, path, err)
  local C = ns.C
  if type(src) ~= "table" then return err(path, "source must be a table") end
  local def = C.SOURCE_TYPES[src.type]
  if not def then return err(path .. ".type", "unknown source type '" .. tostring(src.type) .. "'") end
  local allowed = { type = true }
  for _, f in ipairs(def.required) do
    allowed[f] = true
    if not isNonEmptyString(src[f]) then err(path .. "." .. f, "required for source type " .. src.type) end
  end
  for _, f in ipairs(def.optional) do allowed[f] = true end
  for k, v in pairs(src) do
    if not allowed[k] then
      err(path .. "." .. tostring(k), "field not allowed for source type " .. src.type)
    elseif k ~= "type" then
      if C.NUMERIC_SOURCE_FIELDS[k] then
        if type(v) ~= "number" then err(path .. "." .. k, "must be a number") end
        if k == "dropRate" and type(v) == "number" and (v <= 0 or v > 100) then
          err(path .. "." .. k, "dropRate must be a percentage in (0, 100]")
        end
      elseif k == "faction" then
        if v ~= "Alliance" and v ~= "Horde" then err(path .. "." .. k, "must be Alliance or Horde") end
      elseif not isNonEmptyString(v) then
        err(path .. "." .. k, "must be a non-empty string")
      end
    end
  end
end

local ITEM_FIELDS = { itemID = true, name = true, source = true, sourceRef = true, verified = true, note = true, alternatives = true }
local ALT_FIELDS = { itemID = true, name = true, source = true, sourceRef = true, note = true }

local function validateItem(item, path, err, sources, isAlt)
  if type(item) ~= "table" then return err(path, "must be a table") end
  local fields = isAlt and ALT_FIELDS or ITEM_FIELDS
  for k in pairs(item) do
    if not fields[k] then err(path .. "." .. tostring(k), "unknown field") end
  end
  if not isPositiveInt(item.itemID) then err(path .. ".itemID", "must be a positive integer item ID") end
  if not isNonEmptyString(item.name) then err(path .. ".name", "must be a non-empty string") end
  validateSource(item.source, path .. ".source", err)
  if not isAlt or item.sourceRef ~= nil then
    if not isNonEmptyString(item.sourceRef) then
      err(path .. ".sourceRef", "must name an entry in sources")
    elseif not sources[item.sourceRef] then
      err(path .. ".sourceRef", "unknown source reference '" .. item.sourceRef .. "'")
    end
  end
  if not isAlt and not isDate(item.verified) then err(path .. ".verified", "must be a YYYY-MM-DD date") end
  if item.note ~= nil and not isNonEmptyString(item.note) then err(path .. ".note", "must be a non-empty string") end
  if not isAlt and item.alternatives ~= nil then
    if type(item.alternatives) ~= "table" then
      err(path .. ".alternatives", "must be a list")
    else
      local n = #item.alternatives
      for k in pairs(item.alternatives) do
        if type(k) ~= "number" or k < 1 or k > n or k ~= math.floor(k) then
          err(path .. ".alternatives", "must be a list (array) without gaps")
          break
        end
      end
      for i = 1, n do
        local alt = item.alternatives[i]
        validateItem(alt, path .. ".alternatives[" .. i .. "]", err, sources, true)
        if type(alt) == "table" and alt.itemID == item.itemID then
          err(path .. ".alternatives[" .. i .. "]", "alternative repeats the recommended item")
        end
      end
    end
  end
end

-- Returns ok (bool), errors (list of strings), stats (table).
function Schema.Validate(db)
  local C = ns.C
  local errors = {}
  local stats = { recommendations = 0, alternatives = 0, classes = 0, specs = 0 }
  local function err(path, msg)
    if #errors < Schema.MAX_ERRORS then errors[#errors + 1] = path .. ": " .. msg end
  end

  if type(db) ~= "table" then
    err("db", "database must be a table")
    return false, errors, stats
  end
  if db.schemaVersion ~= Schema.SUPPORTED_VERSION then
    err("schemaVersion", "expected " .. Schema.SUPPORTED_VERSION .. ", got " .. tostring(db.schemaVersion))
    return false, errors, stats
  end
  if not isNonEmptyString(db.dataVersion) then err("dataVersion", "must be a non-empty string") end
  for k in pairs(db) do
    if k ~= "schemaVersion" and k ~= "dataVersion" and k ~= "sources" and k ~= "entries" then
      err(tostring(k), "unknown top-level field")
    end
  end

  local sources = type(db.sources) == "table" and db.sources or {}
  if type(db.sources) ~= "table" then err("sources", "must be a table") end
  for ref, s in pairs(sources) do
    local p = "sources." .. tostring(ref)
    if type(s) ~= "table" then
      err(p, "must be a table")
    else
      if not isNonEmptyString(s.name) then err(p .. ".name", "required") end
      if not isNonEmptyString(s.license) then err(p .. ".license", "required: state the permission to use this data") end
      if not isDate(s.retrieved) then err(p .. ".retrieved", "must be a YYYY-MM-DD date") end
    end
  end

  if type(db.entries) ~= "table" then
    err("entries", "must be a table")
    return #errors == 0, errors, stats
  end

  for classToken, specs in pairs(db.entries) do
    local cp = "entries." .. tostring(classToken)
    local class = C.CLASS_BY_TOKEN[classToken]
    if not class then
      err(cp, "unknown class token")
    elseif type(specs) ~= "table" then
      err(cp, "must be a table")
    else
      stats.classes = stats.classes + 1
      for specKey, factions in pairs(specs) do
        local sp = cp .. "." .. tostring(specKey)
        if not class.specByKey[specKey] then
          err(sp, "unknown specialization for " .. classToken)
        elseif type(factions) ~= "table" then
          err(sp, "must be a table")
        else
          stats.specs = stats.specs + 1
          for faction, brackets in pairs(factions) do
            local fp = sp .. "." .. tostring(faction)
            if not C.FACTION_KEYS[faction] then
              err(fp, "faction must be Alliance, Horde or Both")
            elseif type(brackets) ~= "table" then
              err(fp, "must be a table")
            else
              for bracketID, slots in pairs(brackets) do
                local bp = fp .. "." .. tostring(bracketID)
                if not C.BRACKET_BY_ID[bracketID] then
                  err(bp, "unknown level bracket")
                elseif type(slots) ~= "table" then
                  err(bp, "must be a table")
                else
                  for slotKey, item in pairs(slots) do
                    local ip = bp .. "." .. tostring(slotKey)
                    local slot = C.SLOT_BY_KEY[slotKey]
                    if not slot then
                      err(ip, "unknown slot")
                    elseif not slot.tracked then
                      err(ip, "slot is not tracked by PocketBIS")
                    else
                      local before = #errors
                      validateItem(item, ip, err, sources, false)
                      if #errors == before then
                        stats.recommendations = stats.recommendations + 1
                        stats.alternatives = stats.alternatives + (type(item.alternatives) == "table" and #item.alternatives or 0)
                      end
                      if faction ~= "Both" and type(specs[specKey].Both) == "table"
                        and type(specs[specKey].Both[bracketID]) == "table"
                        and specs[specKey].Both[bracketID][slotKey] ~= nil then
                        err(ip, "slot is defined for both " .. faction .. " and Both")
                      end
                    end
                  end
                end
              end
            end
          end
        end
      end
    end
  end

  return #errors == 0, errors, stats
end

-- Coverage of the full matrix: 9 classes x 3 specs x 2 factions x brackets x tracked slots.
function Schema.Coverage(db)
  local C = ns.C
  local total, filled = 0, 0
  local entries = type(db) == "table" and type(db.entries) == "table" and db.entries or {}
  for _, class in ipairs(C.CLASSES) do
    for _, spec in ipairs(class.specs) do
      for _, faction in ipairs(C.FACTIONS) do
        for _, bracket in ipairs(C.BRACKETS) do
          for _, slot in ipairs(C.TRACKED_SLOTS) do
            total = total + 1
            if ns.Recommend and ns.Recommend.Lookup(db, class.token, spec.key, faction, bracket.id, slot.key).status == "ok" then
              filled = filled + 1
            end
          end
        end
      end
    end
  end
  return filled, total
end
