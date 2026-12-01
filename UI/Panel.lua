-- PocketBIS: the gear comparison panel.
-- Plain (non-secure) frames only; nothing here is protected, so it is safe in combat.
-- Templates: BackdropTemplate (SRC Blizzard_SharedXML/Backdrop.xml),
-- UIPanelButtonTemplate (SRC SharedUIPanelTemplates.xml). GameTooltip methods
-- SetOwner/SetInventoryItem/SetItemByID/SetHyperlink are used by Forever's own UI (SRC).
local _, ns = ...

local UI = {}
ns.UI = UI

local WIDTH = 280
local PAD = 10
local QUESTION_ICON = "Interface\\Icons\\INV_Misc_QuestionMark"
local GREEN, GRAY, GOLD, RED = "|cff40ff40", "|cff9d9d9d", "|cffffd100", "|cffff6060"

UI.selected = nil -- pinned slot key
UI.hovered = nil  -- slot under the mouse (preview)

local function DisplayedSlotKey()
  return UI.hovered or UI.selected or "Head"
end
UI.DisplayedSlotKey = DisplayedSlotKey

local function font(parent, template, justify)
  local fs = parent:CreateFontString(nil, "OVERLAY", template)
  fs:SetJustifyH(justify or "LEFT")
  return fs
end

local function button(parent, text, width, height)
  local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
  b:SetSize(width, height or 20)
  b:SetText(text)
  return b
end

local function showTooltip(owner, fill)
  local tip = _G.GameTooltip
  if not tip then return end
  ns.Safe("tooltip", function()
    tip:SetOwner(owner, "ANCHOR_RIGHT")
    fill(tip)
    tip:Show()
  end)
end

local function hideTooltip()
  if _G.GameTooltip then _G.GameTooltip:Hide() end
end

-- An icon + two text lines ("item row") used for equipped and recommended items.
local function itemRow(parent, caption)
  local row = CreateFrame("Frame", nil, parent)
  row:SetSize(WIDTH - 2 * PAD, 40)
  row.caption = font(row, "GameFontNormalSmall")
  row.caption:SetPoint("TOPLEFT", 0, 0)
  row.caption:SetText(caption)
  local icon = CreateFrame("Button", nil, row)
  icon:SetSize(30, 30)
  icon:EnableMouse(true)
  icon:SetPoint("TOPLEFT", 0, -12)
  icon.tex = icon:CreateTexture(nil, "ARTWORK")
  icon.tex:SetAllPoints()
  icon:SetScript("OnEnter", function(self) if self.tooltipFill then showTooltip(self, self.tooltipFill) end end)
  icon:SetScript("OnLeave", hideTooltip)
  row.icon = icon
  row.name = font(row, "GameFontHighlight")
  row.name:SetPoint("TOPLEFT", icon, "TOPRIGHT", 6, -1)
  row.name:SetWidth(WIDTH - 2 * PAD - 40)
  row.name:SetWordWrap(false)
  row.sub = font(row, "GameFontHighlightSmall")
  row.sub:SetPoint("TOPLEFT", row.name, "BOTTOMLEFT", 0, -3)
  row.sub:SetWidth(WIDTH - 2 * PAD - 40)
  row.sub:SetWordWrap(false)
  return row
end

local function savePosition(frame)
  local point, _, relativePoint, x, y = frame:GetPoint(1)
  if point then
    ns.db.settings.point = { point, relativePoint, math.floor(x + 0.5), math.floor(y + 0.5) }
  end
end

function UI.ApplyPosition()
  local f = UI.frame
  if not f then return end
  local s = ns.db.settings
  f:ClearAllPoints()
  local cf = _G.CharacterFrame
  if s.attached and cf and cf:IsShown() then
    f:SetPoint("TOPLEFT", cf, "TOPRIGHT", 4, 0)
  elseif s.point then
    f:SetPoint(s.point[1], _G.UIParent, s.point[2], s.point[3], s.point[4])
  else
    f:SetPoint("CENTER", _G.UIParent, "CENTER", 0, 0)
  end
  f:SetScale(type(s.scale) == "number" and s.scale > 0 and s.scale or 1)
end

function UI.Create()
  if UI.frame then return UI.frame end
  local f = CreateFrame("Frame", "PocketBISPanel", _G.UIParent, "BackdropTemplate")
  UI.frame = f
  f:Hide()
  f:SetWidth(WIDTH)
  f:SetFrameStrata("HIGH")
  f:SetToplevel(true)
  f:SetClampedToScreen(true)
  f:SetMovable(true)
  f:EnableMouse(true)
  f:RegisterForDrag("LeftButton")
  if f.SetBackdrop then
    f:SetBackdrop({
      bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
      edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
      tile = true, tileSize = 16, edgeSize = 16,
      insets = { left = 4, right = 4, top = 4, bottom = 4 },
    })
    f:SetBackdropColor(0.05, 0.05, 0.08, 0.95)
  end
  f:SetScript("OnDragStart", function(self)
    if ns.db.settings.locked then return end
    self:StartMoving()
  end)
  f:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    ns.db.settings.attached = false
    savePosition(self)
  end)
  f:SetScript("OnHide", function() UI.hovered = nil; UI.UpdateHighlight() end)

  -- Header
  f.title = font(f, "GameFontNormal")
  f.title:SetPoint("TOPLEFT", PAD, -PAD)
  f.title:SetText("PocketBIS")
  f.close = button(f, "X", 22, 20)
  f.close:SetPoint("TOPRIGHT", -6, -6)
  f.close:SetScript("OnClick", function() UI.Hide(true) end)
  f.lock = button(f, "Lock", 56, 20)
  f.lock:SetPoint("RIGHT", f.close, "LEFT", -2, 0)
  f.lock:SetScript("OnClick", function() UI.SetLocked(not ns.db.settings.locked) end)
  f.lock:SetScript("OnEnter", function(self) showTooltip(self, function(t)
    t:AddLine("Lock / unlock the panel position")
    t:AddLine("Unlocked: drag the panel to move it. /pbis reset re-attaches it.", 1, 1, 1, true)
  end) end)
  f.lock:SetScript("OnLeave", hideTooltip)

  f.player = font(f, "GameFontHighlightSmall")
  f.player:SetPoint("TOPLEFT", f.title, "BOTTOMLEFT", 0, -6)
  f.player:SetWidth(WIDTH - 2 * PAD)

  -- Spec selector: one button per spec plus "Auto" (clear the manual choice).
  f.specButtons = {}
  local bw = math.floor((WIDTH - 2 * PAD - 44 - 6) / 3)
  for i = 1, 3 do
    local b = button(f, "", bw, 20)
    if i == 1 then b:SetPoint("TOPLEFT", f.player, "BOTTOMLEFT", 0, -6)
    else b:SetPoint("LEFT", f.specButtons[i - 1], "RIGHT", 2, 0) end
    b:SetScript("OnClick", function(self)
      if self.specKey then ns.Player.SetSpec(self.specKey) end
    end)
    f.specButtons[i] = b
  end
  f.specAuto = button(f, "Auto", 44, 20)
  f.specAuto:SetPoint("LEFT", f.specButtons[3], "RIGHT", 2, 0)
  f.specAuto:SetScript("OnClick", function() ns.Player.SetSpec(nil) end)
  f.specAuto:SetScript("OnEnter", function(self) showTooltip(self, function(t)
    t:AddLine("Automatic specialization")
    t:AddLine("Use the spec the client reports (most talent points), if any.", 1, 1, 1, true)
  end) end)
  f.specAuto:SetScript("OnLeave", hideTooltip)

  -- Detail area
  f.slotTitle = font(f, "GameFontNormal")
  f.slotTitle:SetPoint("TOPLEFT", f.specButtons[1], "BOTTOMLEFT", 0, -10)
  f.slotTitle:SetWidth(WIDTH - 2 * PAD)
  f.equipped = itemRow(f, "Equipped")
  f.equipped:SetPoint("TOPLEFT", f.slotTitle, "BOTTOMLEFT", 0, -6)
  f.bis = itemRow(f, "Recommended (BIS for your bracket)")
  f.bis:SetPoint("TOPLEFT", f.equipped, "BOTTOMLEFT", 0, -8)
  f.source = font(f, "GameFontHighlightSmall")
  f.source:SetPoint("TOPLEFT", f.bis, "BOTTOMLEFT", 0, -4)
  f.source:SetWidth(WIDTH - 2 * PAD)
  f.verdict = font(f, "GameFontNormalSmall")
  f.verdict:SetPoint("TOPLEFT", f.source, "BOTTOMLEFT", 0, -4)
  f.verdict:SetWidth(WIDTH - 2 * PAD)

  -- Slot list (two columns). Click pins a slot; hover previews it.
  f.slotRows = {}
  local colW = math.floor((WIDTH - 2 * PAD) / 2)
  local rowH = 16
  local perCol = math.ceil(#ns.C.SLOTS / 2)
  local listTop = -(PAD + 14 + 6 + 12 + 6 + 20 + 10 + 14 + 6 + 40 + 8 + 40 + 4 + 12 + 4 + 12 + 10)
  for i, slot in ipairs(ns.C.SLOTS) do
    local r = CreateFrame("Button", nil, f)
    r:SetSize(colW - 2, rowH)
    r:EnableMouse(true)
    local col = (i <= perCol) and 0 or 1
    local rowIndex = (i <= perCol) and (i - 1) or (i - 1 - perCol)
    r:SetPoint("TOPLEFT", PAD + col * colW, listTop - rowIndex * rowH)
    r.bg = r:CreateTexture(nil, "BACKGROUND")
    r.bg:SetAllPoints()
    r.bg:SetColorTexture(1, 0.82, 0, 0.18)
    r.bg:Hide()
    r.text = font(r, "GameFontHighlightSmall")
    r.text:SetPoint("LEFT", 2, 0)
    r.text:SetWidth(colW - 6)
    r.text:SetWordWrap(false)
    r.slotKey = slot.key
    r:SetScript("OnClick", function(self) UI.Select(self.slotKey) end)
    r:SetScript("OnEnter", function(self) UI.Hover(self.slotKey) end)
    r:SetScript("OnLeave", function() UI.Hover(nil) end)
    f.slotRows[i] = r
  end
  f.hint = font(f, "GameFontDisableSmall")
  f.hint:SetPoint("TOPLEFT", PAD, listTop - perCol * rowH - 6)
  f.hint:SetWidth(WIDTH - 2 * PAD)
  f.hint:SetText("Hover a slot to preview. Click a slot here, or Alt+click a character slot, to pin it.")
  f:SetHeight(-listTop + perCol * rowH + 6 + 26 + PAD)

  -- Selection highlight drawn over the Blizzard slot button. It is our own frame,
  -- only anchored to the slot; the slot button itself is never modified.
  local hl = CreateFrame("Frame", nil, f)
  hl:SetFrameStrata("HIGH")
  hl:EnableMouse(false)
  hl:Hide()
  local function edge(p1, p2, w, h)
    local t = hl:CreateTexture(nil, "OVERLAY")
    t:SetColorTexture(1, 0.82, 0, 0.95)
    t:SetPoint(p1)
    t:SetPoint(p2)
    if w then t:SetWidth(w) end
    if h then t:SetHeight(h) end
  end
  edge("TOPLEFT", "TOPRIGHT", nil, 2)
  edge("BOTTOMLEFT", "BOTTOMRIGHT", nil, 2)
  edge("TOPLEFT", "BOTTOMLEFT", 2, nil)
  edge("TOPRIGHT", "BOTTOMRIGHT", 2, nil)
  UI.highlight = hl

  UI.ApplyPosition()
  UI.UpdateLockButton()
  return f
end

function UI.UpdateLockButton()
  if UI.frame then UI.frame.lock:SetText(ns.db.settings.locked and "Unlock" or "Lock") end
end

function UI.SetLocked(locked)
  ns.db.settings.locked = locked and true or false
  UI.UpdateLockButton()
end

function UI.UpdateHighlight()
  local hl = UI.highlight
  if not hl then return end
  local slot = ns.C.SLOT_BY_KEY[DisplayedSlotKey()]
  local btn = slot and _G[slot.frame]
  if UI.frame and UI.frame:IsShown() and btn and btn.IsVisible and btn:IsVisible() then
    hl:ClearAllPoints()
    hl:SetPoint("TOPLEFT", btn, "TOPLEFT", -2, 2)
    hl:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", 2, -2)
    hl:SetFrameLevel((btn:GetFrameLevel() or 1) + 5)
    hl:Show()
  else
    hl:Hide()
  end
end

function UI.Select(slotKey)
  if slotKey and not ns.C.SLOT_BY_KEY[slotKey] then return end
  UI.selected = slotKey
  UI.Refresh()
end

function UI.Hover(slotKey)
  if slotKey and not ns.db.settings.hoverPreview then return end
  if UI.hovered == slotKey then return end
  UI.hovered = slotKey
  UI.Refresh()
end

local function statusMarker(result, equipped)
  if result.status == "ok" then
    if equipped and equipped.itemID == result.rec.itemID then return GREEN .. "BIS|r" end
    return GOLD .. "BIS listed|r"
  elseif result.status == "untracked" then
    return GRAY .. "-|r"
  end
  return GRAY .. "no data|r"
end

local function fillPlayerLine(f)
  local s = ns.Player.state
  local spec = s.spec and s.spec.name or (RED .. "no spec|r")
  local how = s.specSource == "suggested" and (GRAY .. " (auto)|r") or ""
  local bracket = s.bracket and s.bracket.id or "?"
  f.player:SetText(string.format("%s%s %s - Lv %s (bracket %s) - %s",
    spec, how, s.class and s.class.name or "?", tostring(s.level or "?"), bracket, s.faction or "?"))
  local specs = s.class and s.class.specs or {}
  for i, b in ipairs(f.specButtons) do
    local spec = specs[i]
    b.specKey = spec and spec.key or nil
    b:SetText(spec and spec.name or "-")
    b:SetEnabled(spec ~= nil)
    if spec and spec.key == s.specKey then b:LockHighlight() else b:UnlockHighlight() end
  end
  if s.specSource ~= "manual" then f.specAuto:LockHighlight() else f.specAuto:UnlockHighlight() end
end

local function fillDetail(f)
  local key = DisplayedSlotKey()
  local slot = ns.C.SLOT_BY_KEY[key]
  local pinned = (UI.selected == key) and (GRAY .. "  (pinned)|r") or ""
  f.slotTitle:SetText(slot.label .. pinned)

  local eq = ns.Equipment.Equipped(slot)
  local slotID = ns.Equipment.SlotID(slot)
  if eq then
    local color = ns.Equipment.QualityColor(eq.quality) or ""
    f.equipped.icon.tex:SetTexture(eq.icon or QUESTION_ICON)
    f.equipped.name:SetText(color .. (eq.name or ("item " .. eq.itemID)) .. "|r")
    f.equipped.sub:SetText(eq.itemLevel and ("Item level " .. eq.itemLevel) or (eq.loaded and "" or GRAY .. "loading item data...|r"))
    f.equipped.icon.tooltipFill = function(t) t:SetInventoryItem("player", slotID) end
  else
    f.equipped.icon.tex:SetTexture(QUESTION_ICON)
    f.equipped.name:SetText(GRAY .. "Empty|r")
    f.equipped.sub:SetText("")
    f.equipped.icon.tooltipFill = nil
  end

  local result = ns.Recommend.ForSlot(key)
  if result.status == "ok" then
    local rec = result.rec
    local info = ns.Equipment.ItemInfo(rec.itemID) or {}
    local color = ns.Equipment.QualityColor(info.quality) or ""
    f.bis.icon.tex:SetTexture(info.icon or QUESTION_ICON)
    f.bis.name:SetText(color .. (info.name or rec.name) .. "|r")
    f.bis.sub:SetText("Item " .. rec.itemID .. (result.factionKey == "Both" and "" or (" - " .. result.factionKey)))
    f.bis.icon.tooltipFill = function(t) t:SetItemByID(rec.itemID) end
    f.source:SetText(ns.Recommend.SourceText(rec.source))
    local srcName = result.sourceInfo and result.sourceInfo.name or rec.sourceRef
    if eq and eq.itemID == rec.itemID then
      f.verdict:SetText(GREEN .. "You have the recommended item equipped.|r")
    else
      f.verdict:SetText(GRAY .. "Data: " .. tostring(srcName) .. ", checked " .. tostring(rec.verified) .. "|r")
    end
  else
    f.bis.icon.tex:SetTexture(QUESTION_ICON)
    f.bis.icon.tex:SetDesaturated(true)
    f.bis.name:SetText(GRAY .. ns.Recommend.Message(result) .. "|r")
    f.bis.sub:SetText(result.status == "missing" and (GRAY .. "This is missing data, not a recommendation.|r") or "")
    f.bis.icon.tooltipFill = nil
    f.source:SetText("")
    f.verdict:SetText("")
    return
  end
  f.bis.icon.tex:SetDesaturated(false)
end

local function fillSlotList(f)
  local shown = DisplayedSlotKey()
  for _, r in ipairs(f.slotRows) do
    local slot = ns.C.SLOT_BY_KEY[r.slotKey]
    local result = ns.Recommend.ForSlot(slot.key)
    local eq = slot.tracked and ns.Equipment.Equipped(slot) or nil
    r.text:SetText(slot.label .. "  " .. statusMarker(result, eq))
    if r.slotKey == shown then r.bg:Show() else r.bg:Hide() end
  end
end

function UI.Refresh()
  local f = UI.frame
  if not f or not f:IsShown() then return end
  ns.Safe("UI.Refresh", function()
    fillPlayerLine(f)
    fillDetail(f)
    fillSlotList(f)
  end)
  UI.UpdateHighlight()
end

-- Coalesce bursts of events (equipment swaps, item data) into one refresh.
local refreshQueued = false
function UI.QueueRefresh()
  if refreshQueued or not UI.frame or not UI.frame:IsShown() then return end
  refreshQueued = true
  local after = ns.Resolve("C_Timer.After")
  if type(after) == "function" then
    after(0.05, function() refreshQueued = false; UI.Refresh() end)
  else
    refreshQueued = false
    UI.Refresh()
  end
end

UI.userHidden = false -- closed with the X while the character window stays open

function UI.Show()
  local f = UI.Create()
  UI.userHidden = false
  UI.ApplyPosition()
  f:Show()
  UI.Refresh()
end

function UI.Hide(byUser)
  if byUser then UI.userHidden = true end
  if UI.frame then UI.frame:Hide() end
end

function UI.Toggle()
  if UI.frame and UI.frame:IsShown() then UI.Hide(true) else UI.Show() end
end

ns.On("PLAYER_STATE", UI.QueueRefresh)
ns.On("EQUIPMENT", UI.QueueRefresh)
ns.On("ITEM_DATA", UI.QueueRefresh)
