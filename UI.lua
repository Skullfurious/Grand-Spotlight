local _, ns = ...

-- Themed Spotlight search bar: keyboard navigation, mouse hover/click, debounced typing and live ThemeKit styling.
local GS = GrandSpotlight
local L, Search, Kit = GS.L, GS.Search, GS.ThemeKit
local floor, format = math.floor, string.format

local SCAN_OPTS = { inset = 1, layer = "BACKGROUND", sublevel = 1, autoResize = true }
local CORNER_OPTS = { size = 8, thickness = 1.5, inset = 3, alpha = 0.85, layer = "OVERLAY", sublevel = 2 }

local UI = {
  WIDTH = 460,
  ROW_H = 36,
  DELAY = 0.15,
  results = {},
  selected = 1,
  note = "",
}
GS.UI = UI

local ui
local pending = 0

local function makeText(parent, template, point, x, y, width, justify)
  local s = parent:CreateFontString(nil, "OVERLAY", template)
  s:SetPoint(point, x, y)
  s:SetWidth(width)
  s:SetJustifyH(justify or "LEFT")
  s:SetWordWrap(false)
  return s
end

local function formatWhere(r)
  if r.here ~= nil then
    local where = r.here and format(L["%d yd"], floor((r.dist or 0) + 0.5)) or L["other continent"]
    if r.spawns and r.spawns > 1 then
      where = where .. format(L[" (%d spawns)"], r.spawns)
    end
    return where
  end
  return r.where or ""
end

-- Updates visible result rows, highlight state, placeholder visibility and frame height.
local function paint()
  if not ui then return end
  local emptyBox = (ui.box:GetText() or "") == ""
  ui.placeholder:SetShown(emptyBox)
  local count = #UI.results
  for i = 1, #ui.rows do
    local row = ui.rows[i]
    local r = UI.results[i]
    if r then
      row.name:SetText(r.name or "")
      row.detail:SetText(r.detail or "")
      row.tag:SetText(r.tag and ("[" .. L[r.tag] .. "]") or "")
      row.where:SetText(formatWhere(r))
      row.mark:SetShown(i == UI.selected)
      row:Show()
    else
      row.hover:Hide()
      row:Hide()
    end
  end
  ui.note:SetText(UI.note or "")
  local h = 64 + UI.ROW_H * count
  ui.frame:SetHeight(h)
  if h ~= ui.lastH then
    ui.lastH = h
    Kit.ApplyScanlines(ui.frame, GS.Theme(), SCAN_OPTS)
  end
end

local function showResults(res)
  UI.results = res.rows or {}
  UI.note = res.note or ""
  UI.selected = 1
  if (res.total or 0) > #UI.results and UI.note == "" then
    UI.note = format(L["%d more; type more to narrow."], res.total - #UI.results)
  end
  paint()
end

-- Applies the active ThemeKit palette and localized fonts to the Spotlight bar.
function UI.Skin()
  if not ui then return end
  local p = GS.Theme()
  local bg, accent, ink = p.bg, p.accent, p.text
  local edge = p.edge or accent
  local face = p.font or _G.STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF"
  local shadowA = p.outline == false and 0 or 1

  ui.back:SetColorTexture(bg[1], bg[2], bg[3], p.alpha or 0.94)
  for _, line in ipairs(ui.borders) do
    line:SetColorTexture(edge[1], edge[2], edge[3], 0.90)
  end
  ui.divider:SetColorTexture(edge[1], edge[2], edge[3], 0.45)
  Kit.ApplyScanlines(ui.frame, p, SCAN_OPTS)
  Kit.ApplyCornerOrnaments(ui.frame, p, CORNER_OPTS)
  ui.lastH = ui.frame:GetHeight()

  GS.LocFont(ui.box, face, 16, "")
  ui.box:SetTextColor(ink[1], ink[2], ink[3], 1)

  GS.LocFont(ui.placeholder, face, 14, "")
  ui.placeholder:SetTextColor(ink[1], ink[2], ink[3], 0.45)

  for _, row in ipairs(ui.rows) do
    row.mark:SetColorTexture(accent[1], accent[2], accent[3], 0.22)
    row.hover:SetColorTexture(accent[1], accent[2], accent[3], 0.12)
    GS.LocFont(row.name, face, 12, "")
    row.name:SetTextColor(accent[1], accent[2], accent[3], 1)
    row.name:SetShadowOffset(1, -1)
    row.name:SetShadowColor(0, 0, 0, shadowA)

    GS.LocFont(row.detail, face, 10, "")
    row.detail:SetTextColor(ink[1], ink[2], ink[3], 0.85)
    row.detail:SetShadowOffset(1, -1)
    row.detail:SetShadowColor(0, 0, 0, shadowA)

    GS.LocFont(row.tag, face, 10, "")
    row.tag:SetTextColor(accent[1], accent[2], accent[3], 0.85)

    GS.LocFont(row.where, face, 10, "")
    row.where:SetTextColor(ink[1], ink[2], ink[3], 0.65)
  end

  GS.LocFont(ui.note, face, 10, "")
  ui.note:SetTextColor(ink[1], ink[2], ink[3], 0.60)
end

-- Schedules a debounced search after text changes in the input box.
function UI.Type(text)
  pending = pending + 1
  local mine = pending
  if ui then ui.placeholder:SetShown((text or "") == "") end
  local function run()
    if mine ~= pending then return end
    UI.note = L["Searching..."]
    paint()
    Search.Query(text, showResults)
  end
  local timer = _G.C_Timer
  if type(timer) == "table" and type(timer.After) == "function" then
    timer.After(UI.DELAY, GS.Guard("spotlight type", run))
  else
    run()
  end
end

-- Moves the highlighted row up or down by delta.
function UI.Move(delta)
  local n = #UI.results
  if n == 0 then return end
  UI.selected = (UI.selected - 1 + delta) % n + 1
  paint()
end

-- Closes the Spotlight bar and cancels any pending search.
function UI.Close()
  pending = pending + 1
  Search.Cancel()
  if ui then
    ui.box:ClearFocus()
    ui.frame:Hide()
  end
end

-- Executes the picked result row (or currently highlighted row) and closes the bar.
function UI.Pick(index)
  local r = UI.results[index or UI.selected]
  if not r then return false end
  UI.Close()
  return Search.Execute(r)
end

-- Builds the unnamed Spotlight bar frame on first open.
local function build()
  local f = CreateFrame("Frame", nil, UIParent)
  f:SetSize(UI.WIDTH, 64)
  f:SetPoint("TOP", 0, -160)
  f:SetFrameStrata("DIALOG")
  f:SetToplevel(true)
  f:EnableMouse(true)
  f:SetMovable(true)
  f:SetClampedToScreen(true)
  f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", f.StartMoving)
  f:SetScript("OnDragStop", f.StopMovingOrSizing)

  local back = f:CreateTexture(nil, "BACKGROUND")
  back:SetAllPoints()

  local borders = {}
  local sides = {
    { "TOPLEFT", "TOPRIGHT", true },
    { "BOTTOMLEFT", "BOTTOMRIGHT", true },
    { "TOPLEFT", "BOTTOMLEFT", false },
    { "TOPRIGHT", "BOTTOMRIGHT", false },
  }
  for i = 1, #sides do
    local s = sides[i]
    local line = f:CreateTexture(nil, "BORDER")
    line:SetPoint(s[1])
    line:SetPoint(s[2])
    if s[3] then line:SetHeight(1) else line:SetWidth(1) end
    borders[i] = line
  end

  local divider = f:CreateTexture(nil, "BORDER")
  divider:SetPoint("TOPLEFT", 10, -37)
  divider:SetPoint("TOPRIGHT", -10, -37)
  divider:SetHeight(1)

  local box = CreateFrame("EditBox", nil, f)
  box:SetPoint("TOPLEFT", 12, -8)
  box:SetSize(UI.WIDTH - 24, 24)
  box:SetFontObject("GameFontHighlightLarge")
  box:SetAutoFocus(false)
  box:SetMaxLetters(80)
  if box.SetAltArrowKeyMode then box:SetAltArrowKeyMode(false) end

  local placeholder = makeText(f, "GameFontHighlight", "TOPLEFT", 14, -12, UI.WIDTH - 28, "LEFT")
  GS.LocText(placeholder, "Type to search...")

  box:SetScript("OnTextChanged", GS.Guard("spotlight text", function(self)
    UI.Type(self:GetText())
  end))
  box:SetScript("OnEnterPressed", GS.Guard("spotlight enter", function() UI.Pick() end))
  box:SetScript("OnEscapePressed", GS.Guard("spotlight escape", function() UI.Close() end))
  box:SetScript("OnTabPressed", GS.Guard("spotlight tab", function()
    local shift = GS.Call(_G.IsShiftKeyDown)
    UI.Move(shift and -1 or 1)
  end))
  box:SetScript("OnArrowPressed", GS.Guard("spotlight arrow", function(_, key)
    if key == "UP" then UI.Move(-1) elseif key == "DOWN" then UI.Move(1) end
  end))

  local maxRows = GS.DB().maxRows or 8
  local rows = {}
  for i = 1, maxRows do
    local row = CreateFrame("Button", nil, f)
    row:SetPoint("TOPLEFT", 6, -42 - UI.ROW_H * (i - 1))
    row:SetSize(UI.WIDTH - 12, UI.ROW_H - 2)
    row.mark = row:CreateTexture(nil, "BACKGROUND")
    row.mark:SetAllPoints()
    row.hover = row:CreateTexture(nil, "BACKGROUND", nil, 1)
    row.hover:SetAllPoints()
    row.hover:Hide()

    row.name = makeText(row, "GameFontNormal", "TOPLEFT", 8, -3, UI.WIDTH - 156, "LEFT")
    row.detail = makeText(row, "GameFontHighlightSmall", "BOTTOMLEFT", 8, 3, UI.WIDTH - 156, "LEFT")
    row.tag = makeText(row, "GameFontNormalSmall", "TOPRIGHT", -8, -3, 128, "RIGHT")
    row.where = makeText(row, "GameFontHighlightSmall", "BOTTOMRIGHT", -8, 3, 128, "RIGHT")

    row:SetScript("OnEnter", function() row.hover:Show() end)
    row:SetScript("OnLeave", function() row.hover:Hide() end)
    row:SetScript("OnClick", GS.Guard("spotlight click", function() UI.Pick(i) end))
    row:Hide()
    rows[i] = row
  end

  local note = makeText(f, "GameFontDisableSmall", "BOTTOMLEFT", 12, 6, UI.WIDTH - 24, "LEFT")
  f:Hide()
  ui = {
    frame = f,
    box = box,
    placeholder = placeholder,
    rows = rows,
    note = note,
    back = back,
    borders = borders,
    divider = divider,
  }
  UI.frame = f
end

-- Opens the Spotlight bar, optionally pre-filled with words.
function UI.Open(words)
  if not ui then
    if not CreateFrame then return false end
    build()
  end
  UI.Skin()
  UI.results = {}
  UI.note = Search.Hint()
  UI.selected = 1
  paint()
  ui.frame:Show()
  ui.box:SetText(type(words) == "string" and words or "")
  ui.box:SetFocus()
  if type(words) == "string" and words ~= "" then
    UI.Type(words)
  end
  return true
end

-- True when the Spotlight bar is currently visible.
function UI.IsShown()
  return ui ~= nil and ui.frame:IsShown()
end

-- Opens or closes the Spotlight bar.
function UI.Toggle()
  if UI.IsShown() then UI.Close() else UI.Open() end
end

GS.OnLocaleChange(function()
  if not ui then return end
  if #UI.results == 0 then UI.note = Search.Hint() end
  UI.Skin()
  paint()
end)
