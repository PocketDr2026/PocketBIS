-- Events, combat safety, chat output, persistence and slash commands.

test("no chat output from loading, events or UI interaction", function()
  local client, ns = Mock.Boot({ class = "PRIEST", items = Fixture.ITEMS, equipment = { [1] = 900010 } })
  client.env.CharacterFrame:Show()
  client.env.CharacterHeadSlot:__fire("OnEnter")
  client:Fire("PLAYER_EQUIPMENT_CHANGED", 1, true)
  client:Fire("PLAYER_LEVEL_UP", 24)
  client:Fire("PLAYER_TALENT_UPDATE")
  client:RunTimers()
  eq(#client.chat, 0, "chat lines: " .. table.concat(client.chat, " | "))
end)

test("all events are registered on the client", function()
  local _, ns = Mock.Boot({})
  local n = 0
  for e in pairs(ns.diag.eventsRegistered) do n = n + 1; ok(Mock.KNOWN_EVENTS[e], e) end
  eq(n, 12)
  eq(next(ns.diag.eventsRejected), nil)
end)

test("an event the client does not know is recorded, not fatal", function()
  local saved = Mock.KNOWN_EVENTS.CHARACTER_POINTS_CHANGED
  Mock.KNOWN_EVENTS.CHARACTER_POINTS_CHANGED = nil
  local good, err = pcall(function()
    local client, ns = Mock.Boot({})
    ok(ns.diag.eventsRejected.CHARACTER_POINTS_CHANGED)
    ok(ns.loaded)
    local found = false
    for _, l in ipairs(ns.Commands.StatusLines()) do if l:find("Events rejected by client: CHARACTER_POINTS_CHANGED", 1, true) then found = true end end
    ok(found, "reported in status")
  end)
  Mock.KNOWN_EVENTS.CHARACTER_POINTS_CHANGED = saved
  if not good then error(err, 0) end
end)

test("errors in handlers are contained and reported", function()
  local client, ns = Mock.Boot({})
  ns.Player.Refresh = function() error("boom") end
  client:Fire("PLAYER_TALENT_UPDATE")
  anyContains(ns.diag.errors, "boom")
end)

test("missing and failing APIs yield nil and are reported", function()
  local client = Mock.NewClient({ class = "PRIEST" })
  client.env.C_SpecializationInfo = nil
  client.env.GetInventorySlotInfo = function() error("broken") end
  local ns = Mock.LoadAddon(client)
  client:Fire("PLAYER_LOGIN")
  client.env.CharacterFrame:Show()
  client:RunTimers()
  ok(client.env.PocketBISPanel:IsShown())
  ok(ns.diag.missingAPIs["C_SpecializationInfo.GetSpecialization"])
  ok(ns.diag.apiErrors["GetInventorySlotInfo"])
  ok(ns.Equipment.slotIDFallbacks.Head, "fell back to INVSLOT ids")
  eq(ns.Equipment.SlotID(ns.C.SLOT_BY_KEY.Back), 15)
  local lines = ns.Commands.StatusLines()
  anyContains(lines, "Missing APIs: C_SpecializationInfo.GetSpecialization")
  anyContains(lines, "Slot IDs from fallback table")
end)

test("hooks wait for combat to end", function()
  local client = Mock.NewClient({ combat = true })
  local ns = Mock.LoadAddon(client)
  client:Fire("PLAYER_LOGIN")
  no(ns.CharacterHook.installed)
  ok(ns.CharacterHook.waitingForCombat)
  client.combat = false
  client:Fire("PLAYER_REGEN_ENABLED")
  ok(ns.CharacterHook.installed)
end)

test("panel works in combat once hooks exist (no protected frames)", function()
  local client, ns = Mock.Boot({})
  client.combat = true
  client.env.CharacterFrame:Show()
  client:RunTimers()
  ok(client.env.PocketBISPanel:IsShown())
  client.env.CharacterHandsSlot:__fire("OnEnter")
  contains(client.env.PocketBISPanel.slotTitle:GetText(), "Hands")
end)

test("character window loaded after PocketBIS is hooked on its ADDON_LOADED", function()
  local client = Mock.NewClient({ noCharacterFrame = true })
  local ns = Mock.LoadAddon(client)
  client:Fire("PLAYER_LOGIN")
  no(ns.CharacterHook.installed)
  Mock.CreateCharacterFrame(client)
  client:Fire("ADDON_LOADED", "Blizzard_UIPanels_Game")
  ok(ns.CharacterHook.installed)
  eq(ns.CharacterHook.slotHooks, 20)
end)

test("character window already open at load shows the panel", function()
  local client = Mock.NewClient({})
  client.env.CharacterFrame.__shown = true
  local ns = Mock.LoadAddon(client)
  client:Fire("PLAYER_LOGIN")
  ok(client.env.PocketBISPanel:IsShown())
end)

test("only PocketBIS globals are written", function()
  local client = Mock.NewClient({})
  local before = {}
  for k in pairs(client.env) do before[k] = true end
  Mock.LoadAddon(client)
  client:Fire("PLAYER_LOGIN")
  local allowed = { PocketBIS = true, PocketBISDB = true, SLASH_POCKETBIS1 = true, SLASH_POCKETBIS2 = true, PocketBISPanel = true }
  for k in pairs(client.env) do
    if not before[k] then ok(allowed[k], "unexpected global " .. tostring(k)) end
  end
  ok(client.env.SlashCmdList.POCKETBIS)
end)

test("saved variables: defaults, repair, newer version and round trip", function()
  local c1, ns1 = Mock.Boot({})
  eq(ns1.db.dbVersion, 1)
  eq(ns1.db.settings.showWithCharacter, true)
  eq(ns1.db.settings.locked, false)
  local _, ns2 = Mock.Boot({}, "corrupt")
  eq(type(ns2.db.settings), "table", "non-table SavedVariables replaced")
  local _, ns3 = Mock.Boot({}, { dbVersion = 99, settings = { locked = true } })
  eq(ns3.db.dbVersion, 99, "newer data left alone")
  eq(ns3.db.settings.locked, true)
  anyContains(ns3.diag.notes, "newer PocketBIS")
  c1:Slash("lock")
  c1:Slash("debug")
  local saved = Mock.Deserialize(Mock.Serialize(c1.env.PocketBISDB))
  local _, ns4 = Mock.Boot({}, saved)
  eq(ns4.db.settings.locked, true)
  eq(ns4.db.settings.debug, true)
end)

test("slash commands", function()
  local client, ns = Mock.Boot({ class = "PRIEST" })
  client:Slash("help"); anyContains(client.chat, "/pbis spec <name>")
  client.chat = {}
  client:Slash("spec shadow"); anyContains(client.chat, "specialization set to Shadow")
  client:Slash("spec arms"); anyContains(client.chat, "unknown specialization")
  client:Slash("spec"); anyContains(client.chat, "Options: discipline, holy, shadow, auto")
  client:Slash("spec auto"); eq(ns.Player.state.specSource, "none")
  client.chat = {}
  client:Slash("status")
  anyContains(client.chat, "PocketBIS " .. ns.version .. " - client 1.60.1 (70959), interface 16001")
  anyContains(client.chat, "Database: schema 1, data 2026.11.19-empty, valid yes, 0 recommendations")
  anyContains(client.chat, "Coverage: 0 of 11934")
  anyContains(client.chat, "slot buttons hooked 20/20")
  anyContains(client.chat, "Missing APIs: none")
  client.chat = {}
  client:Slash("validate"); anyContains(client.chat, "database valid: 0 error(s)")
  client:Slash("bogus"); anyContains(client.chat, "unknown command 'bogus'")
  client:Slash("show"); ok(client.env.PocketBISPanel:IsShown())
  client:Slash("hide"); no(client.env.PocketBISPanel:IsShown())
end)

test("validate lists errors for a broken database", function()
  local client, ns = Mock.Boot({})
  local db = Fixture.ValidDB()
  db.entries.PRIEST.shadow.Horde["21-25"].Head.itemID = 0
  ns.GearDatabase = db
  client.chat = {}
  client:Slash("validate")
  anyContains(client.chat, "database INVALID: 1 error(s)")
  anyContains(client.chat, "Head.itemID")
end)
