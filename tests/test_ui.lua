-- Panel, character window integration, selection and highlighting.

local function bootUI(opts, saved)
  opts = opts or {}
  opts.items = opts.items or Fixture.ITEMS
  opts.class = opts.class or "PRIEST"
  opts.faction = opts.faction or "Horde"
  opts.level = opts.level or 23
  local client, ns = Mock.Boot(opts, saved)
  return client, ns, client.env
end

local function useFixture(ns)
  ns.GearDatabase = Fixture.ValidDB()
  ns.Recommend.ActivateDatabase(ns.GearDatabase)
  ns.Player.SetSpec("shadow")
end

local function openCharacter(client)
  client.env.CharacterFrame:Show()
  client:RunTimers()
end

test("panel is created hidden and opens with the character window", function()
  local client, ns, env = bootUI()
  local f = env.PocketBISPanel
  ok(f, "panel exists")
  no(f:IsShown())
  ok(ns.CharacterHook.installed)
  eq(ns.CharacterHook.slotHooks, 20)
  openCharacter(client)
  ok(f:IsShown())
  local point, rel, relPoint = f:GetPoint(1)
  eq(point, "TOPLEFT"); eq(rel, env.CharacterFrame); eq(relPoint, "TOPRIGHT")
  env.CharacterFrame:Hide()
  no(f:IsShown())
end)

test("does not open with the character window when auto is off", function()
  local client, ns, env = bootUI()
  client:Slash("auto off")
  openCharacter(client)
  no(env.PocketBISPanel:IsShown())
  client:Slash("")
  ok(env.PocketBISPanel:IsShown(), "/pbis still toggles it")
end)

test("closing with X keeps it closed until the window is reopened", function()
  local client, ns, env = bootUI()
  openCharacter(client)
  env.PocketBISPanel.close:Click()
  no(env.PocketBISPanel:IsShown())
  env.CharacterFrame:Hide(); openCharacter(client)
  ok(env.PocketBISPanel:IsShown())
end)

test("missing data is shown as missing, never as a recommendation", function()
  local client, ns, env = bootUI({ equipment = { [1] = 900010 } })
  ns.Player.SetSpec("shadow")
  openCharacter(client)
  local f = env.PocketBISPanel
  contains(f.slotTitle:GetText(), "Head")
  contains(f.equipped.name:GetText(), "Fixture Old Hat")
  contains(f.bis.name:GetText(), "No verified recommendation yet")
  contains(f.bis.sub:GetText(), "missing data, not a recommendation")
  eq(f.bis.icon.tooltipFill, nil, "no tooltip for missing data")
  contains(f.slotRows[1].text:GetText(), "no data")
end)

test("shows the recommendation, source and data provenance", function()
  local client, ns, env = bootUI({ equipment = { [1] = 900010 } })
  useFixture(ns)
  openCharacter(client)
  local f = env.PocketBISPanel
  contains(f.bis.name:GetText(), "Fixture Hood")
  contains(f.bis.sub:GetText(), "Item 900001")
  eq(f.source:GetText(), "Dungeon: Fixture Keep - Fixture Boss, Fixture Zone")
  contains(f.verdict:GetText(), "Test fixture, checked 2026-11-19")
  contains(f.slotRows[1].text:GetText(), "BIS listed")
  -- tooltips: equipped uses the inventory slot, recommendation uses the item ID
  f.equipped.icon.__scripts.OnEnter(f.equipped.icon)
  f.bis.icon.__scripts.OnEnter(f.bis.icon)
  local calls = client.tooltipCalls
  local sawInv, sawItem = false, false
  for _, c in ipairs(calls) do
    if c[1] == "SetInventoryItem" and c[2] == "player" and c[3] == 1 then sawInv = true end
    if c[1] == "SetItemByID" and c[2] == 900001 then sawItem = true end
  end
  ok(sawInv, "SetInventoryItem(player, 1)"); ok(sawItem, "SetItemByID(900001)")
end)

test("equipped BIS item is recognised", function()
  local client, ns, env = bootUI({ equipment = { [5] = 900003 } })
  useFixture(ns)
  openCharacter(client)
  ns.UI.Select("Chest")
  local f = env.PocketBISPanel
  contains(f.verdict:GetText(), "You have the recommended item equipped")
  contains(f.slotRows[5].text:GetText(), "BIS")
  eq(f.source:GetText(), "Quest: Fixture Quest, Fixture Zone")
end)

test("Both-faction entries show for either faction; other factions see missing", function()
  local client, ns, env = bootUI({ faction = "Alliance" })
  useFixture(ns)
  openCharacter(client)
  ns.UI.Select("Neck")
  contains(env.PocketBISPanel.bis.name:GetText(), "Fixture Pendant")
  ns.UI.Select("Head")
  contains(env.PocketBISPanel.bis.name:GetText(), "No verified recommendation")
end)

test("hovering a character slot previews and highlights it; leaving restores the pin", function()
  local client, ns, env = bootUI()
  openCharacter(client)
  local f = env.PocketBISPanel
  local feet = env.CharacterFeetSlot
  feet:__fire("OnEnter")
  contains(f.slotTitle:GetText(), "Feet")
  ok(ns.UI.highlight:IsShown())
  local _, rel = ns.UI.highlight:GetPoint(1)
  eq(rel, feet, "highlight anchored to the hovered slot")
  feet:__fire("OnLeave")
  contains(f.slotTitle:GetText(), "Head", "back to default")
end)

test("Alt+click pins a slot; plain clicks stay Blizzard's", function()
  local client, ns, env = bootUI()
  openCharacter(client)
  local legs = env.CharacterLegsSlot
  legs:Click("LeftButton")
  eq(ns.UI.selected, nil, "plain click does not pin")
  eq(client.blizzardClicks, 1, "Blizzard handler ran")
  client.alt = true
  legs:Click("LeftButton")
  client.alt = false
  eq(ns.UI.selected, "Legs")
  eq(client.blizzardClicks, 2, "Blizzard handler still ran first")
  contains(env.PocketBISPanel.slotTitle:GetText(), "(pinned)")
  local _, rel = ns.UI.highlight:GetPoint(1)
  eq(rel, legs)
end)

test("panel slot list pins slots and spec buttons change the spec", function()
  local client, ns, env = bootUI()
  openCharacter(client)
  local f = env.PocketBISPanel
  f.slotRows[3]:Click()
  eq(ns.UI.selected, "Shoulder")
  eq(f.specButtons[3]:GetText(), "Shadow")
  f.specButtons[3]:Click()
  eq(ns.Player.state.specKey, "shadow")
  client:RunTimers()
  ok(f.specButtons[3].__lockedHL, "selected spec is highlighted")
  contains(f.player:GetText(), "Shadow Priest - Lv 23 (bracket 21-25) - Horde")
  f.specAuto:Click()
  eq(ns.Player.state.specSource, "none")
end)

test("highlight hides when the slot button is not visible", function()
  local client, ns, env = bootUI()
  openCharacter(client)
  ok(ns.UI.highlight:IsShown())
  env.PaperDollFrame:Hide() -- e.g. reputation tab
  client:RunTimers()
  ns.UI.UpdateHighlight()
  no(ns.UI.highlight:IsVisible())
end)

test("lock prevents dragging; drag detaches and saves; reset re-attaches", function()
  local client, ns, env = bootUI()
  openCharacter(client)
  local f = env.PocketBISPanel
  client:Slash("lock")
  f.__scripts.OnDragStart(f)
  no(f.__moving, "locked panel does not move")
  eq(f.lock:GetText(), "Unlock")
  f.lock:Click()
  eq(ns.db.settings.locked, false)
  f.__scripts.OnDragStart(f)
  ok(f.__moving)
  client.dragTo = { 321, 654 }
  f.__scripts.OnDragStop(f)
  eq(ns.db.settings.attached, false)
  eq(ns.db.settings.point[3], 321); eq(ns.db.settings.point[4], 654)
  -- position survives reload
  local saved = Mock.Deserialize(Mock.Serialize(env.PocketBISDB))
  local client2, ns2, env2 = bootUI(nil, saved)
  openCharacter(client2)
  local point, rel, relPoint, x, y = env2.PocketBISPanel:GetPoint(1)
  eq(rel, env2.UIParent); eq(x, 321); eq(y, 654)
  client2:Slash("reset")
  local _, rel2 = env2.PocketBISPanel:GetPoint(1)
  eq(rel2, env2.CharacterFrame)
end)

test("item data that is not cached yet refreshes when it arrives", function()
  local client, ns, env = bootUI({ equipment = { [1] = 900010 }, uncached = { [900010] = true } })
  openCharacter(client)
  local f = env.PocketBISPanel
  contains(f.equipped.sub:GetText(), "loading item data")
  local requested = false
  for _, id in ipairs(client.itemRequests) do if id == 900010 then requested = true end end
  ok(requested, "RequestLoadItemDataByID called")
  client:Cache(900010)
  client:Fire("GET_ITEM_INFO_RECEIVED", 900010, true)
  client:RunTimers()
  contains(f.equipped.name:GetText(), "Fixture Old Hat")
end)

test("equipment changes refresh the open panel", function()
  local client, ns, env = bootUI()
  openCharacter(client)
  contains(env.PocketBISPanel.equipped.name:GetText(), "Empty")
  client:Equip(1, 900001)
  client:Fire("PLAYER_EQUIPMENT_CHANGED", 1, true)
  client:RunTimers()
  contains(env.PocketBISPanel.equipped.name:GetText(), "Fixture Hood")
end)
