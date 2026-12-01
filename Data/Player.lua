-- PocketBIS: player class, level, faction and specialization.
-- APIs: UnitClass, UnitLevel, UnitFactionGroup (DOC + CAP);
-- C_SpecializationInfo.GetSpecialization / GetSpecializationInfo / IsSpecSelectionEnabled
-- (DOC; used the same way by Forever's Camelot PaperDollFrame_SetLevel, SRC).
local _, ns = ...

local Player = {}
ns.Player = Player

Player.state = {}

local function normalize(s)
  return type(s) == "string" and s:lower():gsub("[^%a]", "") or nil
end

-- Spec the client reports (talent tree with the most points), mapped to our spec key.
-- Only a suggestion: the manual choice always wins.
function Player.DetectClientSpec(class, classID)
  if not class then return nil end
  if classID and ns.HasAPI("C_SpecializationInfo.IsSpecSelectionEnabled") then
    if not ns.Call("C_SpecializationInfo.IsSpecSelectionEnabled", classID) then return nil end
  end
  local index = ns.Call("C_SpecializationInfo.GetSpecialization")
  if type(index) ~= "number" or index < 1 then return nil end
  local sex = ns.Call("UnitSex", "player")
  local _, specName = ns.Call("C_SpecializationInfo.GetSpecializationInfo", index, false, false, nil, sex)
  local wanted = normalize(specName)
  if wanted then
    for _, spec in ipairs(class.specs) do
      if normalize(spec.name) == wanted then return spec.key, "client:name" end
    end
  end
  -- Name unknown or localized differently: fall back to tab order (GAME TEST PENDING).
  if class.specs[index] then return class.specs[index].key, "client:index" end
  return nil
end

function Player.Refresh()
  local s = Player.state
  local _, classToken, classID = ns.Call("UnitClass", "player")
  s.classToken = classToken
  s.classID = classID
  s.class = classToken and ns.C.CLASS_BY_TOKEN[classToken] or nil
  s.level = ns.Call("UnitLevel", "player")
  local faction = ns.Call("UnitFactionGroup", "player")
  s.faction = (faction == "Alliance" or faction == "Horde") and faction or nil
  s.rawFaction = faction
  s.bracket = ns.C.BracketForLevel(s.level)

  local clientSpec, how = Player.DetectClientSpec(s.class, classID)
  s.clientSpec, s.clientSpecHow = clientSpec, how

  local char = ns.CharDB()
  local manual = char.spec
  if manual and s.class and not s.class.specByKey[manual] then
    manual = nil
    char.spec = nil -- saved spec does not belong to this class (e.g. renamed character)
  end
  if manual then
    s.specKey, s.specSource = manual, "manual"
  elseif clientSpec then
    s.specKey, s.specSource = clientSpec, "suggested"
  else
    s.specKey, s.specSource = nil, "none"
  end
  s.spec = s.class and s.specKey and s.class.specByKey[s.specKey] or nil
  ns.Fire("PLAYER_STATE")
  return s
end

-- Set or clear the manual spec. Returns true on success, false + reason.
function Player.SetSpec(specKey)
  local s = Player.state
  if not s.class then return false, "class not detected yet" end
  if specKey == nil then
    ns.CharDB().spec = nil
    Player.Refresh()
    return true
  end
  local key = normalize(specKey)
  for _, spec in ipairs(s.class.specs) do
    if spec.key == key or normalize(spec.name) == key then
      ns.CharDB().spec = spec.key
      Player.Refresh()
      return true
    end
  end
  return false, "unknown specialization for " .. s.class.name .. ": " .. tostring(specKey)
end

function Player.Describe()
  local s = Player.state
  local parts = {}
  parts[#parts + 1] = s.spec and s.spec.name or "No spec"
  parts[#parts + 1] = s.class and s.class.name or ("unknown class " .. tostring(s.classToken))
  parts[#parts + 1] = "- level " .. tostring(s.level or "?")
  parts[#parts + 1] = "- " .. (s.faction or tostring(s.rawFaction or "unknown faction"))
  return table.concat(parts, " ")
end
