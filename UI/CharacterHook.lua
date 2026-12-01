-- PocketBIS: integration with the character window.
-- Uses HookScript only (post-hooks): Blizzard's own handlers always run first and
-- unchanged, so equipping, using and linking items keep working. Nothing is
-- replaced, no Blizzard frame fields are written, and no protected function is called.
-- Frames (SRC Camelot/PaperDollFrame.xml, CharacterFrame.xml; CAP): CharacterFrame,
-- PaperDollFrame, Character<Slot>Slot buttons.
local _, ns = ...

local Hook = {}
ns.CharacterHook = Hook

Hook.installed = false
Hook.slotHooks = 0
Hook.missingSlots = {}

local function hook(frame, script, fn, label)
  if not frame or type(frame.HookScript) ~= "function" then return false end
  local ok = ns.Safe("HookScript " .. label, frame.HookScript, frame, script, fn)
  if ok then ns.diag.hooks[label] = true end
  return ok
end

local function onWindowShown()
  if ns.db.settings.showWithCharacter and not ns.UI.userHidden then
    ns.UI.Show()
  end
end

local function onWindowHidden()
  ns.UI.userHidden = false
  ns.UI.hovered = nil
  if ns.db.settings.attached or ns.db.settings.showWithCharacter then ns.UI.Hide(false) end
end

-- Returns true once hooks are in place. Safe to call repeatedly.
function Hook.TryInstall()
  if Hook.installed then return true end
  local cf = _G.CharacterFrame
  if not cf then return false end
  if ns.InCombat() then
    Hook.waitingForCombat = true
    return false
  end
  Hook.waitingForCombat = false

  local host = _G.PaperDollFrame or cf
  hook(host, "OnShow", function() ns.Safe("window shown", onWindowShown) end, host == cf and "CharacterFrame.OnShow" or "PaperDollFrame.OnShow")
  hook(host, "OnHide", function() ns.Safe("window hidden", onWindowHidden) end, host == cf and "CharacterFrame.OnHide" or "PaperDollFrame.OnHide")

  for _, slot in ipairs(ns.C.SLOTS) do
    local btn = _G[slot.frame]
    if btn then
      local key = slot.key
      local a = hook(btn, "OnEnter", function() ns.UI.Hover(key) end, slot.frame .. ".OnEnter")
      hook(btn, "OnLeave", function() ns.UI.Hover(nil) end, slot.frame .. ".OnLeave")
      -- Alt+click pins the slot. Plain left/right clicks belong to Blizzard
      -- (pick up / use item) and are left alone.
      hook(btn, "OnClick", function()
        if ns.Call("IsAltKeyDown") then ns.UI.Select(key) end
      end, slot.frame .. ".OnClick")
      if a then Hook.slotHooks = Hook.slotHooks + 1 end
    else
      Hook.missingSlots[#Hook.missingSlots + 1] = slot.frame
    end
  end
  Hook.installed = true
  -- Character window may already be open (e.g. after /reload with it shown).
  if host:IsVisible() then onWindowShown() end
  return true
end
