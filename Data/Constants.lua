-- PocketBIS: static definitions. No item data lives here.
-- Class tokens are the classFilename values returned by UnitClass (DOC).
-- Specializations are the three talent trees of each class; order matches the
-- in-game talent tab order and is only used to suggest a spec (see Data\Player.lua).
local _, ns = ...

local C = {}
ns.C = C

C.CLASSES = {
  { token = "WARRIOR", name = "Warrior", specs = {
      { key = "arms", name = "Arms" }, { key = "fury", name = "Fury" }, { key = "protection", name = "Protection" } } },
  { token = "PALADIN", name = "Paladin", specs = {
      { key = "holy", name = "Holy" }, { key = "protection", name = "Protection" }, { key = "retribution", name = "Retribution" } } },
  { token = "HUNTER", name = "Hunter", specs = {
      { key = "beastmastery", name = "Beast Mastery" }, { key = "marksmanship", name = "Marksmanship" }, { key = "survival", name = "Survival" } } },
  { token = "ROGUE", name = "Rogue", specs = {
      { key = "assassination", name = "Assassination" }, { key = "combat", name = "Combat" }, { key = "subtlety", name = "Subtlety" } } },
  { token = "PRIEST", name = "Priest", specs = {
      { key = "discipline", name = "Discipline" }, { key = "holy", name = "Holy" }, { key = "shadow", name = "Shadow" } } },
  { token = "SHAMAN", name = "Shaman", specs = {
      { key = "elemental", name = "Elemental" }, { key = "enhancement", name = "Enhancement" }, { key = "restoration", name = "Restoration" } } },
  { token = "MAGE", name = "Mage", specs = {
      { key = "arcane", name = "Arcane" }, { key = "fire", name = "Fire" }, { key = "frost", name = "Frost" } } },
  { token = "WARLOCK", name = "Warlock", specs = {
      { key = "affliction", name = "Affliction" }, { key = "demonology", name = "Demonology" }, { key = "destruction", name = "Destruction" } } },
  { token = "DRUID", name = "Druid", specs = {
      { key = "balance", name = "Balance" }, { key = "feral", name = "Feral" }, { key = "restoration", name = "Restoration" } } },
}

C.CLASS_BY_TOKEN = {}
for _, class in ipairs(C.CLASSES) do
  C.CLASS_BY_TOKEN[class.token] = class
  class.specByKey = {}
  for i, spec in ipairs(class.specs) do
    spec.index = i
    class.specByKey[spec.key] = spec
  end
end

-- Faction keys used in the database. "Both" holds items available to either faction.
C.FACTIONS = { "Alliance", "Horde" }
C.FACTION_KEYS = { Alliance = true, Horde = true, Both = true }

-- Level brackets. A recommendation for a bracket applies from minLevel to maxLevel.
C.BRACKETS = {
  { id = "01-05", min = 1, max = 5 },
  { id = "06-10", min = 6, max = 10 },
  { id = "11-15", min = 11, max = 15 },
  { id = "16-20", min = 16, max = 20 },
  { id = "21-25", min = 21, max = 25 },
  { id = "26-30", min = 26, max = 30 },
  { id = "31-35", min = 31, max = 35 },
  { id = "36-40", min = 36, max = 40 },
  { id = "41-45", min = 41, max = 45 },
  { id = "46-50", min = 46, max = 50 },
  { id = "51-55", min = 51, max = 55 },
  { id = "56-59", min = 56, max = 59 },
  { id = "60",    min = 60, max = 60 },
}
C.BRACKET_BY_ID = {}
for i, b in ipairs(C.BRACKETS) do
  b.index = i
  C.BRACKET_BY_ID[b.id] = b
end
C.MAX_LEVEL = 60

function C.BracketForLevel(level)
  if type(level) ~= "number" then return nil end
  for _, b in ipairs(C.BRACKETS) do
    if level >= b.min and level <= b.max then return b end
  end
  if level > C.MAX_LEVEL then return C.BRACKETS[#C.BRACKETS] end
  return nil
end

-- Equipment slots. `frame` is the Forever paper doll button (SRC Camelot/PaperDollFrame.xml);
-- `invName` is the GetInventorySlotInfo name; `id` is the INVSLOT_* fallback (SRC).
-- `tracked = false` slots are shown but never get recommendations.
C.SLOTS = {
  { key = "Head",          label = "Head",       frame = "CharacterHeadSlot",          invName = "HeadSlot",          id = 1 },
  { key = "Neck",          label = "Neck",       frame = "CharacterNeckSlot",          invName = "NeckSlot",          id = 2 },
  { key = "Shoulder",      label = "Shoulder",   frame = "CharacterShoulderSlot",      invName = "ShoulderSlot",      id = 3 },
  { key = "Back",          label = "Back",       frame = "CharacterBackSlot",          invName = "BackSlot",          id = 15 },
  { key = "Chest",         label = "Chest",      frame = "CharacterChestSlot",         invName = "ChestSlot",         id = 5 },
  { key = "Wrist",         label = "Wrist",      frame = "CharacterWristSlot",         invName = "WristSlot",         id = 9 },
  { key = "Hands",         label = "Hands",      frame = "CharacterHandsSlot",         invName = "HandsSlot",         id = 10 },
  { key = "Waist",         label = "Waist",      frame = "CharacterWaistSlot",         invName = "WaistSlot",         id = 6 },
  { key = "Legs",          label = "Legs",       frame = "CharacterLegsSlot",          invName = "LegsSlot",          id = 7 },
  { key = "Feet",          label = "Feet",       frame = "CharacterFeetSlot",          invName = "FeetSlot",          id = 8 },
  { key = "Finger0",       label = "Ring 1",     frame = "CharacterFinger0Slot",       invName = "Finger0Slot",       id = 11 },
  { key = "Finger1",       label = "Ring 2",     frame = "CharacterFinger1Slot",       invName = "Finger1Slot",       id = 12 },
  { key = "Trinket0",      label = "Trinket 1",  frame = "CharacterTrinket0Slot",      invName = "Trinket0Slot",      id = 13 },
  { key = "Trinket1",      label = "Trinket 2",  frame = "CharacterTrinket1Slot",      invName = "Trinket1Slot",      id = 14 },
  { key = "MainHand",      label = "Main Hand",  frame = "CharacterMainHandSlot",      invName = "MainHandSlot",      id = 16 },
  { key = "SecondaryHand", label = "Off Hand",   frame = "CharacterSecondaryHandSlot", invName = "SecondaryHandSlot", id = 17 },
  { key = "Ranged",        label = "Ranged",     frame = "CharacterRangedSlot",        invName = "RangedSlot",        id = 18 },
  { key = "Shirt",         label = "Shirt",      frame = "CharacterShirtSlot",         invName = "ShirtSlot",         id = 4,  tracked = false },
  { key = "Tabard",        label = "Tabard",     frame = "CharacterTabardSlot",        invName = "TabardSlot",        id = 19, tracked = false },
  { key = "Ammo",          label = "Ammo",       frame = "CharacterAmmoSlot",          invName = "AmmoSlot",          id = 0,  tracked = false },
}
C.SLOT_BY_KEY = {}
C.TRACKED_SLOTS = {}
for i, s in ipairs(C.SLOTS) do
  s.index = i
  if s.tracked == nil then s.tracked = true end
  C.SLOT_BY_KEY[s.key] = s
  if s.tracked then C.TRACKED_SLOTS[#C.TRACKED_SLOTS + 1] = s end
end

-- Acquisition source types and the fields each one requires (strings unless noted).
C.SOURCE_TYPES = {
  dungeon = { required = { "instance" }, optional = { "boss", "zone", "dropRate" } },
  raid    = { required = { "instance" }, optional = { "boss", "zone", "dropRate" } },
  quest   = { required = { "questName" }, optional = { "questID", "zone", "faction", "npc" } },
  vendor  = { required = { "npc" }, optional = { "npcID", "zone", "cost", "faction" } },
  crafted = { required = { "profession" }, optional = { "skill", "recipeItemID" } },
  drop    = { required = { "npc" }, optional = { "npcID", "zone", "dropRate" } },
  world   = { required = { "description" }, optional = { "zone" } },
}
C.SOURCE_LABEL = {
  dungeon = "Dungeon", raid = "Raid", quest = "Quest", vendor = "Vendor",
  crafted = "Crafted", drop = "Drop", world = "World",
}
C.NUMERIC_SOURCE_FIELDS = { questID = true, npcID = true, skill = true, recipeItemID = true, dropRate = true }
