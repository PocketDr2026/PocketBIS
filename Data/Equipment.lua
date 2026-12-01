-- PocketBIS: equipped items and item info.
-- APIs: GetInventorySlotInfo (DOC), GetInventoryItemID/Link/Texture/Quality (CAP),
-- C_Item.GetItemInfo / GetItemInfoInstant / GetItemIconByID / GetItemNameByID /
-- RequestLoadItemDataByID / GetItemQualityColor (DOC + CAP).
local _, ns = ...

local Equipment = {}
ns.Equipment = Equipment

local slotIDCache = {}
Equipment.slotIDFallbacks = {} -- [slotKey] = true when GetInventorySlotInfo did not answer

function Equipment.SlotID(slot)
  if slotIDCache[slot.key] then return slotIDCache[slot.key] end
  local id = ns.Call("GetInventorySlotInfo", slot.invName)
  if type(id) ~= "number" then
    id = slot.id
    Equipment.slotIDFallbacks[slot.key] = true
  end
  slotIDCache[slot.key] = id
  return id
end

local pending = {} -- [itemID] = true while waiting for item data

-- Returns a table describing an item; fields may be nil while the client loads data.
-- loaded = false means name/quality are not available yet (a refresh follows on
-- GET_ITEM_INFO_RECEIVED / ITEM_DATA_LOAD_RESULT).
function Equipment.ItemInfo(item)
  if item == nil then return nil end
  local info = { item = item }
  local name, link, quality, itemLevel, _, _, _, _, equipLoc, texture = ns.Call("C_Item.GetItemInfo", item)
  info.name, info.link, info.quality, info.itemLevel, info.equipLoc, info.icon = name, link, quality, itemLevel, equipLoc, texture
  local itemID, _, _, _, instantIcon = ns.Call("C_Item.GetItemInfoInstant", item)
  info.itemID = type(item) == "number" and item or itemID
  info.icon = info.icon or instantIcon
  if not info.icon and info.itemID then info.icon = ns.Call("C_Item.GetItemIconByID", info.itemID) end
  if not info.name and info.itemID then info.name = ns.Call("C_Item.GetItemNameByID", info.itemID) end
  info.loaded = info.name ~= nil
  if not info.loaded and info.itemID and not pending[info.itemID] then
    pending[info.itemID] = true
    ns.Call("C_Item.RequestLoadItemDataByID", info.itemID)
  end
  return info
end

function Equipment.OnItemDataLoaded(itemID)
  if itemID and pending[itemID] then
    pending[itemID] = nil
    ns.Fire("ITEM_DATA")
  end
end

function Equipment.PendingCount()
  local n = 0
  for _ in pairs(pending) do n = n + 1 end
  return n
end

-- Currently equipped item in a slot, or nil when empty.
function Equipment.Equipped(slot)
  local slotID = Equipment.SlotID(slot)
  local itemID = ns.Call("GetInventoryItemID", "player", slotID)
  if not itemID then return nil end
  local link = ns.Call("GetInventoryItemLink", "player", slotID)
  local info = Equipment.ItemInfo(link or itemID) or {}
  info.itemID = itemID
  info.slotID = slotID
  info.link = info.link or link
  info.icon = ns.Call("GetInventoryItemTexture", "player", slotID) or info.icon
  info.quality = info.quality or ns.Call("GetInventoryItemQuality", "player", slotID)
  return info
end

-- "|cffRRGGBB" for an item quality, or nil.
function Equipment.QualityColor(quality)
  if type(quality) ~= "number" then return nil end
  local r, g, b, hex = ns.Call("C_Item.GetItemQualityColor", quality)
  if type(hex) == "string" and #hex == 8 then return "|c" .. hex end
  if type(r) == "number" and type(g) == "number" and type(b) == "number" then
    return string.format("|cff%02x%02x%02x", math.floor(r * 255 + 0.5), math.floor(g * 255 + 0.5), math.floor(b * 255 + 0.5))
  end
  return nil
end
