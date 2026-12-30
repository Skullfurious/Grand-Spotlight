local _, ns = ...

-- Themed Spotlight search bar: keyboard navigation, mouse hover/click, debounced typing and live ThemeKit styling.
local GS = GrandSpotlight
local L, Search, Kit = GS.L, GS.Search, GS.ThemeKit
local floor, format, sin, cos, min, max = math.floor, string.format, math.sin, math.cos, math.min, math.max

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

-- Open/close reveal animation matching GrandCompassHUD's XP Tooltip and GrandNotifier's tray/plates.
-- Reads timings safely from GrandCompassHUDDB.tipP when present; falls back to identical standalone defaults.
local TIMING = { slideDur = 0.7, slideDist = 24, growDur = 0.5, linesDur = 0.5, borderStyle = 2 }
local CLOSE_RATE = 1.5
local BORDER_DELAY = 0.05
local CONTENT_DELAY = 0.05
local animFrame
local animState = "idle" -- "idle", "opening", "closing"
local animT = 0
local slideY = 0
local hidingCleanly = false
local lastAlpha, lastCurH, lastBp, lastBorderH, lastStyle, lastEnds, lastContentA = -1, -1, -1, -1, -1, -1, -1

-- Zero-allocation typing micro-shake state (coordinates with reveal slide around the exact resting anchor).
local SHAKE_DUR = 0.14
local SHAKE_FREQ_X = 12.5663706
local SHAKE_FREQ_Y = 6.2831853
local shakeFrame
local shakeActive = false
local shakeTime = 0
local shakeAmp = 0
local shakeDir = 1
local shakeX, shakeY = 0, 0
local hasRest = false
local restPt, restRel, restRelPt, restX, restY

-- Clamps x to [0, 1].
local function clamp01(x)
  if x < 0 then return 0 elseif x > 1 then return 1 end
  return x
end

-- Exponential ease-out curve (matches GrandCompassHUD Tooltip / GrandNotifier Tray).
local function easeOutExpo(x)
  x = clamp01(x)
  if x >= 1 then return 1 end
  return 1 - 2 ^ (-10 * x)
end

-- Cubic ease-out curve (matches GrandCompassHUD Tooltip / GrandNotifier Tray).
local function easeOutCubic(x)
  x = clamp01(x)
  return 1 - (1 - x) ^ 3
end

-- Exponential ease-in-out curve for border draw-in (matches Tooltip / Tray).
local function easeInOutExpo(x)
  x = clamp01(x)
  if x <= 0 then return 0 elseif x >= 1 then return 1 end
  if x < 0.5 then return 2 ^ (20 * x - 10) / 2 end
  return (2 - 2 ^ (10 - 20 * x)) / 2
end

-- Reads a single key from GrandCompassHUDDB.tipP safely (zero allocations).
local function readTipKey(db, key)
  local tipP = db.tipP
  if type(tipP) == "table" then return tipP[key] end
  return nil
end

-- Reads GrandCompassHUDDB.tipAnim safely (zero allocations).
local function readTipAnim(db)
  return db.tipAnim
end

-- Returns a reveal timing setting from GrandCompassHUDDB.tipP when valid, or the standalone default.
local function timing(key)
  local db = _G.GrandCompassHUDDB
  if type(db) == "table" then
    local ok, raw = pcall(readTipKey, db, key)
    if ok then
      local v = GS.SafeNum(raw)
      if v then
        if key == "slideDist" then
          if v >= 0 then return v end
        elseif key == "borderStyle" then
          if v == 1 or v == 2 or v == 3 then return v end
        elseif v > 0 then
          return v
        end
      end
    end
  end
  return TIMING[key]
end

-- False only when GrandCompassHUD has explicitly switched tooltip/reveal animations off.
local function animEnabled()
  local db = _G.GrandCompassHUDDB
  if type(db) == "table" then
    local ok, v = pcall(readTipAnim, db)
    if ok and v == false then return false end
  end
  return true
end

-- Total open reveal duration in seconds across slide, grow, and border draw-in.
local function revealDuration()
  return max(timing("slideDur"), timing("growDur"), timing("linesDur") + BORDER_DELAY)
end

-- Captures the bar's resting anchor point while neither reveal slide nor typing shake is active.
local function captureRest()
  if not ui or type(ui.frame.GetPoint) ~= "function" then return false end
  local ok, pt, rel, rpt, x, y = pcall(ui.frame.GetPoint, ui.frame, 1)
  if ok and type(pt) == "string" and GS.SafeNum(x) and GS.SafeNum(y) then
    restPt, restRel, restRelPt, restX, restY = pt, rel, rpt, x, y
    hasRest = true
    return true
  end
  return false
end

-- Releases the cached resting anchor once both reveal and shake animations have settled.
local function maybeReleaseRest()
  if animState == "idle" and not shakeActive then
    hasRest = false
  end
end

-- Positions the bar at its resting anchor plus combined reveal slide and typing shake offsets (zero allocations).
local function applyFrameOffset()
  if not (ui and hasRest) then return end
  ui.frame:ClearAllPoints()
  local ox = shakeX
  local oy = slideY + shakeY
  if restRel ~= nil then
    ui.frame:SetPoint(restPt, restRel, restRelPt, restX + ox, restY + oy)
  else
    ui.frame:SetPoint(restPt, UIParent, restRelPt or restPt, restX + ox, restY + oy)
  end
end

-- Draws or restores the four border edges and divider for draw progress bp (0..1) and frame height curH.
local function applyBorders(bp, curH)
  local top, bottom, left, right = ui.borders[1], ui.borders[2], ui.borders[3], ui.borders[4]
  local divider = ui.divider
  local f = ui.frame
  if bp >= 1 then
    top:ClearAllPoints(); top:SetPoint("TOPLEFT"); top:SetPoint("TOPRIGHT"); top:SetHeight(1); top:Show()
    bottom:ClearAllPoints(); bottom:SetPoint("BOTTOMLEFT"); bottom:SetPoint("BOTTOMRIGHT"); bottom:SetHeight(1); bottom:Show()
    left:ClearAllPoints(); left:SetPoint("TOPLEFT"); left:SetPoint("BOTTOMLEFT"); left:SetWidth(1); left:Show()
    right:ClearAllPoints(); right:SetPoint("TOPRIGHT"); right:SetPoint("BOTTOMRIGHT"); right:SetWidth(1); right:Show()
    divider:ClearAllPoints(); divider:SetPoint("TOPLEFT", 10, -37); divider:SetPoint("TOPRIGHT", -10, -37); divider:SetHeight(1); divider:Show()
    return
  end
  if bp <= 0 then
    top:Hide(); bottom:Hide(); left:Hide(); right:Hide(); divider:Hide()
    return
  end
  local style = timing("borderStyle")
  if style == 1 then
    local lw = max(1, floor(UI.WIDTH * bp + 0.5))
    top:ClearAllPoints(); top:SetPoint("TOPLEFT"); top:SetSize(lw, 1); top:Show()
    bottom:ClearAllPoints(); bottom:SetPoint("BOTTOMLEFT"); bottom:SetSize(lw, 1); bottom:Show()
    left:ClearAllPoints(); left:SetPoint("TOPLEFT"); left:SetPoint("BOTTOMLEFT"); left:SetWidth(1); left:Show()
    right:ClearAllPoints(); right:SetPoint("TOPRIGHT"); right:SetPoint("BOTTOMRIGHT"); right:SetWidth(1); right:SetShown(bp >= 1)
  elseif style == 3 then
    local tw = max(1, floor(UI.WIDTH * clamp01(bp * 2) + 0.5))
    local bw = max(1, floor(UI.WIDTH * clamp01(bp * 2 - 1) + 0.5))
    local vh = max(1, floor(curH * bp + 0.5))
    top:ClearAllPoints(); top:SetPoint("TOPLEFT"); top:SetSize(tw, 1); top:Show()
    bottom:ClearAllPoints(); bottom:SetPoint("BOTTOMLEFT"); bottom:SetSize(bw, 1); bottom:SetShown(bp > 0.5)
    left:ClearAllPoints(); left:SetPoint("TOPLEFT"); left:SetSize(1, vh); left:Show()
    right:ClearAllPoints(); right:SetPoint("TOPRIGHT"); right:SetSize(1, vh); right:Show()
  else
    local hw = max(1, floor(UI.WIDTH * bp + 0.5))
    local vh = max(1, floor(curH * bp + 0.5))
    top:ClearAllPoints(); top:SetPoint("TOP", f, "TOP", 0, 0); top:SetSize(hw, 1); top:Show()
    bottom:ClearAllPoints(); bottom:SetPoint("BOTTOM", f, "BOTTOM", 0, 0); bottom:SetSize(hw, 1); bottom:Show()
    left:ClearAllPoints(); left:SetPoint("LEFT", f, "LEFT", 0, 0); left:SetSize(1, vh); left:Show()
    right:ClearAllPoints(); right:SetPoint("RIGHT", f, "RIGHT", 0, 0); right:SetSize(1, vh); right:Show()
  end
  local dw = max(1, floor((UI.WIDTH - 20) * bp + 0.5))
  divider:ClearAllPoints(); divider:SetPoint("TOP", f, "TOP", 0, -37); divider:SetSize(dw, 1)
  divider:SetShown(curH >= 38)
end

-- Applies reveal alpha, slide, height grow, border draw-in, corner ornaments and content fade for time t (zero allocations).
local function applyReveal(t, force)
  if not ui then return end
  local slideDur = timing("slideDur")
  local slideDist = timing("slideDist")
  local growDur = timing("growDur")
  local linesDur = timing("linesDur")
  local style = timing("borderStyle")
  local targetH = ui.targetH or 64

  local alpha = clamp01(t / (slideDur * 0.5))
  if force or alpha ~= lastAlpha then
    lastAlpha = alpha
    ui.frame:SetAlpha(alpha)
  end

  local newSlide = (1 - easeOutExpo(t / slideDur)) * slideDist
  if force or newSlide ~= slideY then
    slideY = newSlide
    applyFrameOffset()
  end

  local grow = easeOutCubic(t / growDur)
  local curH = max(2, floor(targetH * grow + 0.5))
  if force or curH ~= lastCurH then
    lastCurH = curH
    ui.frame:SetHeight(curH)
  end

  local bp = easeInOutExpo((t - BORDER_DELAY) / linesDur)
  if force or bp ~= lastBp or curH ~= lastBorderH or style ~= lastStyle then
    lastBp, lastBorderH, lastStyle = bp, curH, style
    applyBorders(bp, curH)
  end

  local ends = clamp01((bp - 0.7) / 0.3)
  if force or ends ~= lastEnds then
    lastEnds = ends
    Kit.SetCornerOrnamentsAlpha(ui.frame, ends)
  end

  local contentDur = max(0.05, growDur * 0.55)
  local contentA = clamp01((t - CONTENT_DELAY) / contentDur)
  if force or contentA ~= lastContentA then
    lastContentA = contentA
    ui.content:SetAlpha(contentA)
    ui.box:SetAlpha(contentA)
    ui.placeholder:SetAlpha(contentA)
  end

  if ui.clip and ui.clip.SetClipsChildren then
    ui.clip:SetClipsChildren(curH < targetH)
  end
end

-- Resets reveal visuals to full resting state (alpha 1, target height, full borders and corners).
local function restoreRestVisuals()
  if not ui then return end
  local h = ui.targetH or 64
  ui.frame:SetAlpha(1)
  ui.frame:SetHeight(h)
  ui.content:SetAlpha(1)
  ui.box:SetAlpha(1)
  ui.placeholder:SetAlpha(1)
  applyBorders(1, h)
  Kit.SetCornerOrnamentsAlpha(ui.frame, 1)
  if ui.clip and ui.clip.SetClipsChildren then ui.clip:SetClipsChildren(false) end
  lastAlpha, lastCurH, lastBp, lastBorderH, lastStyle, lastEnds, lastContentA = -1, -1, -1, -1, -1, -1, -1
end

-- Completes the open reveal at full resting state and stops the reveal OnUpdate.
local function finishOpen()
  if not ui then return end
  animState = "idle"
  animT = revealDuration()
  if animFrame then animFrame:Hide() end
  slideY = 0
  applyFrameOffset()
  restoreRestVisuals()
  maybeReleaseRest()
  local h = ui.targetH or 64
  if h ~= ui.lastH then
    ui.lastH = h
    Kit.ApplyScanlines(ui.frame, GS.Theme(), SCAN_OPTS)
  end
end

-- Completes the close reveal, hides the frame cleanly, and restores resting state for next open.
local function finishClose()
  if not ui then return end
  animState = "idle"
  animT = 0
  if animFrame then animFrame:Hide() end
  slideY = 0
  applyFrameOffset()
  hidingCleanly = true
  ui.frame:Hide()
  hidingCleanly = false
  restoreRestVisuals()
  maybeReleaseRest()
end

-- Per-frame update advancing open or close reveal choreography (zero allocations, hides itself at rest).
local function stepAnim(_, dt)
  if animState == "idle" or not ui or not ui.frame:IsShown() then
    animState = "idle"
    if animFrame then animFrame:Hide() end
    maybeReleaseRest()
    return
  end
  dt = GS.SafeNum(dt) or 0
  if dt <= 0 then return end
  if dt > 0.05 then dt = 0.05 end
  local total = revealDuration()
  if animState == "opening" then
    animT = animT + dt
    if animT >= total then
      finishOpen()
    else
      applyReveal(animT, false)
    end
  elseif animState == "closing" then
    animT = animT - dt * CLOSE_RATE
    if animT <= 0 then
      finishClose()
    else
      applyReveal(animT, false)
    end
  end
end

-- Returns the current reveal animation state ("idle", "opening", or "closing").
function UI.AnimState()
  return animState
end

-- Immediately stops any active typing micro-shake and restores the current non-shaken anchor.
function UI.StopShake()
  local wasActive = shakeActive
  shakeActive = false
  shakeTime = 0
  shakeAmp = 0
  shakeX = 0
  shakeY = 0
  if wasActive and hasRest then
    applyFrameOffset()
  end
  maybeReleaseRest()
  if shakeFrame then shakeFrame:Hide() end
end

-- True while the typing micro-shake animation is currently running.
function UI.IsShaking()
  return shakeActive
end

-- Per-frame damped oscillation update for typing micro-shake (zero allocations, hides itself at rest).
local function stepShake(_, dt)
  if not shakeActive or not ui or not ui.frame:IsShown() then
    UI.StopShake()
    return
  end
  dt = GS.SafeNum(dt) or 0
  if dt <= 0 then return end
  shakeTime = shakeTime + dt
  local prog = shakeTime / SHAKE_DUR
  if prog >= 1 then
    UI.StopShake()
    return
  end
  local decay = (1 - prog) * (1 - prog)
  shakeX = shakeDir * shakeAmp * decay * cos(prog * SHAKE_FREQ_X)
  shakeY = -0.6 * shakeAmp * decay * sin(prog * SHAKE_FREQ_Y)
  applyFrameOffset()
end

-- Triggers a subtle bounded 1-2 px typing micro-shake and shakes accumulated weather snow off the bar.
function UI.TriggerShake(strength)
  if not (ui and ui.frame:IsShown()) then return false end
  if animState == "closing" then return false end
  if not GS.DB().typingShake then return false end
  if not hasRest then
    if not captureRest() then return false end
  end
  shakeActive = true
  shakeDir = -shakeDir
  shakeTime = 0
  shakeAmp = min(2.0, max(1.3, shakeAmp * 0.5 + 1.4))
  shakeX = shakeDir * shakeAmp
  shakeY = -0.4 * shakeAmp
  applyFrameOffset()
  if shakeFrame then shakeFrame:Show() end
  if Kit and type(Kit.ShakeWeatherBox) == "function" then
    local s = GS.SafeNum(strength) or min(2.0, max(0.1, 0.55 + shakeAmp * 0.25))
    Kit.ShakeWeatherBox("spotlight", s)
  end
  return true
end

-- Cleans up shake and reveal state if the Spotlight frame is hidden externally.
local function onFrameHide()
  UI.StopShake()
  if hidingCleanly then return end
  if animState ~= "idle" or slideY ~= 0 then
    animState = "idle"
    animT = 0
    if animFrame then animFrame:Hide() end
    slideY = 0
    applyFrameOffset()
    restoreRestVisuals()
    maybeReleaseRest()
  end
end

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
  ui.targetH = h
  ui.content:SetHeight(h)
  if animState == "idle" then
    ui.frame:SetHeight(h)
    if h ~= ui.lastH then
      ui.lastH = h
      Kit.ApplyScanlines(ui.frame, GS.Theme(), SCAN_OPTS)
    end
  else
    applyReveal(animT, true)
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
  if animState ~= "idle" then
    applyReveal(animT, true)
  end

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

-- Closes the Spotlight bar with the reverse reveal animation (or immediately when immediate is true) and cancels any pending search.
function UI.Close(immediate)
  pending = pending + 1
  Search.Cancel()
  UI.StopShake()
  if not ui then return end
  ui.box:ClearFocus()
  if not ui.frame:IsShown() then return end
  if immediate or not animEnabled() then
    finishClose()
    return
  end
  if animState == "closing" then return end
  if not hasRest then captureRest() end
  if animState == "idle" then
    animT = revealDuration()
  end
  if animT <= 0 then
    finishClose()
    return
  end
  animState = "closing"
  applyReveal(animT, true)
  if animFrame then animFrame:Show() end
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
  f:SetScript("OnDragStart", function(self)
    if animState == "closing" then return end
    if animState == "opening" then finishOpen() end
    UI.StopShake()
    self:StartMoving()
  end)
  f:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    hasRest = false
  end)
  f:SetScript("OnHide", onFrameHide)

  animFrame = CreateFrame("Frame", nil, f)
  animFrame:Hide()
  animFrame:SetScript("OnUpdate", stepAnim)

  shakeFrame = CreateFrame("Frame", nil, f)
  shakeFrame:Hide()
  shakeFrame:SetScript("OnUpdate", stepShake)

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

  box:SetScript("OnTextChanged", GS.Guard("spotlight text", function(self, isUserInput)
    if isUserInput then UI.TriggerShake() end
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

  local clip = CreateFrame("Frame", nil, f)
  clip:SetAllPoints()
  local content = CreateFrame("Frame", nil, clip)
  content:SetPoint("TOPLEFT")
  content:SetSize(UI.WIDTH, 64)

  local maxRows = GS.DB().maxRows or 8
  local rows = {}
  for i = 1, maxRows do
    local row = CreateFrame("Button", nil, content)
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

  local note = content:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  note:SetPoint("BOTTOMLEFT", 12, 2)
  note:SetPoint("BOTTOMRIGHT", -12, 2)
  note:SetHeight(22)
  note:SetJustifyH("CENTER")
  note:SetJustifyV("MIDDLE")
  note:SetWordWrap(false)
  f:Hide()
  ui = {
    frame = f,
    clip = clip,
    content = content,
    box = box,
    placeholder = placeholder,
    rows = rows,
    note = note,
    back = back,
    borders = borders,
    divider = divider,
    targetH = 64,
  }
  UI.frame = f
  if Kit and type(Kit.RegisterWeatherBox) == "function" then
    Kit.RegisterWeatherBox("spotlight", f, { insetX = 2, topOffset = 0, priority = 100 })
  end
end

-- Opens the Spotlight bar, optionally pre-filled with words, running the reveal animation.
function UI.Open(words)
  if not ui then
    if not CreateFrame then return false end
    build()
  end
  UI.StopShake()
  local wasShown = ui.frame:IsShown()
  local wasClosing = (animState == "closing")
  local wasOpening = (animState == "opening")
  if not hasRest then captureRest() end

  UI.results = {}
  UI.note = Search.Hint()
  UI.selected = 1
  paint()
  UI.Skin()
  ui.frame:Show()
  ui.box:SetText(type(words) == "string" and words or "")
  ui.box:SetFocus()

  if not animEnabled() then
    finishOpen()
  elseif wasClosing then
    animState = "opening"
    local total = revealDuration()
    if animT < 0 then animT = 0 elseif animT > total then animT = total end
    applyReveal(animT, true)
    if animFrame then animFrame:Show() end
  elseif wasOpening then
    applyReveal(animT, true)
    if animFrame then animFrame:Show() end
  elseif wasShown then
    finishOpen()
  else
    animState = "opening"
    animT = 0
    applyReveal(0, true)
    if animFrame then animFrame:Show() end
  end

  if type(words) == "string" and words ~= "" then
    UI.Type(words)
  end
  return true
end

-- True when the Spotlight bar is currently visible.
function UI.IsShown()
  return ui ~= nil and ui.frame:IsShown()
end

-- Opens or closes the Spotlight bar (re-opens cleanly if called while closing).
function UI.Toggle()
  if UI.IsShown() and animState ~= "closing" then UI.Close() else UI.Open() end
end

GS.OnLocaleChange(function()
  if not ui then return end
  if #UI.results == 0 then UI.note = Search.Hint() end
  UI.Skin()
  paint()
end)
