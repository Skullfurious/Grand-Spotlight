local _, ns = ...

-- Options > AddOns > Grand Spotlight settings panel: theme picker, shared matching, minimap hub toggle,
-- search source toggles, live language switch, hotkey readout and reset.
local GS = GrandSpotlight
local L, Kit = GS.L, GS.ThemeKit
local format = string.format

local BORDER = { 0.60, 0.50, 0.30, 1 }
local RULE = { 0.55, 0.42, 0.24, 0.80 }
local MENU_SCAN_OPTS = { inset = 1, layer = "BACKGROUND", sublevel = 1, autoResize = true }
local MENU_CORNER_OPTS = { size = 7, thickness = 1.5, inset = 2, alpha = 0.80, layer = "OVERLAY", sublevel = 2 }

local panel, refreshers, activeMenu = nil, {}, nil

-- Applies the active theme's scanlines and corner ornaments to the settings dropdown popup if created.
function GS.SkinSettings()
  if not activeMenu then return end
  local p = GS.Theme()
  Kit.ApplyScanlines(activeMenu, p, MENU_SCAN_OPTS)
  Kit.ApplyCornerOrnaments(activeMenu, p, MENU_CORNER_OPTS)
end

-- Applies a 1px border and solid fill behind a control frame.
local function box(frame, shade, alpha)
  local edge = frame:CreateTexture(nil, "BACKGROUND", nil, -1)
  edge:SetPoint("TOPLEFT", -1, 1)
  edge:SetPoint("BOTTOMRIGHT", 1, -1)
  edge:SetColorTexture(BORDER[1], BORDER[2], BORDER[3], BORDER[4])
  local fill = frame:CreateTexture(nil, "BACKGROUND")
  fill:SetAllPoints()
  fill:SetColorTexture(shade, shade, shade, alpha)
end

-- Creates a localized label font string on parent.
local function Label(parent, key, x, y, template)
  local fs = parent:CreateFontString(nil, "OVERLAY", template or "GameFontHighlight")
  fs:SetPoint("TOPLEFT", x, y)
  fs:SetJustifyH("LEFT")
  GS.LocText(fs, key)
  return fs
end

-- Creates a section heading with a horizontal rule beneath it.
local function Header(parent, key, x, y, w)
  local fs = Label(parent, key, x, y, "GameFontNormalLarge")
  local line = parent:CreateTexture(nil, "ARTWORK")
  line:SetPoint("TOPLEFT", x, y - 22)
  line:SetSize(w, 1)
  line:SetColorTexture(RULE[1], RULE[2], RULE[3], RULE[4])
  return fs
end

-- Attaches a hover tooltip whose title and body may be English keys or functions.
local function Tip(frame, title, body)
  frame:SetScript("OnEnter", function(self)
    if not GameTooltip then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    local t = type(title) == "function" and title() or L[title]
    local b = type(body) == "function" and body() or L[body]
    GameTooltip:SetText(t, 1, 1, 1)
    if b and b ~= "" then GameTooltip:AddLine(b, 0.8, 0.8, 0.8, true) end
    GameTooltip:Show()
  end)
  frame:SetScript("OnLeave", function()
    if GameTooltip then GameTooltip:Hide() end
  end)
end

-- Creates a standard push button with localized text.
local function Button(parent, key, x, y, w, onClick)
  local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
  b:SetSize(w, 24)
  b:SetPoint("TOPLEFT", x, y)
  GS.LocText(b, key)
  b:SetScript("OnClick", GS.Guard("settings button", onClick))
  return b
end

-- Creates a checkbox bound to get()/set(v) with a localized label.
local function Check(parent, key, x, y, get, set)
  local c = CreateFrame("CheckButton", nil, parent)
  c:SetSize(18, 18)
  c:SetPoint("TOPLEFT", x + 2, y - 2)
  box(c, 0.08, 1)
  c:SetCheckedTexture("Interface\\Buttons\\UI-CheckBox-Check")
  c:SetHighlightTexture("Interface\\Buttons\\UI-CheckBox-Highlight", "ADD")
  local fs = c:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  fs:SetPoint("LEFT", c, "RIGHT", 8, 0)
  GS.LocText(fs, key)
  c.label = fs
  c:SetScript("OnClick", GS.Guard("settings check", function(self)
    set(self:GetChecked() and true or false)
    GS.RefreshSettings()
  end))
  refreshers[#refreshers + 1] = function()
    c:SetChecked(get() and true or false)
  end
  return c
end

-- Closes any open dropdown menu.
local function closeMenu()
  if activeMenu then activeMenu:Hide() end
end

-- Creates a simple popup menu shared by the Theme and Language dropdowns.
local function ensureMenu(parent)
  if activeMenu then return activeMenu end
  local m = CreateFrame("Frame", nil, parent)
  m:SetFrameStrata("FULLSCREEN_DIALOG")
  m:SetClampedToScreen(true)
  m:EnableMouse(true)
  box(m, 0.06, 0.96)
  m.rows = {}
  m:Hide()
  activeMenu = m
  return m
end

-- Opens the popup menu anchored below button with items { { text, value, selected }, ... }.
local function openMenu(anchor, width, items, onPick)
  local m = ensureMenu(panel)
  if m:IsShown() and m.owner == anchor then
    m:Hide()
    return
  end
  m.owner = anchor
  local rowH, maxShown = 20, 14
  local visible = math.min(#items, maxShown)
  local offset = 0
  local maxOffset = math.max(0, #items - visible)

  local function render()
    for i = 1, math.max(#m.rows, visible) do
      local row = m.rows[i]
      local item = i <= visible and items[i + offset] or nil
      if item then
        if not row then
          row = CreateFrame("Button", nil, m)
          row:SetHeight(rowH)
          row.bg = row:CreateTexture(nil, "BACKGROUND")
          row.bg:SetAllPoints()
          row.fs = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
          row.fs:SetPoint("LEFT", 8, 0)
          row.fs:SetPoint("RIGHT", -8, 0)
          row.fs:SetJustifyH("LEFT")
          row.fs:SetWordWrap(false)
          m.rows[i] = row
        end
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", 2, -4 - (i - 1) * rowH)
        row:SetWidth(width - 4)
        row.fs:SetText(item.text)
        GS.LocFont(row.fs, _G.STANDARD_TEXT_FONT, 11, "")
        if item.selected then
          row.bg:SetColorTexture(0.85, 0.72, 0.25, 0.25)
        else
          row.bg:SetColorTexture(0, 0, 0, 0)
        end
        row:SetScript("OnClick", GS.Guard("menu pick", function()
          m:Hide()
          onPick(item.value)
          GS.RefreshSettings()
        end))
        row:Show()
      elseif row then
        row:Hide()
      end
    end
  end

  if m.EnableMouseWheel then m:EnableMouseWheel(maxOffset > 0) end
  m:SetScript("OnMouseWheel", function(_, delta)
    offset = math.max(0, math.min(maxOffset, offset - (delta > 0 and 1 or -1)))
    render()
  end)

  render()
  m:ClearAllPoints()
  m:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -2)
  m:SetSize(width, math.max(24, visible * rowH + 8))
  GS.SkinSettings()
  m:Show()
end

-- Creates a dropdown button displaying getText() and opening getItems() on click.
local function Dropdown(parent, x, y, width, getText, getItems, onPick)
  local b = CreateFrame("Button", nil, parent)
  b:SetSize(width, 24)
  b:SetPoint("TOPLEFT", x, y)
  box(b, 0.08, 1)
  b:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
  local arrow = b:CreateTexture(nil, "ARTWORK")
  arrow:SetSize(16, 16)
  arrow:SetPoint("RIGHT", -4, 0)
  arrow:SetTexture("Interface\\ChatFrame\\UI-ChatIcon-ScrollDown-Up")
  local fs = b:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  fs:SetPoint("LEFT", 8, 0)
  fs:SetPoint("RIGHT", arrow, "LEFT", -2, 0)
  fs:SetJustifyH("LEFT")
  fs:SetWordWrap(false)
  b:SetScript("OnClick", GS.Guard("dropdown", function()
    openMenu(b, width, getItems(), onPick)
  end))
  refreshers[#refreshers + 1] = function()
    GS.LocFont(fs, _G.STANDARD_TEXT_FONT, 12, "")
    fs:SetText(getText())
  end
  return b
end

-- Refreshes every live control on the settings panel.
function GS.RefreshSettings()
  for i = 1, #refreshers do
    local ok, err = pcall(refreshers[i])
    if not ok then GS.Fail("settings refresh", err) end
  end
end

-- Opens Options > AddOns > Grand Spotlight.
function GS.OpenSettings()
  if not GS.categoryID then return false end
  local S = _G.Settings
  if type(S) == "table" and type(S.OpenToCategory) == "function" then
    local ok = pcall(S.OpenToCategory, GS.categoryID)
    return ok
  end
  return false
end

-- Builds and registers the Options > AddOns > Grand Spotlight panel.
function GS.RegisterSettings()
  if panel or not (CreateFrame and _G.Settings and _G.Settings.RegisterCanvasLayoutCategory) then return end
  panel = CreateFrame("Frame")
  panel:Hide()
  panel:SetScript("OnShow", GS.RefreshSettings)
  panel:SetScript("OnHide", closeMenu)

  local W = 580
  local title = panel:CreateFontString(nil, "OVERLAY", "GameFontNormalHuge")
  title:SetPoint("TOPLEFT", 16, -16)
  title:SetText(GS.NAME)

  local sub = Label(panel, "Quick-search bar for slash commands, addon settings, NPCs, quests, services and places.", 16, -46, "GameFontHighlightSmall")
  sub:SetWidth(W)
  sub:SetWordWrap(true)

  local keyLine = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  keyLine:SetPoint("TOPLEFT", 16, -74)
  keyLine:SetWidth(W)
  keyLine:SetJustifyH("LEFT")
  refreshers[#refreshers + 1] = function()
    local bound = GS.SafeStr(GS.Call(_G.GetBindingKey, GS.BINDING_ACTION))
    GS.LocFont(keyLine, _G.STANDARD_TEXT_FONT, 12, "")
    keyLine:SetText(format(L["Hotkey: %s (change under Key Bindings > AddOns > Grand Spotlight)"], bound or L["Not bound"]))
  end

  -- Appearance section
  Header(panel, "Appearance", 16, -104, W)
  Label(panel, "Theme", 16, -138)
  local themeDrop = Dropdown(panel, 130, -134, 220, function()
    return Kit.Label(GS.DB().theme)
  end, function()
    local cur, out = GS.DB().theme, {}
    for _, id in ipairs(Kit.Ids()) do
      out[#out + 1] = { value = id, text = Kit.Label(id), selected = id == cur }
    end
    return out
  end, function(id)
    GS.SetTheme(id)
  end)
  Tip(themeDrop, "Theme", "Colors and font used by the Grand Spotlight bar.")

  local createBtn = Button(panel, "Create Themes", 362, -134, 150, function()
    Kit.OpenCreator(GS.DB().theme)
  end)
  Tip(createBtn, "Create Themes", Kit.CreateHelp)

  local matchCheck = Check(panel, "Match All Grand Addons", 16, -166, Kit.Linked, function(on)
    Kit.SetLinked(on)
  end)
  Tip(matchCheck, "Match All Grand Addons", Kit.LinkHelp)

  local hubCheck = Check(panel, "Grand Minimap Button", 16, -192, Kit.HubShown, function(on)
    Kit.SetHubShown(on)
  end)
  Tip(hubCheck, "Grand Minimap Button", Kit.HubHelp)

  local shakeCheck = Check(panel, "Typing Shake", 16, -218, function() return GS.DB().typingShake end, function(v)
    GS.DB().typingShake = v
    if not v and GS.UI and GS.UI.StopShake then GS.UI.StopShake() end
  end)
  Tip(shakeCheck, "Typing Shake", "Subtle micro-shake when typing in Spotlight, also shaking accumulated snow off the bar.")

  -- Search Sources section
  Header(panel, "Search Sources", 16, -254, W)
  local cmdCheck = Check(panel, "Slash Commands", 16, -286, function() return GS.DB().sources.commands end, function(v)
    GS.DB().sources.commands = v
  end)
  Tip(cmdCheck, "Slash Commands", "Search installed addon slash commands and aliases, and run them from Spotlight.")

  local setCheck = Check(panel, "Addon Settings Pages", 16, -312, function() return GS.DB().sources.settings end, function(v)
    GS.DB().sources.settings = v
  end)
  Tip(setCheck, "Addon Settings Pages", "Jump directly to installed Grand addons and Blizzard AddOn options pages.")

  local togCheck = Check(panel, "Grand Addon Toggles", 16, -338, function() return GS.DB().sources.toggles end, function(v)
    GS.DB().sources.toggles = v
  end)
  Tip(togCheck, "Grand Addon Toggles", "Search and toggle settings registered by installed Grand addons directly from Spotlight.")

  local cvarCheck = Check(panel, "Interface CVars", 16, -364, function() return GS.DB().sources.cvars end, function(v)
    GS.DB().sources.cvars = v
  end)
  Tip(cvarCheck, "Interface CVars", "Search and toggle common World of Warcraft interface CVars directly from Spotlight.")

  local placeCheck = Check(panel, "NPCs, Quests, Services & Places", 16, -390, function() return GS.DB().sources.places end, function(v)
    GS.DB().sources.places = v
  end)
  Tip(placeCheck, "NPCs, Quests, Services & Places", "Search zones via Blizzard maps, plus NPCs, quests and services when QuestieDB is installed. Routes via Grand Navigator or sets a Blizzard map pin.")

  local statusLine = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  statusLine:SetPoint("TOPLEFT", 16, -418)
  statusLine:SetWidth(W)
  statusLine:SetJustifyH("LEFT")
  statusLine:SetTextColor(0.75, 0.75, 0.75)
  refreshers[#refreshers + 1] = function()
    local qStatus = GS.Sources.QuestieFit() and L["Detected"] or L["Not installed"]
    local nStatus = GS.Sources.HasNavigator() and L["Detected"] or L["Not installed (using Blizzard map pins)"]
    GS.LocFont(statusLine, _G.STANDARD_TEXT_FONT, 11, "")
    statusLine:SetText(format(L["QuestieDB: %s | Grand Navigator: %s"], qStatus, nStatus))
  end

  -- Language section
  Header(panel, "Language", 16, -448, W)
  Label(panel, "Language", 16, -482)
  local langDrop = Dropdown(panel, 130, -478, 220, GS.LanguageLabel, function()
    local cur = GS.DB().language or "auto"
    local out = GS.LanguageList()
    for _, item in ipairs(out) do item.selected = item.value == cur end
    return out
  end, function(code)
    GS.SetLanguage(code)
  end)
  Tip(langDrop, "Language", "Language of Grand Spotlight's interface. Applies immediately without reloading.")

  -- Actions
  local openBtn = Button(panel, "Open Spotlight", 16, -518, 150, function()
    if GS.UI and GS.UI.Open then GS.UI.Open() end
  end)
  Tip(openBtn, "Open Spotlight", "Opens the Grand Spotlight search bar now.")

  local resetBtn = Button(panel, "Reset Settings", 178, -518, 150, function()
    GS.Reset()
  end)
  Tip(resetBtn, "Reset Settings", "Resets Grand Spotlight settings to defaults while keeping your shared theme and minimap button.")

  local category = _G.Settings.RegisterCanvasLayoutCategory(panel, GS.NAME)
  _G.Settings.RegisterAddOnCategory(category)
  GS.categoryID = category and type(category.GetID) == "function" and category:GetID() or GS.NAME
  GS.RefreshSettings()
end

GS.OnLocaleChange(function()
  if panel then GS.RefreshSettings() end
end)
