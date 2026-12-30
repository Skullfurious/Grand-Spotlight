local _, ns = ...

-- Searchable sources and actions for Grand Spotlight:
--   1. Installed addon slash commands (SlashCmdList + SLASH_* globals)
--   2. Addon settings pages (Grand Minimap Hub + Blizzard Settings / Interface Options)
--   3. Registered Grand addon boolean setting toggles (GrandThemeLink.settings)
--   4. Curated safe WoW interface CVars (C_CVar / GetCVar + SetCVar)
--   5. NPCs, quests, services and places (optional QuestieDB via LibQuestieDB + Blizzard C_Map)
--   6. Location navigation via GrandNavigatorAPI (version 1) or standalone Blizzard map pin fallback.
local GS = GrandSpotlight
local L, LocKey, Kit = GS.L, GS.LocKey, GS.ThemeKit
local sqrt, floor, lower, format, min, abs, byte, char =
  math.sqrt, math.floor, string.lower, string.format, math.min, math.abs, string.byte, string.char

local Sources = {
  SLICE = 40,
  MAX_PLACED = 400,
  MAX_POINTS = 200,
  ARMOR = 4,
  PROJECTILE = 6,
  PROJ_ARROW = 2,
  PROJ_BULLET = 3,
  QDB_CONTRACT = 6,
  QDB_OLD_CONTRACT = 2,
}
GS.Sources = Sources

-- Lowercases ASCII A-Z, Latin-1 accented (C3 80..9E) and Cyrillic (D0 81, D0 90..AF) UTF-8 letters without C-locale corruption.
function Sources.Lower(s)
  if type(s) ~= "string" or s == "" then return "" end
  if not s:find("[\128-\255]") then return lower(s) end
  local out = s:gsub("[A-Z]", lower)
  if not out:find("[\195\208]") then return out end
  out = out:gsub("\195([\128-\150\152-\158])", function(b)
    return "\195" .. char(byte(b) + 32)
  end)
  out = out:gsub("\208\129", "\209\145")
  out = out:gsub("\208([\144-\159])", function(b)
    return "\208" .. char(byte(b) + 32)
  end)
  out = out:gsub("\208([\160-\175])", function(b)
    return "\209" .. char(byte(b) - 32)
  end)
  return out
end

-- Shared text matching & typo-tolerant scoring -----------------------------------------------------------------------
-- Score tiers (lower is better):
--   0 = exact primary match
--   1 = prefix match on primary (tight = extra length)
--   2 = exact match on secondary alias/subtitle or exact service match
--   3 = word-boundary prefix match on primary
--   4 = prefix / word-boundary prefix match on secondary alias/subtitle
--   5 = substring match on primary
--   6 = substring match on secondary alias/subtitle/combined
--   7 = typo-tolerant fuzzy match on primary or fuzzy service match
--   8 = typo-tolerant fuzzy match on secondary alias/subtitle/combined

local dlPrev2, dlPrev1, dlCurr = {}, {}, {}

-- Returns maximum allowed edit distance for a query token of length len.
local function fuzzyMax(len)
  if len >= 6 then return 2 end
  if len >= 3 then return 1 end
  return 0
end

-- Returns bounded Damerau-Levenshtein distance (<= maxDist) between a and b[1..bLen], or nil if > maxDist.
function Sources.EditDistance(a, b, maxDist, bLen)
  if type(a) ~= "string" or type(b) ~= "string" or type(maxDist) ~= "number" or maxDist < 0 then
    return nil
  end
  local la = #a
  local lb = bLen or #b
  if lb > #b then lb = #b end
  if la == lb and (bLen == nil or bLen == #b) and a == b then return 0 end
  local diff = la - lb
  if diff < 0 then diff = -diff end
  if diff > maxDist then return nil end
  if la == 0 then return lb end
  if lb == 0 then return la end
  if maxDist == 0 then
    for i = 1, la do
      if byte(a, i) ~= byte(b, i) then return nil end
    end
    return 0
  end
  if la > 32 or lb > 32 then return nil end

  for j = 0, lb do dlPrev1[j] = j end
  local prevA = 0
  for i = 1, la do
    local ca = byte(a, i)
    dlCurr[0] = i
    local rowMin = i
    local prevB = 0
    for j = 1, lb do
      local cb = byte(b, j)
      local best = dlPrev1[j] + 1
      local ins = dlCurr[j - 1] + 1
      if ins < best then best = ins end
      local rep = dlPrev1[j - 1] + (ca == cb and 0 or 1)
      if rep < best then best = rep end
      if i > 1 and j > 1 and ca == prevB and prevA == cb then
        local trans = dlPrev2[j - 2] + 1
        if trans < best then best = trans end
      end
      dlCurr[j] = best
      if best < rowMin then rowMin = best end
      prevB = cb
    end
    if rowMin > maxDist then return nil end
    prevA = ca
    local tmp = dlPrev2
    dlPrev2 = dlPrev1
    dlPrev1 = dlCurr
    dlCurr = tmp
  end
  local d = dlPrev1[lb]
  return d <= maxDist and d or nil
end

-- True when every word in words appears as a plain substring in text.
local function holds(text, words)
  for i = 1, #words do
    if not text:find(words[i], 1, true) then return false end
  end
  return true
end
Sources.Holds = holds

-- Returns best fuzzy edit distance and extra length penalty for word w against tokens in text, or nil.
local function fuzzyWordInText(w, text)
  local lw = #w
  local maxD = fuzzyMax(lw)
  if maxD == 0 or type(text) ~= "string" or text == "" then return nil end
  local bestD, bestPen
  for tok in text:gmatch("[^%s%p]+") do
    local lt = #tok
    local d = Sources.EditDistance(w, tok, maxD)
    local pen = d and abs(lt - lw) or nil
    if not d and lw >= 4 and lt > lw + maxD then
      local pd = Sources.EditDistance(w, tok, 1, lw)
      if not pd then pd = Sources.EditDistance(w, tok, 1, lw + 1) end
      if pd then
        d = pd
        pen = 10 + (lt - lw)
      end
    end
    if d and (not bestD or d < bestD or (d == bestD and pen < bestPen)) then
      bestD, bestPen = d, pen
      if bestD == 1 and bestPen == 0 then break end
    end
  end
  return bestD, bestPen
end

-- Returns fuzzy tightness penalty when every word matches text (plain or fuzzy) with at least one fuzzy token.
local function fuzzyTextTight(text, words)
  if type(text) ~= "string" or text == "" or #words == 0 then return nil end
  local totalD, totalPen, anyFuzzy = 0, 0, false
  for i = 1, #words do
    local w = words[i]
    if not text:find(w, 1, true) then
      local d, pen = fuzzyWordInText(w, text)
      if not d then return nil end
      totalD = totalD + d
      totalPen = totalPen + (pen or 0)
      anyFuzzy = true
    end
  end
  if not anyFuzzy then return nil end
  return totalD * 1000 + totalPen + #text
end

-- Scores lowercase name, optional subtitle and optional alias list against words; returns tier (0..8), tight or nil.
function Sources.Score(name, sub, words, aliases)
  if type(name) ~= "string" or name == "" or type(words) ~= "table" or #words == 0 then return nil end
  local nWords = #words
  local all = nWords == 1 and words[1] or table.concat(words, " ")
  local allLen = #all

  -- Tier 0 & 1: exact and prefix match on primary label.
  if name == all then return 0, 0 end
  if name:sub(1, allLen) == all then return 1, #name - allLen end

  -- Tier 2: exact match on secondary alias or subtitle.
  if aliases then
    for i = 1, #aliases do
      if aliases[i] == all then return 2, 0 end
    end
  end
  if sub and sub == all then return 2, 1 end

  -- Tier 3: word-boundary prefix match on primary label.
  if (" " .. name):find(" " .. all, 1, true) then
    return 3, #name - allLen
  end

  -- Tier 4: prefix or word-boundary prefix match on secondary alias or subtitle.
  local best4
  if aliases then
    for i = 1, #aliases do
      local a = aliases[i]
      local t
      if a:sub(1, allLen) == all then
        t = #a - allLen
      elseif (" " .. a):find(" " .. all, 1, true) then
        t = 500 + (#a - allLen)
      end
      if t and (not best4 or t < best4) then best4 = t end
    end
  end
  if sub and sub ~= "" then
    local t
    if sub:sub(1, allLen) == all then
      t = 250 + (#sub - allLen)
    elseif (" " .. sub):find(" " .. all, 1, true) then
      t = 750 + (#sub - allLen)
    end
    if t and (not best4 or t < best4) then best4 = t end
  end
  if best4 then return 4, best4 end

  -- Tier 5: substring match on primary label.
  local pPos = name:find(all, 1, true)
  if pPos then return 5, pPos + (#name - allLen) end
  if nWords > 1 and holds(name, words) then
    return 5, 500 + #name
  end

  -- Tier 6: substring match on secondary alias, subtitle, or combined text.
  local best6
  if aliases then
    for i = 1, #aliases do
      local a = aliases[i]
      local pos = a:find(all, 1, true)
      if pos then
        local t = pos + (#a - allLen)
        if not best6 or t < best6 then best6 = t end
      end
    end
  end
  if sub and sub ~= "" then
    local pos = sub:find(all, 1, true)
    if pos then
      local t = 250 + pos + (#sub - allLen)
      if not best6 or t < best6 then best6 = t end
    end
  end
  local combined
  if not best6 and nWords > 1 and ((aliases and #aliases > 0) or (sub and sub ~= "")) then
    combined = name
    if aliases and #aliases > 0 then combined = combined .. " " .. table.concat(aliases, " ") end
    if sub and sub ~= "" then combined = combined .. " " .. sub end
    if holds(combined, words) then best6 = 500 + #combined end
  end
  if best6 then return 6, best6 end

  -- Tier 7: typo-tolerant fuzzy match on primary label.
  local f7 = fuzzyTextTight(name, words)
  if f7 then return 7, f7 end

  -- Tier 8: typo-tolerant fuzzy match on secondary alias, subtitle, or combined text.
  local best8
  if aliases then
    for i = 1, #aliases do
      local t = fuzzyTextTight(aliases[i], words)
      if t and (not best8 or t < best8) then best8 = t end
    end
  end
  if sub and sub ~= "" then
    local t = fuzzyTextTight(sub, words)
    if t then
      t = t + 250
      if not best8 or t < best8 then best8 = t end
    end
  end
  if not best8 and nWords > 1 and ((aliases and #aliases > 0) or (sub and sub ~= "")) then
    if not combined then
      combined = name
      if aliases and #aliases > 0 then combined = combined .. " " .. table.concat(aliases, " ") end
      if sub and sub ~= "" then combined = combined .. " " .. sub end
    end
    local t = fuzzyTextTight(combined, words)
    if t then best8 = t + 500 end
  end
  if best8 then return 8, best8 end
  return nil
end

-- Source 1: Installed addon slash commands ---------------------------------------------------------------------------

-- Curated friendly descriptions for Grand addons and common commands (localized via LocKey).
local KNOWN_COMMANDS = {
  GRANDSPOTLIGHT = LocKey("Open Grand Spotlight search"),
  GRANDCREATORKIT = LocKey("Open Grand Creator Kit theme maker"),
  GRANDCOMPASSHUD = LocKey("Grand Compass HUD settings and controls"),
  GRANDCOMPASS = LocKey("Grand Compass HUD settings and controls"),
  CHUD = LocKey("Grand Compass HUD settings and controls"),
  GRANDNAVIGATOR = LocKey("Grand Navigator routing commands"),
  GN = LocKey("Grand Navigator routing commands"),
  GRANDNOTIFIER = LocKey("Grand Notifier alerts and settings"),
  GNOT = LocKey("Grand Notifier alerts and settings"),
  GRANDRADAR = LocKey("Grand Radar overlay map settings"),
  GR = LocKey("Grand Radar overlay map settings"),
  RELOAD = LocKey("Reload the user interface"),
  RL = LocKey("Reload the user interface"),
}

-- Scans SlashCmdList and SLASH_* globals into a deduplicated list of { id, primary, aliases, desc }.
function Sources.ScanCommands()
  local list = _G.SlashCmdList
  if type(list) ~= "table" then return {} end
  local out = {}
  for id, fn in pairs(list) do
    if type(id) == "string" and type(fn) == "function" then
      local cmds, seen = {}, {}
      for i = 1, 20 do
        local cmd = GS.SafeStr(_G["SLASH_" .. id .. i])
        if not cmd or cmd == "" then break end
        local lc = lower(cmd)
        if not seen[lc] then
          seen[lc] = true
          cmds[#cmds + 1] = cmd
        end
      end
      if #cmds > 0 then
        local aliases = {}
        for i = 2, #cmds do aliases[#aliases + 1] = cmds[i] end
        local descKey = KNOWN_COMMANDS[id:upper()]
        out[#out + 1] = {
          id = id,
          primary = cmds[1],
          cmds = cmds,
          aliases = aliases,
          desc = descKey and L[descKey] or nil,
        }
      end
    end
  end
  return out
end

-- Scores a single slash token against tok (with leading "/") and bare (without "/"); returns tier, tight or nil.
local function scoreSlash(lc, tok, bare, isPrimary)
  if lc == tok then return isPrimary and 0 or 2, 0 end
  if lc:sub(1, #tok) == tok then return isPrimary and 1 or 4, #lc - #tok end
  local lbare = lc:sub(2)
  local pos = lbare:find(bare, 1, true)
  if pos then return isPrimary and 5 or 6, pos + (#lbare - #bare) end
  local maxD = fuzzyMax(#bare)
  if maxD > 0 then
    local d = Sources.EditDistance(bare, lbare, maxD)
    if not d and #bare >= 4 and #lbare > #bare + maxD then
      d = Sources.EditDistance(bare, lbare, 1, #bare) or Sources.EditDistance(bare, lbare, 1, #bare + 1)
    end
    if d then return isPrimary and 7 or 8, d * 1000 + abs(#lbare - #bare) end
  end
  return nil
end

-- Searches registered slash commands and appends matching rows to out.
function Sources.SearchCommands(q, out)
  local entries = Sources.ScanCommands()
  local words = q.coreWords or q.words
  for i = 1, #entries do
    local e = entries[i]
    local bestScore, bestTight, matchedAlias
    if q.slash then
      local tok = q.cmdToken
      local bare = tok:sub(2)
      bestScore, bestTight = scoreSlash(lower(e.primary), tok, bare, true)
      for j = 1, #e.aliases do
        local s, t = scoreSlash(lower(e.aliases[j]), tok, bare, false)
        if s and (not bestScore or s < bestScore or (s == bestScore and t < bestTight)) then
          bestScore, bestTight, matchedAlias = s, t, e.aliases[j]
        end
      end
    else
      local pbare = lower(e.primary):gsub("^/", "")
      local laliases
      if #e.aliases > 0 then
        laliases = {}
        for j = 1, #e.aliases do laliases[j] = lower(e.aliases[j]):gsub("^/", "") end
      end
      local extra = lower(e.id) .. (e.desc and (" " .. lower(e.desc)) or "")
      bestScore, bestTight = Sources.Score(pbare, extra, words, laliases)
      if q.coreWords and q.coreWords ~= q.words then
        local s2, t2 = Sources.Score(pbare, extra, q.words, laliases)
        if s2 and (not bestScore or s2 < bestScore or (s2 == bestScore and t2 < bestTight)) then
          bestScore, bestTight = s2, t2
        end
      end
    end
    if bestScore ~= nil then
      local parts = {}
      if e.desc then parts[#parts + 1] = e.desc end
      if #e.aliases > 0 then parts[#parts + 1] = table.concat(e.aliases, ", ") end
      local detail = #parts > 0 and table.concat(parts, " - ") or e.id
      if q.slash and q.cmdArgs and q.cmdArgs ~= "" then
        detail = format(L["Run with: %s"], q.cmdArgs)
      end
      out[#out + 1] = {
        kind = "command",
        tag = LocKey("Command"),
        name = e.primary,
        detail = detail,
        where = matchedAlias or (#e.aliases > 0 and e.aliases[1] or ""),
        cmdId = e.id,
        args = q.slash and (q.cmdArgs or "") or "",
        score = bestScore,
        tight = bestTight or 0,
        priority = q.slash and 0 or 1,
      }
    end
  end
end

-- Executes a slash command result safely via pcall.
function Sources.RunCommand(row)
  local list = _G.SlashCmdList
  local fn = type(list) == "table" and list[row.cmdId]
  if type(fn) ~= "function" then
    GS.Print(L["That slash command is no longer available."])
    return false, "missing"
  end
  local ok, err = pcall(fn, row.args or "", _G.ChatFrame1EditBox)
  if not ok then
    GS.Print(format(L["Could not run %s: %s"], row.name, tostring(err)))
    return false, err
  end
  return true, "command"
end

-- Source 2: Addon settings pages -------------------------------------------------------------------------------------

-- Reads a Blizzard Settings category's display name and id safely.
local function readCategory(cat)
  if type(cat) ~= "table" then return nil, nil end
  local name = type(cat.GetName) == "function" and GS.SafeStr(GS.Call(cat.GetName, cat)) or GS.SafeStr(cat.name)
  local id = type(cat.GetID) == "function" and GS.Call(cat.GetID, cat) or cat.ID
  if name and name ~= "" and id ~= nil then return name, id end
  return nil, nil
end

-- Collects addon settings pages from GrandThemeLink.hub and Blizzard Settings / Interface Options.
function Sources.ScanSettings()
  local out, seen = {}, {}
  local function add(title, detail, openFn, categoryID, legacyFrame, alias)
    if type(title) ~= "string" or title == "" then return end
    local key = Sources.Lower(title)
    if seen[key] then return end
    seen[key] = true
    out[#out + 1] = {
      title = title,
      ltitle = key,
      alias = alias and Sources.Lower(alias) or nil,
      detail = detail,
      openFn = openFn,
      categoryID = categoryID,
      legacyFrame = legacyFrame,
    }
  end

  -- 1. Installed Grand addons registered in the shared minimap hub.
  if Kit and type(Kit.HubAddons) == "function" then
    local ok, list = pcall(Kit.HubAddons)
    if ok and type(list) == "table" then
      for i = 1, #list do
        local e = list[i]
        local title = type(e.display) == "function" and GS.SafeStr(GS.Call(e.display)) or GS.SafeStr(e.display)
        if title and type(e.open) == "function" then
          add(title, L["Grand addon settings"], e.open, nil, nil, e.id)
        end
      end
    end
  end

  -- 2. Blizzard Settings categories (retail / Forever SettingsPanel API).
  local S = _G.Settings
  local SP = _G.SettingsPanel
  if type(SP) == "table" and type(SP.GetAllCategories) == "function" then
    local ok, cats = pcall(SP.GetAllCategories, SP)
    if ok and type(cats) == "table" then
      for _, cat in pairs(cats) do
        local name, id = readCategory(cat)
        if name then add(name, L["Addon settings"], nil, id, nil, nil) end
      end
    end
  end
  if type(S) == "table" and type(S.GetCategory) == "function" then
    local ca = _G.C_AddOns
    local num = type(ca) == "table" and type(ca.GetNumAddOns) == "function" and GS.SafeNum(GS.Call(ca.GetNumAddOns))
      or GS.SafeNum(GS.Call(_G.GetNumAddOns)) or 0
    for i = 1, num do
      local okI, folder, title
      if type(ca) == "table" and type(ca.GetAddOnInfo) == "function" then
        okI, folder, title = pcall(ca.GetAddOnInfo, i)
      elseif type(_G.GetAddOnInfo) == "function" then
        okI, folder, title = pcall(_G.GetAddOnInfo, i)
      end
      if okI then
        for _, probe in ipairs({ GS.SafeStr(title), GS.SafeStr(folder) }) do
          if probe and probe ~= "" then
            local clean = probe:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
            local okC, cat = pcall(S.GetCategory, clean)
            if okC and cat then
              local name, id = readCategory(cat)
              if name then add(name, L["Addon settings"], nil, id, nil, folder) end
            end
          end
        end
      end
    end
  end

  -- 3. Legacy InterfaceOptionsFrame categories if present.
  local legacy = _G.INTERFACEOPTIONS_ADDONCATEGORIES
  if type(legacy) == "table" then
    for i = 1, #legacy do
      local frame = legacy[i]
      if type(frame) == "table" then
        local name = GS.SafeStr(frame.name)
        if name and name ~= "" then
          add(name, L["Addon settings"], nil, nil, frame, nil)
        end
      end
    end
  end

  return out
end

-- Searches discovered addon settings pages and appends matching rows to out.
function Sources.SearchSettings(q, out)
  if q.slash then return end
  local entries = Sources.ScanSettings()
  local suffix = "settings options " .. Sources.Lower(L["Settings"])
  local words = q.coreWords or q.words
  for i = 1, #entries do
    local e = entries[i]
    local aliases = (e.alias and e.alias ~= e.ltitle) and { e.alias } or nil
    local s, t = Sources.Score(e.ltitle, suffix, words, aliases)
    if q.coreWords and q.coreWords ~= q.words then
      local s2, t2 = Sources.Score(e.ltitle, suffix, q.words, aliases)
      if s2 and (not s or s2 < s or (s2 == s and t2 < t)) then s, t = s2, t2 end
    end
    if s ~= nil then
      out[#out + 1] = {
        kind = "settings",
        tag = LocKey("Settings"),
        name = e.title,
        detail = e.detail,
        where = "",
        openFn = e.openFn,
        categoryID = e.categoryID,
        legacyFrame = e.legacyFrame,
        score = s,
        tight = t or 0,
        priority = 1,
      }
    end
  end
end

-- Opens a settings page result safely via pcall.
function Sources.OpenSettingsPage(row)
  if GS.Call(_G.InCombatLockdown) then
    GS.Print(L["Cannot open settings during combat."])
    return false, "combat"
  end
  if type(row.openFn) == "function" then
    local ok, err = pcall(row.openFn)
    if not ok then
      GS.Print(format(L["Could not open %s: %s"], row.name, tostring(err)))
      return false, err
    end
    return true, "settings"
  end
  if row.categoryID ~= nil then
    local S = _G.Settings
    if type(S) == "table" and type(S.OpenToCategory) == "function" then
      local ok, err = pcall(S.OpenToCategory, row.categoryID)
      if not ok then
        GS.Print(format(L["Could not open %s: %s"], row.name, tostring(err)))
        return false, err
      end
      return true, "settings"
    end
  end
  if row.legacyFrame and type(_G.InterfaceOptionsFrame_OpenToCategory) == "function" then
    local ok, err = pcall(_G.InterfaceOptionsFrame_OpenToCategory, row.legacyFrame)
    if not ok then
      GS.Print(format(L["Could not open %s: %s"], row.name, tostring(err)))
      return false, err
    end
    return true, "settings"
  end
  GS.Print(format(L["Could not open %s."], row.name))
  return false, "unavailable"
end

-- Source 3: Registered Grand addon boolean setting toggles -----------------------------------------------------------

local TOGGLE_QUALIFIERS = {
  setting = true, settings = true, toggle = true, toggles = true, option = true, options = true,
}

-- Returns a word list with qualifier tokens removed when at least one qualifier and one other word are present.
local function stripQualifiers(words, qualSet, extraQual)
  if type(words) ~= "table" or #words < 2 then return nil end
  local kept, removed = {}, false
  for i = 1, #words do
    local w = words[i]
    if qualSet[w] or (extraQual and w == extraQual) then
      removed = true
    else
      kept[#kept + 1] = w
    end
  end
  if removed and #kept > 0 then return kept end
  return nil
end

-- Splits a CamelCase addon key into lowercase space-separated words for search matching.
local function spaceCamel(s)
  if type(s) ~= "string" or s == "" then return "" end
  return lower(s:gsub("(%l)(%u)", "%1 %2"):gsub("(%u+)(%u%l)", "%1 %2"))
end

-- Scores a candidate across primary word list, full query words, and qualifier-stripped words; returns best tier, tight.
local function scoreWithQualifiers(primary, sub, aliases, q, stripped)
  local words = q.coreWords or q.words
  local s, t = Sources.Score(primary, sub, words, aliases)
  if q.coreWords and q.coreWords ~= q.words then
    local s2, t2 = Sources.Score(primary, sub, q.words, aliases)
    if s2 and (not s or s2 < s or (s2 == s and t2 < t)) then s, t = s2, t2 end
  end
  if stripped then
    local s3, t3 = Sources.Score(primary, sub, stripped, aliases)
    if s3 and (not s or s3 < s or (s3 == s and t3 < t)) then s, t = s3, t3 end
  end
  return s, t
end

-- Dynamically searches registered Grand addon boolean toggles from GrandThemeLink.settings and appends rows to out.
function Sources.SearchToggles(q, out)
  if q.slash or not (Kit and type(Kit.ListSettings) == "function") then return end
  local okList, entries = pcall(Kit.ListSettings)
  if not okList or type(entries) ~= "table" then return end
  local tagWord = Sources.Lower(L["Setting"])
  local stripped = stripQualifiers(q.words, TOGGLE_QUALIFIERS, tagWord)
  local onTag = "[" .. L["ON"] .. "]"
  local offTag = "[" .. L["OFF"] .. "]"
  for i = 1, #entries do
    local e = entries[i]
    if type(e) == "table" and type(e.get) == "function" and type(e.set) == "function" then
      local okVal, val = pcall(e.get)
      if okVal and not GS.IsSecret(val) then
        local isOn = val and true or false
        local label = GS.SafeStr(e.label) or GS.SafeStr(e.id) or ""
        local addon = GS.SafeStr(e.addon) or ""
        local id = GS.SafeStr(e.id) or ""
        local kw = GS.SafeStr(e.keywords) or ""
        local llabel = Sources.Lower(label)
        local laddon = Sources.Lower(addon)
        local saddon = spaceCamel(addon)
        local lid = lower(id)
        local aliases = { lid }
        if laddon ~= "" then aliases[#aliases + 1] = laddon end
        if saddon ~= "" and saddon ~= laddon then aliases[#aliases + 1] = saddon end
        local sub = saddon .. (kw ~= "" and (" " .. Sources.Lower(kw)) or "") .. " setting settings toggle option " .. tagWord
        local s, t = scoreWithQualifiers(llabel, sub, aliases, q, stripped)
        if s ~= nil then
          out[#out + 1] = {
            kind = "toggle",
            tag = LocKey("Setting"),
            name = label,
            detail = addon,
            where = isOn and onTag or offTag,
            dedupKey = id ~= "" and id or nil,
            entry = e,
            score = s,
            tight = t or 0,
            priority = 1,
          }
        end
      end
    end
  end
end

-- Toggles a registered Grand addon boolean setting safely via pcall, enforcing combatSafe during combat lockdown.
function Sources.ToggleSetting(row)
  local e = type(row) == "table" and row.entry
  if type(e) ~= "table" or type(e.get) ~= "function" or type(e.set) ~= "function" then
    GS.Print(L["That setting is no longer available."])
    return false, "missing"
  end
  local label = GS.SafeStr(e.label) or GS.SafeStr(row.name) or ""
  if e.combatSafe == false and GS.Call(_G.InCombatLockdown) then
    GS.Print(format(L["Cannot change %s during combat."], label))
    return false, "combat"
  end
  local okGet, cur = pcall(e.get)
  if not okGet or GS.IsSecret(cur) then
    GS.Print(format(L["Could not change %s: %s"], label, tostring(cur)))
    return false, "read_failed"
  end
  local nextVal = not (cur and true or false)
  local okSet, errSet = pcall(e.set, nextVal)
  if not okSet then
    GS.Print(format(L["Could not change %s: %s"], label, tostring(errSet)))
    return false, errSet
  end
  local okAfter, afterVal = pcall(e.get)
  local finalVal = (okAfter and not GS.IsSecret(afterVal)) and (afterVal and true or false) or nextVal
  GS.Print(format(L["%s is now %s."], label, finalVal and L["ON"] or L["OFF"]))
  return true, "toggle"
end

-- Source 4: Curated WoW Interface CVars ------------------------------------------------------------------------------

local CVAR_QUALIFIERS = {
  cvar = true, cvars = true, interface = true, toggle = true, toggles = true,
}

-- Curated allowlist of safe, useful boolean WoW Forever / Classic interface CVars.
local CVAR_ALLOWLIST = {
  { name = "autoLootDefault", label = LocKey("Auto Loot"), combatSafe = true,
    keywords = "auto loot looting pickup corpse" },
  { name = "Sound_EnableAllSound", label = LocKey("Master Sound"), combatSafe = true,
    keywords = "sound audio master mute volume" },
  { name = "Sound_EnableMusic", label = LocKey("Music"), combatSafe = true,
    keywords = "sound audio music soundtrack bgm" },
  { name = "Sound_EnableAmbience", label = LocKey("Ambience"), combatSafe = true,
    keywords = "sound audio ambience ambient environment" },
  { name = "Sound_EnableDialog", label = LocKey("Dialog Sound"), combatSafe = true,
    keywords = "sound audio dialog dialogue voice speech" },
  { name = "Sound_EnableSoundWhenGameIsInBG", label = LocKey("Sound in Background"), combatSafe = true,
    keywords = "sound audio background tabbed alt tab unfocused" },
  { name = "nameplateShowEnemies", label = LocKey("Enemy Nameplates"), combatSafe = false,
    keywords = "nameplate nameplates enemy enemies hostile bars" },
  { name = "nameplateShowFriends", label = LocKey("Friendly Nameplates"), combatSafe = false,
    keywords = "nameplate nameplates friendly friend allies bars" },
  { name = "nameplateShowAll", label = LocKey("Always Show Nameplates"), combatSafe = false,
    keywords = "nameplate nameplates all always show bars" },
  { name = "enableFloatingCombatText", label = LocKey("Floating Combat Text"), combatSafe = true,
    keywords = "combat text floating fct damage healing numbers" },
  { name = "autoSelfCast", label = LocKey("Auto Self Cast"), combatSafe = true,
    keywords = "self cast auto spell targeting" },
  { name = "instantQuestText", label = LocKey("Instant Quest Text"), combatSafe = true,
    keywords = "quest text instant fast scrolling" },
  { name = "lockActionBars", label = LocKey("Lock Action Bars"), combatSafe = false,
    keywords = "action bar bars lock locked hotbar" },
  { name = "alwaysShowActionBars", label = LocKey("Always Show Action Bars"), combatSafe = false,
    keywords = "action bar bars always show grid hotbar" },
  { name = "cameraWaterCollision", label = LocKey("Camera Water Collision"), combatSafe = true,
    keywords = "camera water collision swim surface" },
  { name = "showHelm", label = LocKey("Show Helm"), combatSafe = true,
    keywords = "helm helmet head gear appearance" },
  { name = "showCloak", label = LocKey("Show Cloak"), combatSafe = true,
    keywords = "cloak cape back gear appearance" },
}

-- Reads a CVar value string via C_CVar.GetCVar or global GetCVar safely; returns value string and API source, or nil.
local function readCVar(name)
  local api = _G.C_CVar
  if type(api) == "table" and type(api.GetCVar) == "function" then
    local ok, v = pcall(api.GetCVar, name)
    if ok and not GS.IsSecret(v) and v ~= nil then
      return tostring(v), "C_CVar"
    end
  end
  if type(_G.GetCVar) == "function" then
    local ok, v = pcall(_G.GetCVar, name)
    if ok and not GS.IsSecret(v) and v ~= nil then
      return tostring(v), "global"
    end
  end
  return nil, nil
end

-- Writes a CVar string value via the matching API safely inside pcall.
local function writeCVar(name, value, source)
  local api = _G.C_CVar
  if source == "C_CVar" and type(api) == "table" and type(api.SetCVar) == "function" then
    return pcall(api.SetCVar, name, value)
  end
  if source == "global" and type(_G.SetCVar) == "function" then
    return pcall(_G.SetCVar, name, value)
  end
  if type(api) == "table" and type(api.SetCVar) == "function" then
    return pcall(api.SetCVar, name, value)
  end
  if type(_G.SetCVar) == "function" then
    return pcall(_G.SetCVar, name, value)
  end
  return false, "no_cvar_api"
end

-- True when a CVar string value represents an enabled boolean state.
local function cvarIsOn(raw)
  return raw == "1" or lower(raw) == "true"
end

-- Searches available allowlisted interface CVars (skipping any nil on this client) and appends matching rows to out.
function Sources.SearchCVars(q, out)
  if q.slash then return end
  local tagWord = Sources.Lower(L["CVar"])
  local stripped = stripQualifiers(q.words, CVAR_QUALIFIERS, tagWord)
  local onTag = "[" .. L["ON"] .. "]"
  local offTag = "[" .. L["OFF"] .. "]"
  for i = 1, #CVAR_ALLOWLIST do
    local c = CVAR_ALLOWLIST[i]
    local raw, src = readCVar(c.name)
    if raw ~= nil then
      local label = L[c.label]
      local llabel = Sources.Lower(label)
      local lname = lower(c.name)
      local aliases = { lname }
      local sub = lname .. " " .. c.keywords .. " cvar cvars interface toggle " .. tagWord
      local s, t = scoreWithQualifiers(llabel, sub, aliases, q, stripped)
      if s ~= nil then
        out[#out + 1] = {
          kind = "cvar",
          tag = LocKey("CVar"),
          name = label,
          detail = c.name,
          where = cvarIsOn(raw) and onTag or offTag,
          dedupKey = c.name,
          cvar = c.name,
          combatSafe = c.combatSafe,
          cvarSource = src,
          score = s,
          tight = t or 0,
          priority = 1,
        }
      end
    end
  end
end

-- Toggles a curated boolean interface CVar safely via pcall, enforcing combatSafe during combat lockdown.
function Sources.ToggleCVar(row)
  if type(row) ~= "table" or type(row.cvar) ~= "string" then
    GS.Print(L["That CVar is no longer available."])
    return false, "missing"
  end
  if row.combatSafe == false and GS.Call(_G.InCombatLockdown) then
    GS.Print(format(L["Cannot change %s during combat."], row.name))
    return false, "combat"
  end
  local raw, src = readCVar(row.cvar)
  if raw == nil then
    GS.Print(format(L["CVar %s is not available on this client."], row.cvar))
    return false, "missing"
  end
  local nextVal = not cvarIsOn(raw)
  local okSet, errSet = writeCVar(row.cvar, nextVal and "1" or "0", src or row.cvarSource)
  if not okSet then
    GS.Print(format(L["Could not change %s: %s"], row.name, tostring(errSet)))
    return false, errSet
  end
  local afterRaw = readCVar(row.cvar)
  local finalVal = afterRaw ~= nil and cvarIsOn(afterRaw) or nextVal
  GS.Print(format(L["%s is now %s."], row.name, finalVal and L["ON"] or L["OFF"]))
  return true, "cvar"
end

-- Source 5: QuestieDB NPCs, quests, services & Blizzard map places ---------------------------------------------------

Sources.SERVICE_KINDS = {
  repair = "REPAIR", inn = "INNKEEPER", flight = "FLIGHT_MASTER", bank = "BANKER", auction = "AUCTIONEER",
  stable = "STABLEMASTER", battle = "BATTLEMASTER", vendor = "VENDOR", trainer = "TRAINER", spirit = "SPIRIT_HEALER",
}
local SERVICE_ALIASES = {
  repairs = "repair", smith = "repair", blacksmith = "repair", weaponsmith = "repair", fix = "repair",
  innkeeper = "inn", hearth = "inn", hearthstone = "inn", rest = "inn", tavern = "inn",
  fp = "flight", flightmaster = "flight", gryphon = "flight", taxi = "flight", wyvern = "flight",
  bat = "flight", hippogryph = "flight", windrider = "flight", fly = "flight",
  banker = "bank", vault = "bank",
  ah = "auction", auctioneer = "auction", auctionhouse = "auction",
  stables = "stable", stablemaster = "stable", pet = "stable",
  bg = "battle", battlemaster = "battle", battleground = "battle",
  vendors = "vendor", shop = "vendor", shops = "vendor", store = "vendor", stores = "vendor",
  merchant = "vendor", merchants = "vendor", sell = "vendor", seller = "vendor", junk = "vendor",
  buy = "vendor", dealer = "vendor",
  trainers = "trainer", train = "trainer",
  healer = "spirit", graveyard = "spirit", spirithealer = "spirit",
}
local NEAR_WORDS = {
  nearest = true, nearby = true, closest = true, near = true, close = true, find = true, locate = true,
}
local VENDOR_WORDS = {
  vendor = true, vendors = true, shop = true, shops = true, store = true, stores = true,
  merchant = true, merchants = true, sell = true, seller = true, junk = true, buy = true, dealer = true,
}
local AMMO_WORDS = {
  ammo = "any", ammunition = "any", projectile = "any", projectiles = "any",
  arrow = "arrow", arrows = "arrow", bowyer = "arrow", fletcher = "arrow",
  bullet = "bullet", bullets = "bullet", shot = "bullet", shots = "bullet",
  shell = "bullet", shells = "bullet", gunsmith = "bullet",
}
local SPECIALTY_WORDS = {
  armor = "armor", armour = "armor", armorer = "armor", armourer = "armor", armorsmith = "armor",
  cloth = "armor", leather = "armor", mail = "armor", plate = "armor", shield = "armor", shields = "armor",
  goods = "goods", general = "goods", supplies = "goods", supply = "goods",
  trade = "trade", tradegoods = "trade",
  reagent = "reagents", reagents = "reagents", alchemy = "reagents", poison = "reagents", poisons = "reagents",
  food = "food", drink = "food", drinks = "food", water = "food", bread = "food",
  baker = "food", bakery = "food", butcher = "food", grocer = "food", groceries = "food",
  bartender = "food", barmaid = "food", provisioner = "food", provisions = "food",
  refreshments = "food", meat = "food", fish = "food", cheese = "food", fruit = "food", fungus = "food",
}
local ARMOR_SUBTYPES = {
  cloth = "cloth", leather = "leather", mail = "mail", plate = "plate", shield = "shield", shields = "shield",
}

local ARROW_TITLES = {
  "bowyer", "bow merchant", "bows", "fletcher", "arrow",
}
local BULLET_TITLES = {
  "gunsmith", "gun merchant", "guns", "bullet", "shot", "shell",
}
local GENERIC_AMMO_TITLES = {
  "ammunition", "ammo", "projectile",
}
local ARMOR_TITLES = {
  "armor", "armour", "armorer", "armourer", "armorsmith", "shield",
  "cloth", "leather", "mail", "plate", "outfitter", "haberdasher",
}
local GOODS_PRIMARY_TITLES = { "general", "goods", "supplies", "supply" }
local GOODS_FALLBACK_TITLES = { "trade", "merchant" }
local TRADE_PRIMARY_TITLES = { "trade" }
local TRADE_FALLBACK_TITLES = { "supplies", "goods" }
local REAGENT_TITLES = { "reagent", "alchemy", "alchem", "poison", "herb" }
local FOOD_TITLES = {
  "food", "drink", "innkeeper", "bartender", "barmaid", "baker", "butcher", "grocer",
  "provision", "bread", "meat", "fish", "cheese", "fruit", "pie", "mushroom", "wine", "ale", "waitress", "waiter",
}
local VENDOR_FALLBACK_TITLES = { "vendor", "merchant", "supplies", "goods", "shop", "store" }
local TRAINER_FALLBACK_TITLES = {
  "trainer", "lehrer", "maître", "maitre", "instructor", "treinador", "наставник", "상급자", "训练师", "訓練師",
}
local WEAPON_MASTER_TITLES = {
  "weapon master", "weapons master", "waffenmeister", "maître d'armes", "maitre d'armes",
  "maestro de armas", "mestre de armas", "мастер оружия", "무기 전문가", "武器大师", "武器大師",
}
local RIDING_TRAINER_TITLES = {
  "riding trainer", "riding instructor", "mechanostrider pilot", "reitlehrer", "instructeur de monte",
  "maître de monte", "maitre de monte", "instructor de equitación", "instructor de equitacion",
  "treinador de montaria", "учитель верховой езды", "타기 전문가", "骑术训练师", "騎術訓練師",
}

-- WoW Classic/Forever class tokens (WARLOCK before MAGE because Korean "흑마법사" contains "마법사").
local CLASS_ORDER = {
  "HUNTER", "WARRIOR", "WARLOCK", "MAGE", "PRIEST", "ROGUE", "DRUID", "PALADIN", "SHAMAN",
}
local CLASS_WORDS = {
  hunter = "HUNTER", hunters = "HUNTER", ["jäger"] = "HUNTER", jager = "HUNTER",
  cazador = "HUNTER", cazadora = "HUNTER", cazadores = "HUNTER",
  chasseur = "HUNTER", chasseuse = "HUNTER", chasseurs = "HUNTER",
  ["사냥꾼"] = "HUNTER", ["caçador"] = "HUNTER", ["caçadora"] = "HUNTER", cacador = "HUNTER",
  ["охотник"] = "HUNTER", ["охотница"] = "HUNTER", ["猎人"] = "HUNTER", ["獵人"] = "HUNTER",

  warrior = "WARRIOR", warriors = "WARRIOR", krieger = "WARRIOR", kriegerin = "WARRIOR",
  guerrero = "WARRIOR", guerrera = "WARRIOR", guerreros = "WARRIOR",
  guerrier = "WARRIOR", ["guerrière"] = "WARRIOR", guerriere = "WARRIOR", guerriers = "WARRIOR",
  ["전사"] = "WARRIOR", guerreiro = "WARRIOR", guerreira = "WARRIOR",
  ["воин"] = "WARRIOR", ["战士"] = "WARRIOR", ["戰士"] = "WARRIOR",

  mage = "MAGE", mages = "MAGE", magier = "MAGE", magierin = "MAGE",
  mago = "MAGE", maga = "MAGE", magos = "MAGE",
  ["마법사"] = "MAGE", ["маг"] = "MAGE", ["法师"] = "MAGE", ["法師"] = "MAGE",

  priest = "PRIEST", priests = "PRIEST", priester = "PRIEST", priesterin = "PRIEST",
  sacerdote = "PRIEST", sacerdotisa = "PRIEST", sacerdotes = "PRIEST",
  ["prêtre"] = "PRIEST", ["prêtresse"] = "PRIEST", pretre = "PRIEST", ["prêtres"] = "PRIEST",
  ["사제"] = "PRIEST", ["жрец"] = "PRIEST", ["жрица"] = "PRIEST", ["牧师"] = "PRIEST", ["牧師"] = "PRIEST",

  rogue = "ROGUE", rogues = "ROGUE", rouge = "ROGUE",
  schurke = "ROGUE", schurkin = "ROGUE", schurken = "ROGUE",
  ["pícaro"] = "ROGUE", ["pícara"] = "ROGUE", picaro = "ROGUE", ["pícaros"] = "ROGUE",
  voleur = "ROGUE", voleuse = "ROGUE", voleurs = "ROGUE",
  ["도적"] = "ROGUE", ladino = "ROGUE", ladina = "ROGUE",
  ["разбойник"] = "ROGUE", ["разбойница"] = "ROGUE", ["潜行者"] = "ROGUE", ["盜賊"] = "ROGUE",

  warlock = "WARLOCK", warlocks = "WARLOCK", hexenmeister = "WARLOCK", hexenmeisterin = "WARLOCK",
  brujo = "WARLOCK", bruja = "WARLOCK", brujos = "WARLOCK",
  ["démoniste"] = "WARLOCK", demoniste = "WARLOCK", ["démonistes"] = "WARLOCK",
  ["흑마법사"] = "WARLOCK", bruxo = "WARLOCK", bruxa = "WARLOCK",
  ["чернокнижник"] = "WARLOCK", ["чернокнижница"] = "WARLOCK", ["术士"] = "WARLOCK", ["術士"] = "WARLOCK",

  druid = "DRUID", druids = "DRUID", druide = "DRUID", druidin = "DRUID", druiden = "DRUID",
  druida = "DRUID", druidas = "DRUID", druidesse = "DRUID", druides = "DRUID",
  ["드루이드"] = "DRUID", ["друид"] = "DRUID", ["德鲁伊"] = "DRUID", ["德魯伊"] = "DRUID",

  paladin = "PALADIN", paladins = "PALADIN", paladine = "PALADIN",
  ["paladín"] = "PALADIN", paladines = "PALADIN",
  ["성기사"] = "PALADIN", paladino = "PALADIN", paladina = "PALADIN",
  ["паладин"] = "PALADIN", ["圣骑士"] = "PALADIN", ["聖騎士"] = "PALADIN",

  shaman = "SHAMAN", shamans = "SHAMAN", schamane = "SHAMAN", schamanin = "SHAMAN", schamanen = "SHAMAN",
  ["chamán"] = "SHAMAN", chaman = "SHAMAN", chamanes = "SHAMAN", chamane = "SHAMAN", chamans = "SHAMAN",
  ["주술사"] = "SHAMAN", ["xamã"] = "SHAMAN", xama = "SHAMAN",
  ["шаман"] = "SHAMAN", ["шаманка"] = "SHAMAN", ["萨满"] = "SHAMAN", ["萨满祭司"] = "SHAMAN", ["薩滿"] = "SHAMAN",
}
local CLASS_SUB_PATTERNS = {
  HUNTER  = { "hunter", "jäger", "cazador", "chasseur", "사냥꾼", "caçador", "охотник", "猎人", "獵人" },
  WARRIOR = { "warrior", "krieger", "guerrero", "guerrier", "전사", "guerreiro", "воин", "战士", "戰士" },
  WARLOCK = { "warlock", "hexenmeister", "brujo", "démoniste", "흑마법사", "bruxo", "чернокнижник", "术士", "術士" },
  MAGE    = { "mage", "magier", "mago", "마법사", "маг", "法师", "法師" },
  PRIEST  = { "priest", "priester", "sacerdote", "prêtre", "사제", "жрец", "牧师", "牧師" },
  ROGUE   = { "rogue", "schurke", "pícaro", "voleur", "도적", "ladino", "разбойник", "潜行者", "盜賊" },
  DRUID   = { "druid", "druide", "druida", "드루이드", "друид", "德鲁伊", "德魯伊" },
  PALADIN = { "paladin", "paladín", "성기사", "paladino", "паладин", "圣骑士", "聖騎士" },
  SHAMAN  = { "shaman", "schamane", "chamán", "chaman", "주술사", "xamã", "шаман", "萨满", "薩滿" },
}

-- Primary (9) and secondary (3) professions in WoW Classic/Forever across all supported languages.
local PROFESSION_ORDER = {
  "ALCHEMY", "BLACKSMITHING", "ENCHANTING", "ENGINEERING", "HERBALISM",
  "LEATHERWORKING", "MINING", "SKINNING", "TAILORING", "COOKING", "FIRST_AID", "FISHING",
}
local PROFESSION_SKILLS = {
  alchemy = "ALCHEMY", alchemie = "ALCHEMY", alquimia = "ALCHEMY", alchimie = "ALCHEMY",
  ["연금술"] = "ALCHEMY", ["алхимия"] = "ALCHEMY", ["炼金术"] = "ALCHEMY", ["鍊金術"] = "ALCHEMY",

  blacksmithing = "BLACKSMITHING", schmiedekunst = "BLACKSMITHING", ["herrería"] = "BLACKSMITHING",
  herreria = "BLACKSMITHING", forge = "BLACKSMITHING", ["대장기술"] = "BLACKSMITHING",
  ferraria = "BLACKSMITHING", ["кузнечное дело"] = "BLACKSMITHING", ["锻造"] = "BLACKSMITHING", ["鍛造"] = "BLACKSMITHING",

  enchanting = "ENCHANTING", verzauberkunst = "ENCHANTING", encantamiento = "ENCHANTING",
  enchantement = "ENCHANTING", ["마법부여"] = "ENCHANTING", encantamento = "ENCHANTING",
  ["наложение чар"] = "ENCHANTING", ["附魔"] = "ENCHANTING",

  engineering = "ENGINEERING", ingenieurskunst = "ENGINEERING", ["ingeniería"] = "ENGINEERING",
  ingenieria = "ENGINEERING", ["ingénierie"] = "ENGINEERING", ingenierie = "ENGINEERING",
  ["기계공학"] = "ENGINEERING", engenharia = "ENGINEERING", ["инженерное дело"] = "ENGINEERING",
  ["工程学"] = "ENGINEERING", ["工程學"] = "ENGINEERING",

  herbalism = "HERBALISM", ["kräuterkunde"] = "HERBALISM", krauterkunde = "HERBALISM",
  ["herboristería"] = "HERBALISM", herboristeria = "HERBALISM", herboristerie = "HERBALISM",
  ["약초채집"] = "HERBALISM", herborismo = "HERBALISM", ["травничество"] = "HERBALISM",
  ["草药学"] = "HERBALISM", ["草藥學"] = "HERBALISM",

  leatherworking = "LEATHERWORKING", lederverarbeitung = "LEATHERWORKING", ["peletería"] = "LEATHERWORKING",
  peleteria = "LEATHERWORKING", ["travail du cuir"] = "LEATHERWORKING", ["가죽세공"] = "LEATHERWORKING",
  couraria = "LEATHERWORKING", ["кожевничество"] = "LEATHERWORKING", ["制皮"] = "LEATHERWORKING", ["製皮"] = "LEATHERWORKING",

  mining = "MINING", bergbau = "MINING", ["minería"] = "MINING", mineria = "MINING",
  minage = "MINING", ["채광"] = "MINING", ["mineração"] = "MINING", mineracao = "MINING",
  ["горное дело"] = "MINING", ["采矿"] = "MINING", ["採礦"] = "MINING",

  skinning = "SKINNING", ["kürschnerei"] = "SKINNING", kurschnerei = "SKINNING",
  desuello = "SKINNING", ["dépeçage"] = "SKINNING", depecage = "SKINNING",
  ["무두질"] = "SKINNING", esfolamento = "SKINNING", ["снятие шкур"] = "SKINNING",
  ["剥皮"] = "SKINNING", ["剝皮"] = "SKINNING",

  tailoring = "TAILORING", schneiderei = "TAILORING", ["sastrería"] = "TAILORING", sastreria = "TAILORING",
  couture = "TAILORING", ["재봉술"] = "TAILORING", alfaiataria = "TAILORING",
  ["портняжное дело"] = "TAILORING", ["裁缝"] = "TAILORING", ["裁縫"] = "TAILORING",

  cooking = "COOKING", kochkunst = "COOKING", cocina = "COOKING", cuisine = "COOKING",
  ["요리"] = "COOKING", ["culinária"] = "COOKING", culinaria = "COOKING",
  ["кулинария"] = "COOKING", ["烹饪"] = "COOKING", ["烹飪"] = "COOKING",

  ["first aid"] = "FIRST_AID", ["erste hilfe"] = "FIRST_AID", ["primeros auxilios"] = "FIRST_AID",
  secourisme = "FIRST_AID", ["응급치료"] = "FIRST_AID", ["primeiros socorros"] = "FIRST_AID",
  ["первая помощь"] = "FIRST_AID", ["急救"] = "FIRST_AID",

  fishing = "FISHING", angeln = "FISHING", pesca = "FISHING", ["pêche"] = "FISHING", peche = "FISHING",
  ["낚시"] = "FISHING", ["рыбная ловля"] = "FISHING", ["钓鱼"] = "FISHING", ["釣魚"] = "FISHING",
}
local PROFESSION_EXTRA_WORDS = {
  alchemist = "ALCHEMY", blacksmith = "BLACKSMITHING", weaponsmith = "BLACKSMITHING", armorsmith = "BLACKSMITHING",
  enchanter = "ENCHANTING", engineer = "ENGINEERING", herbalist = "HERBALISM",
  leatherworker = "LEATHERWORKING", miner = "MINING", skinner = "SKINNING",
  tailor = "TAILORING", cook = "COOKING", fisherman = "FISHING", angler = "FISHING",
}
local PROFESSION_SUB_PATTERNS = {
  ALCHEMY        = { "alchemy", "alchemist", "alchemie", "alchim", "alquim", "연금술", "алхим", "炼金", "鍊金" },
  BLACKSMITHING  = { "blacksmith", "armorsmith", "weaponsmith", "schmied", "herrer", "forge", "대장", "ferrar", "кузнец", "锻造", "鍛造" },
  ENCHANTING     = { "enchant", "verzauber", "encantam", "마법부여", "наложени", "附魔" },
  ENGINEERING    = { "engineer", "ingenieur", "ingenier", "ingénier", "기계공학", "engenhar", "инженер", "工程" },
  HERBALISM      = { "herbal", "kräuter", "herborist", "약초", "травник", "травнич", "草药", "草藥" },
  LEATHERWORKING = { "leatherwork", "dragonscale", "elemental leather", "tribal leather", "lederverarbeit", "peleter", "travail du cuir", "가죽세공", "courar", "кожевн", "制皮", "製皮" },
  MINING         = { "mining", "miner", "bergbau", "minería", "minage", "채광", "mineraç", "горн", "采矿", "採礦" },
  SKINNING       = { "skinning", "skinner", "kürschner", "desuello", "dépeç", "무두질", "esfola", "сняти", "剥皮", "剝皮" },
  TAILORING      = { "tailor", "schneider", "sastrer", "coutur", "재봉", "alfaiat", "портн", "裁缝", "裁縫" },
  COOKING        = { "cooking", "cook", "koch", "cocin", "cuisin", "요리", "culinár", "кулинар", "烹饪", "烹飪" },
  FIRST_AID      = { "first aid", "trauma surgeon", "erste hilfe", "primeros auxilios", "secouris", "응급치료", "primeiros socorros", "первой помощи", "первая помощь", "急救" },
  FISHING        = { "fishing", "fisherman", "angel", "pesca", "pêche", "낚시", "рыб", "钓鱼", "釣魚" },
}
local RANKS = { [1] = LocKey("elite"), [2] = LocKey("rare elite"), [3] = LocKey("boss"), [4] = LocKey("rare") }

-- Ordered vocabulary for deterministic fuzzy matching of proximity (len >= 6) and service words (len >= 4).
local FUZZY_NEAR_LIST = { "nearest", "nearby", "closest", "locate" }
local FUZZY_SERVICE_LIST = {
  { "armor", "specialty", "armor" },
  { "armour", "specialty", "armor" },
  { "armorer", "specialty", "armor" },
  { "armorsmith", "specialty", "armor" },
  { "cloth", "specialty", "armor", "cloth" },
  { "leather", "specialty", "armor", "leather" },
  { "plate", "specialty", "armor", "plate" },
  { "shield", "specialty", "armor", "shield" },
  { "ammo", "ammo", "any" },
  { "ammunition", "ammo", "any" },
  { "arrow", "ammo", "arrow" },
  { "arrows", "ammo", "arrow" },
  { "bullet", "ammo", "bullet" },
  { "bullets", "ammo", "bullet" },
  { "shells", "ammo", "bullet" },
  { "bowyer", "ammo", "arrow" },
  { "gunsmith", "ammo", "bullet" },
  { "fletcher", "ammo", "arrow" },
  { "hunter", "class", "HUNTER" },
  { "warrior", "class", "WARRIOR" },
  { "priest", "class", "PRIEST" },
  { "rogue", "class", "ROGUE" },
  { "warlock", "class", "WARLOCK" },
  { "druid", "class", "DRUID" },
  { "paladin", "class", "PALADIN" },
  { "shaman", "class", "SHAMAN" },
  { "blacksmithing", "profession", "BLACKSMITHING" },
  { "enchanting", "profession", "ENCHANTING" },
  { "engineering", "profession", "ENGINEERING" },
  { "herbalism", "profession", "HERBALISM" },
  { "leatherworking", "profession", "LEATHERWORKING" },
  { "skinning", "profession", "SKINNING" },
  { "tailoring", "profession", "TAILORING" },
  { "cooking", "profession", "COOKING" },
  { "fishing", "profession", "FISHING" },
  { "repair", "kind", "repair" },
  { "repairs", "kind", "repair" },
  { "blacksmith", "kind", "repair" },
  { "smith", "kind", "repair" },
  { "vendor", "vendor", true },
  { "shop", "vendor", true },
  { "store", "vendor", true },
  { "merchant", "vendor", true },
  { "goods", "specialty", "goods" },
  { "general", "specialty", "goods" },
  { "supplies", "specialty", "goods" },
  { "trade", "specialty", "trade" },
  { "reagents", "specialty", "reagents" },
  { "reagent", "specialty", "reagents" },
  { "food", "specialty", "food" },
  { "drink", "specialty", "food" },
  { "innkeeper", "kind", "inn" },
  { "hearth", "kind", "inn" },
  { "flight", "kind", "flight" },
  { "flightmaster", "kind", "flight" },
  { "gryphon", "kind", "flight" },
  { "wyvern", "kind", "flight" },
  { "bank", "kind", "bank" },
  { "banker", "kind", "bank" },
  { "auction", "kind", "auction" },
  { "auctioneer", "kind", "auction" },
  { "stable", "kind", "stable" },
  { "stablemaster", "kind", "stable" },
  { "battle", "kind", "battle" },
  { "battlemaster", "kind", "battle" },
  { "trainer", "kind", "trainer" },
  { "spirit", "kind", "spirit" },
  { "healer", "kind", "spirit" },
}

-- Returns the canonical English class token (e.g. "HUNTER") for a class word in any supported language, or nil.
function Sources.ClassForWord(word)
  if type(word) ~= "string" or word == "" then return nil end
  local w = Sources.Lower(word)
  if CLASS_WORDS[w] then return CLASS_WORDS[w] end
  for _, tblName in ipairs({ "LOCALIZED_CLASS_NAMES_MALE", "LOCALIZED_CLASS_NAMES_FEMALE" }) do
    local tbl = _G[tblName]
    if type(tbl) == "table" then
      for i = 1, #CLASS_ORDER do
        local token = CLASS_ORDER[i]
        local ok, loc = pcall(function() return tbl[token] end)
        loc = ok and GS.SafeStr(loc) or nil
        if loc and Sources.Lower(loc) == w then return token end
      end
    end
  end
  return nil
end

-- Returns the canonical profession key (e.g. "SKINNING") for a full skill line name, or nil.
function Sources.ProfessionForSkill(name)
  if type(name) ~= "string" or name == "" then return nil end
  return PROFESSION_SKILLS[Sources.Lower(name)]
end

-- Returns the canonical profession key for a single query word (e.g. "alchemy", "skinner"), or nil.
function Sources.ProfessionForWord(word)
  if type(word) ~= "string" or word == "" then return nil end
  local w = Sources.Lower(word)
  return PROFESSION_SKILLS[w] or PROFESSION_EXTRA_WORDS[w]
end

-- Returns the canonical service kind for an English keyword or alias, or nil.
function Sources.ServiceKind(word)
  if type(word) ~= "string" then return nil end
  word = Sources.Lower(word)
  return Sources.SERVICE_KINDS[word] and word or SERVICE_ALIASES[word]
end

-- Classifies an exact lowercase word into (category, value, subFilter), or nil.
function Sources.ClassifyWord(word)
  if type(word) ~= "string" or word == "" then return nil end
  local w = Sources.Lower(word)
  if NEAR_WORDS[w] then return "near", true end
  if AMMO_WORDS[w] then return "ammo", AMMO_WORDS[w] end
  local spec = SPECIALTY_WORDS[w]
  if spec then return "specialty", spec, ARMOR_SUBTYPES[w] end
  if VENDOR_WORDS[w] then return "vendor", true end
  local kind = Sources.ServiceKind(w)
  if kind then return "kind", kind end
  local cls = Sources.ClassForWord(w)
  if cls then return "class", cls end
  local prof = Sources.ProfessionForWord(w)
  if prof then return "profession", prof end
  return nil
end

-- Fuzzy-matches a misspelled word (length >= 4) against proximity/service vocabulary; returns category, value, sub, dist.
function Sources.FuzzyClassifyWord(word, allowNear)
  if type(word) ~= "string" or #word < 4 then return nil end
  local w = Sources.Lower(word)
  local maxD = fuzzyMax(#w)
  if allowNear then
    for i = 1, #FUZZY_NEAR_LIST do
      local d = Sources.EditDistance(w, FUZZY_NEAR_LIST[i], maxD)
      if d then return "near", true, nil, d end
    end
  end
  local best, bestD
  for i = 1, #FUZZY_SERVICE_LIST do
    local entry = FUZZY_SERVICE_LIST[i]
    local d = Sources.EditDistance(w, entry[1], maxD)
    if d and (not bestD or d < bestD) then
      best, bestD = entry, d
      if d == 1 then break end
    end
  end
  if best then return best[2], best[3], best[4], bestD end
  return nil
end

-- True when the bitmask flag is set on numeric flags (Lua 5.1 bit-free arithmetic).
local function hasBit(flags, mask)
  if not (GS.SafeNum(flags) and GS.SafeNum(mask)) or mask <= 0 then return false end
  return floor(flags / mask) % 2 == 1
end

-- Parses a Lua table literal from QuestieDB ZoneDB safely with an empty environment.
local function tableFrom(source)
  if type(source) == "table" then return source end
  local chunk = type(source) == "string" and loadstring(source)
  if not chunk then return nil end
  if setfenv then setfenv(chunk, {}) end
  local ok, value = pcall(chunk)
  return ok and type(value) == "table" and value or nil
end

local qdbFit, npcIndex, questIndex, ammoIndex, armorIndex, zoneIndex

-- Clears cached QuestieDB and zone indices so they rebuild on the next search.
function Sources.Forget()
  qdbFit, npcIndex, questIndex, ammoIndex, armorIndex, zoneIndex = nil, nil, nil, nil, nil, nil
end

-- Acquires LibQuestieDB through the public contract API, or returns nil and a reason.
local function getQuestieLib()
  local get = _G.GetLibQuestieDB
  if type(get) == "function" then
    local ok, lib = pcall(get, Sources.QDB_CONTRACT, "GrandSpotlight")
    if ok and type(lib) == "table" then return lib end
    return nil, "failed"
  end
  local lib = _G.LibQuestieDB
  if lib == nil then return nil, "missing" end
  if type(lib) ~= "table" or type(lib.RequireContract) ~= "function" then return nil, "failed" end
  local ok, fits = pcall(lib.RequireContract, Sources.QDB_OLD_CONTRACT)
  if not (ok and fits) then return nil, "failed" end
  return lib
end

-- Validates and caches QuestieDB handles, or returns nil and "missing" | "waiting" | "failed".
function Sources.QuestieFit()
  if qdbFit then return qdbFit end
  local Q = _G.Questie
  if type(Q) == "table" and type(Q.API) == "table" and Q.API.isReady == false then
    return nil, "waiting"
  end
  local lib, why = getQuestieLib()
  if not lib then return nil, why end
  local zoneDB
  if type(lib.Support) == "table" and type(lib.Support.Get) == "function" then
    zoneDB = GS.Call(lib.Support.Get, "ZoneDB")
  end
  local private = type(zoneDB) == "table" and zoneDB.private
  if type(private) ~= "table" then return nil, "failed" end
  local area, parent = tableFrom(private.areaIdToUiMapId), tableFrom(private.subZoneToParentZone)
  local flags = type(lib.Enum) == "table" and lib.Enum.npcFlags
  if not (area and parent and type(flags) == "table") then return nil, "failed" end
  if type(lib.Npc) ~= "table" or type(lib.Npc.GetAllIds) ~= "function" or type(lib.Npc.spawns) ~= "function" then
    return nil, "failed"
  end
  qdbFit = {
    lib = lib,
    flags = flags,
    area = area,
    parent = parent,
    areaOver = tableFrom(private.areaIdToUiMapIdOverride) or {},
    parentOver = tableFrom(private.subZoneToParentZoneOverride) or {},
  }
  return qdbFit
end

-- Resolves a QuestieDB area id to a WoW uiMapID.
local function uiMapForArea(fit, area)
  if not (fit and type(area) == "number") then return nil end
  local id = area
  for _ = 1, 3 do
    local ui = fit.areaOver[id]
    if ui == nil then ui = fit.area[id] end
    if type(ui) == "number" then return ui > 0 and ui or nil end
    id = fit.parentOver[id] or fit.parent[id]
    if type(id) ~= "number" then return nil end
  end
  return nil
end

-- Converts a QuestieDB spawn table into { uiMap, u, v, map?, x?, y? } points.
local function spawnPoints(fit, spawns)
  local out = {}
  if type(spawns) ~= "table" then return out end
  local n = 0
  for area, list in pairs(spawns) do
    local ui = uiMapForArea(fit, area)
    if ui and type(list) == "table" then
      for i = 1, #list do
        local c = list[i]
        if type(c) == "table" and type(c[1]) == "number" and type(c[2]) == "number"
          and c[1] >= 0 and c[1] <= 100 and c[2] >= 0 and c[2] <= 100 then
          local u, v = c[1] / 100, c[2] / 100
          local map, x, y = GS.ToWorld(ui, u, v)
          out[#out + 1] = { uiMap = ui, u = u, v = v, map = map, x = x, y = y }
          n = n + 1
          if n >= Sources.MAX_POINTS then return out end
        end
      end
    end
  end
  return out
end

-- Builds the in-memory NPC index from QuestieDB in sliced steps.
local function buildNpcIndex(lib)
  local ids = GS.Call(lib.Npc.GetAllIds)
  if type(ids) ~= "table" then return {} end
  local out, npc = {}, lib.Npc
  for i = 1, #ids do
    local id = ids[i]
    local name = GS.SafeStr(GS.Call(npc.name, id))
    if name and name ~= "" then
      local sub = GS.SafeStr(GS.Call(npc.subName, id))
      local fac = GS.SafeStr(GS.Call(npc.friendlyToFaction, id))
      local flags = GS.SafeNum(GS.Call(npc.npcFlags, id)) or 0
      local rank = GS.SafeNum(GS.Call(npc.rank, id)) or 0
      out[#out + 1] = {
        id = id,
        name = name,
        lname = Sources.Lower(name),
        sub = sub and sub ~= "" and sub or nil,
        lsub = sub and sub ~= "" and Sources.Lower(sub) or nil,
        fac = fac and fac ~= "" and fac or nil,
        flags = flags,
        rank = rank,
      }
    end
    if i % Sources.SLICE == 0 then GS.Slice() end
  end
  return out
end

-- Builds the in-memory quest index from QuestieDB in sliced steps.
local function buildQuestIndex(lib)
  if type(lib.Quest) ~= "table" or type(lib.Quest.GetAllIds) ~= "function" or type(lib.Quest.name) ~= "function" then
    return {}
  end
  local ids = GS.Call(lib.Quest.GetAllIds)
  if type(ids) ~= "table" then return {} end
  local out, quest = {}, lib.Quest
  for i = 1, #ids do
    local id = ids[i]
    local name = GS.SafeStr(GS.Call(quest.name, id))
    if name and name ~= "" then
      local lvl = GS.SafeNum(GS.Call(quest.questLevel, id))
      out[#out + 1] = {
        id = id,
        name = name,
        lname = Sources.Lower(name),
        level = lvl,
      }
    end
    if i % Sources.SLICE == 0 then GS.Slice() end
  end
  return out
end

-- Builds arrow, bullet and generic projectile vendor sets from QuestieDB Item data (class 6: subClass 2 arrows, 3 bullets).
local function buildAmmoVendorIndex(lib)
  local out = { any = {}, arrow = {}, bullet = {} }
  local item = lib.Item
  if type(item) ~= "table" or type(item.GetAllIds) ~= "function"
    or type(item.class) ~= "function" or type(item.vendors) ~= "function" then
    return out
  end
  local ids = GS.Call(item.GetAllIds)
  if type(ids) ~= "table" then return out end
  local subFn = type(item.subClass) == "function" and item.subClass
    or (type(item.subclass) == "function" and item.subclass) or nil
  local nameFn = type(item.name) == "function" and item.name or nil
  local getInfo = type(_G.GetItemInfoInstant) == "function" and _G.GetItemInfoInstant or nil

  for i = 1, #ids do
    local id = ids[i]
    if GS.SafeNum(GS.Call(item.class, id)) == Sources.PROJECTILE then
      local sellers = GS.Call(item.vendors, id)
      if type(sellers) == "table" and #sellers > 0 then
        local sub = subFn and GS.SafeNum(GS.Call(subFn, id)) or nil
        if sub == nil and getInfo then
          local ok, _, _, _, _, _, cls, subCls = pcall(getInfo, id)
          if ok and GS.SafeNum(cls) == Sources.PROJECTILE then
            sub = GS.SafeNum(subCls)
          end
        end
        if sub == nil and nameFn then
          local iname = GS.SafeStr(GS.Call(nameFn, id))
          if iname then
            local liname = Sources.Lower(iname)
            if liname:find("arrow", 1, true) then
              sub = Sources.PROJ_ARROW
            elseif liname:find("bullet", 1, true) or liname:find("shot", 1, true)
              or liname:find("shell", 1, true) or liname:find("slug", 1, true) then
              sub = Sources.PROJ_BULLET
            end
          end
        end
        for _, npcId in ipairs(sellers) do
          out.any[npcId] = true
          if sub == Sources.PROJ_ARROW then
            out.arrow[npcId] = true
          elseif sub == Sources.PROJ_BULLET then
            out.bullet[npcId] = true
          end
        end
      end
    end
    if i % Sources.SLICE == 0 then GS.Slice() end
  end
  return out
end

-- Builds the set of NPC IDs that sell items of a given WoW item class (e.g., 4 armor).
local function buildItemClassVendorIndex(lib, itemClass)
  local out = {}
  local item = lib.Item
  if type(item) ~= "table" or type(item.GetAllIds) ~= "function"
    or type(item.class) ~= "function" or type(item.vendors) ~= "function" then
    return out
  end
  local ids = GS.Call(item.GetAllIds)
  if type(ids) ~= "table" then return out end
  for i = 1, #ids do
    if GS.SafeNum(GS.Call(item.class, ids[i])) == itemClass then
      local sellers = GS.Call(item.vendors, ids[i])
      if type(sellers) == "table" then
        for _, npcId in ipairs(sellers) do out[npcId] = true end
      end
    end
    if i % Sources.SLICE == 0 then GS.Slice() end
  end
  return out
end

-- Builds searchable world zones from C_Map (and QuestieDB ZoneDB map IDs when loaded).
local function buildZoneIndex(fit)
  local out, seen = {}, {}
  local cm = _G.C_Map
  if type(cm) ~= "table" then return out end

  local function addMap(uiMapID, name)
    if not (GS.SafeNum(uiMapID) and type(name) == "string" and name ~= "") then return end
    local lname = Sources.Lower(name)
    if seen[lname] then return end
    seen[lname] = true
    local map, x, y = GS.ToWorld(uiMapID, 0.5, 0.5)
    out[#out + 1] = {
      name = name,
      lname = lname,
      uiMap = uiMapID,
      u = 0.5,
      v = 0.5,
      map = map,
      x = x,
      y = y,
    }
  end

  if type(cm.GetMapChildrenInfo) == "function" then
    for _, rootId in ipairs({ 947, 946, 1414, 1415 }) do
      local children = GS.Call(cm.GetMapChildrenInfo, rootId, nil, true)
      if type(children) == "table" then
        for i = 1, #children do
          local info = children[i]
          if type(info) == "table" then
            addMap(info.mapID, GS.SafeStr(info.name))
          end
        end
      end
    end
  end

  if fit and type(cm.GetMapInfo) == "function" then
    local probed = {}
    for _, ui in pairs(fit.area) do
      if type(ui) == "number" and ui > 0 and not probed[ui] then
        probed[ui] = true
        local info = GS.Call(cm.GetMapInfo, ui)
        if type(info) == "table" then
          addMap(ui, GS.SafeStr(info.name))
        end
      end
    end
  end

  return out
end

local function friendly(e, mine)
  return e.fac ~= nil and (e.fac == "AH" or mine == nil or e.fac == mine)
end

-- True when lowercase text contains any plain substring from list.
local function hasAnyTitle(text, list)
  if type(text) ~= "string" or text == "" then return false end
  for i = 1, #list do
    if text:find(list[i], 1, true) then return true end
  end
  return false
end

-- True when NPC e acts as a vendor (VENDOR/REPAIR flag, or title fallback when neither flag bit is exposed).
local function isVendorNpc(e, masks)
  local vMask, rMask = masks.VENDOR, masks.REPAIR
  if (vMask and hasBit(e.flags, vMask)) or (rMask and hasBit(e.flags, rMask)) then
    return true
  end
  if not vMask and not rMask then
    return hasAnyTitle(e.lsub, VENDOR_FALLBACK_TITLES)
  end
  return false
end

-- True when NPC e acts as a trainer (TRAINER / CLASS_TRAINER / PROFESSION_TRAINER flag, or trainer title fallback).
local function isTrainerNpc(e, masks)
  local tMask, cMask, pMask = masks.TRAINER, masks.CLASS_TRAINER, masks.PROFESSION_TRAINER
  if (tMask and hasBit(e.flags, tMask))
    or (cMask and hasBit(e.flags, cMask))
    or (pMask and hasBit(e.flags, pMask)) then
    return true
  end
  if not tMask and not cMask and not pMask then
    return hasAnyTitle(e.lsub, TRAINER_FALLBACK_TITLES)
  end
  return false
end

-- True when NPC e is a Weapon Master based on subname.
local function isWeaponMasterNpc(e)
  return hasAnyTitle(e.lsub, WEAPON_MASTER_TITLES)
end

-- True when NPC e is a Riding Trainer / Riding Instructor based on subname.
local function isRidingTrainerNpc(e)
  return hasAnyTitle(e.lsub, RIDING_TRAINER_TITLES)
end

-- Returns the canonical class token (e.g. "HUNTER") if NPC e is that class's trainer, or nil.
local function npcTrainerClass(e, masks)
  if not e.lsub or not isTrainerNpc(e, masks) then return nil end
  for i = 1, #CLASS_ORDER do
    local token = CLASS_ORDER[i]
    if hasAnyTitle(e.lsub, CLASS_SUB_PATTERNS[token]) then
      return token
    end
  end
  return nil
end

-- Returns the canonical profession key (e.g. "SKINNING") if NPC e trains that profession, or nil.
local function npcTrainerProfession(e, masks)
  if not e.lsub or not isTrainerNpc(e, masks) then return nil end
  for i = 1, #PROFESSION_ORDER do
    local prof = PROFESSION_ORDER[i]
    if hasAnyTitle(e.lsub, PROFESSION_SUB_PATTERNS[prof]) then
      return prof
    end
  end
  return nil
end

-- Returns (isArrow, isBullet, isGeneric) ammo-vendor classification for NPC e from QuestieDB items and subname.
local function npcAmmoTypes(e)
  local isArrow = (ammoIndex and ammoIndex.arrow[e.id]) or hasAnyTitle(e.lsub, ARROW_TITLES)
  local isBullet = (ammoIndex and ammoIndex.bullet[e.id]) or hasAnyTitle(e.lsub, BULLET_TITLES)
  local isGeneric = (ammoIndex and ammoIndex.any[e.id]) or hasAnyTitle(e.lsub, GENERIC_AMMO_TITLES)
  return isArrow, isBullet, isGeneric
end

-- Maps the player's learned client skills into a canonical profession set { SKINNING = true, ... }.
local function playerLearnedProfessions()
  local out = {}
  local skills = GS.PlayerSkillNames()
  for i = 1, #skills do
    local prof = Sources.ProfessionForSkill(skills[i])
    if prof then out[prof] = true end
  end
  return out
end

-- Scores one NPC against a parsed query; returns score, tight, isService, priority, bucket, ammoTag.
local function matchNpc(e, q, mine, masks, ctx)
  local nameScore, nameTight = Sources.Score(e.lname, e.lsub, q.coreWords or q.words)
  if q.coreWords and q.coreWords ~= q.words then
    local s2, t2 = Sources.Score(e.lname, e.lsub, q.words)
    if s2 and (not nameScore or s2 < nameScore or (s2 == nameScore and t2 < nameTight)) then
      nameScore, nameTight = s2, t2
    end
  end

  local hasServiceQuery = (q.kind or q.ammo or q.specialty or q.ranks or q.classToken or q.trainerProf or q.trainerSkill) ~= nil
  if not hasServiceQuery then
    return nameScore, nameTight, false, 2
  end

  local text = e.lsub and (e.lname .. " " .. e.lsub) or e.lname
  local rest = q.serviceRest or q.rest
  local fits = holds(text, rest)
  local extraTier = 0
  local isFriendly = e.fac == nil or friendly(e, mine)
  local svcPriority, trainerBucket, bucketTier, ammoTag = 2, nil, nil, nil
  local primaryBoost = false

  -- Class-name query (e.g. "hunter", "nearest hunter", "hunter trainer") ranks that class's trainer in the top tier.
  if fits and q.classToken then
    if isFriendly and npcTrainerClass(e, masks) == q.classToken then
      primaryBoost = true
      svcPriority = 1
    else
      fits = false
    end
  elseif fits and q.trainerProf then
    if isFriendly and npcTrainerProfession(e, masks) == q.trainerProf then
      primaryBoost = true
      svcPriority = 1
    else
      fits = false
    end
  elseif fits and q.trainerSkill == "weapon" then
    if isFriendly and isWeaponMasterNpc(e) then
      primaryBoost = true
      svcPriority = 1
    else
      fits = false
    end
  elseif fits and q.trainerSkill == "riding" then
    if isFriendly and isRidingTrainerNpc(e) then
      primaryBoost = true
      svcPriority = 1
    else
      fits = false
    end
  elseif fits and q.kind then
    if q.kind == "vendor" then
      fits = isVendorNpc(e, masks) and isFriendly
    elseif q.kind == "trainer" then
      local isWM = isWeaponMasterNpc(e)
      local isRT = not isWM and isRidingTrainerNpc(e)
      local isTr = isWM or isRT or isTrainerNpc(e, masks)
      fits = isTr and isFriendly
      if fits and ctx and ctx.bareTrainer then
        if isWM then
          trainerBucket, bucketTier = "skill:weapon", 20
          primaryBoost, svcPriority = true, 1
        elseif isRT then
          trainerBucket, bucketTier = "skill:riding", 20
          primaryBoost, svcPriority = true, 1
        else
          local cls = ctx.playerClass and npcTrainerClass(e, masks) or nil
          if cls and cls == ctx.playerClass then
            trainerBucket, bucketTier = "class:" .. cls, 0
            primaryBoost, svcPriority = true, 1
          elseif ctx.learnedProfs and next(ctx.learnedProfs) then
            local prof = npcTrainerProfession(e, masks)
            if prof and ctx.learnedProfs[prof] then
              trainerBucket, bucketTier = "prof:" .. prof, 10
              primaryBoost, svcPriority = true, 1
            end
          end
        end
      end
    else
      local mask = masks[Sources.SERVICE_KINDS[q.kind]]
      fits = mask ~= nil and hasBit(e.flags, mask) and isFriendly
    end
  end

  if fits and q.ammo then
    local isArrow, isBullet, isGeneric = npcAmmoTypes(e)
    if q.ammo == "arrow" then
      if isFriendly and isArrow then
        fits, ammoTag = true, "arrow"
      elseif isFriendly and isGeneric and not isBullet then
        fits, extraTier = true, 2
      else
        fits = false
      end
    elseif q.ammo == "bullet" then
      if isFriendly and isBullet then
        fits, ammoTag = true, "bullet"
      elseif isFriendly and isGeneric and not isArrow then
        fits, extraTier = true, 2
      else
        fits = false
      end
    else
      local pref = ctx and ctx.ammoPref or nil
      if pref == "arrow" then
        if isFriendly and isArrow then
          fits, ammoTag = true, "arrow"
        elseif isFriendly and (isGeneric or isBullet) then
          fits, extraTier = true, 2
        else
          fits = false
        end
      elseif pref == "bullet" then
        if isFriendly and isBullet then
          fits, ammoTag = true, "bullet"
        elseif isFriendly and (isGeneric or isArrow) then
          fits, extraTier = true, 2
        else
          fits = false
        end
      else
        fits = isFriendly and (isArrow or isBullet or isGeneric)
        if fits then
          if isArrow and not isBullet then ammoTag = "arrow"
          elseif isBullet and not isArrow then ammoTag = "bullet" end
        end
      end
    end
  end

  if fits and q.specialty then
    local spec = q.specialty
    if spec == "armor" then
      local sellsArmor = (armorIndex and armorIndex[e.id]) or false
      local isShop = isVendorNpc(e, masks) or sellsArmor
      local hasArmorTitle = hasAnyTitle(e.lsub, ARMOR_TITLES)
      fits = isFriendly and isShop and (sellsArmor or hasArmorTitle)
      if fits and q.subFilter then
        if not (e.lsub and e.lsub:find(q.subFilter, 1, true)) then
          extraTier = 2
        end
      end
    elseif spec == "goods" then
      local isShop = isVendorNpc(e, masks)
      if isFriendly and isShop and hasAnyTitle(e.lsub, GOODS_PRIMARY_TITLES) then
        fits = true
      elseif isFriendly and isShop and hasAnyTitle(e.lsub, GOODS_FALLBACK_TITLES) then
        fits = true
        extraTier = 2
      else
        fits = false
      end
    elseif spec == "trade" then
      local isShop = isVendorNpc(e, masks)
      if isFriendly and isShop and hasAnyTitle(e.lsub, TRADE_PRIMARY_TITLES) then
        fits = true
      elseif isFriendly and isShop and hasAnyTitle(e.lsub, TRADE_FALLBACK_TITLES) then
        fits = true
        extraTier = 2
      else
        fits = false
      end
    elseif spec == "reagents" then
      fits = isFriendly and isVendorNpc(e, masks) and hasAnyTitle(e.lsub, REAGENT_TITLES)
    elseif spec == "food" then
      local isInn = masks.INNKEEPER ~= nil and hasBit(e.flags, masks.INNKEEPER)
      fits = isFriendly and (isInn or (isVendorNpc(e, masks) and hasAnyTitle(e.lsub, FOOD_TITLES)))
    end
  end

  if fits and q.ranks then
    fits = q.ranks[e.rank] and not friendly(e, mine)
  end

  if fits then
    local svcScore, svcTight
    if q.fuzzyService then
      svcScore = extraTier > 0 and 8 or 7
      svcTight = (q.fuzzyDist or 1) * 1000
      if not primaryBoost then svcPriority = 2 end
      trainerBucket = nil
    elseif primaryBoost then
      svcScore = 0
      svcTight = bucketTier or 0
    else
      svcScore = 2 + extraTier
      svcTight = 0
    end
    local isService = (q.kind or q.ammo or q.specialty or q.classToken or q.trainerProf or q.trainerSkill) ~= nil
    if primaryBoost or not nameScore or svcScore < nameScore or (svcScore == nameScore and svcTight <= (nameTight or 0)) then
      return svcScore, svcTight, isService, svcPriority, trainerBucket, ammoTag
    end
    return nameScore, nameTight, isService, 2, nil, ammoTag
  end
  return nameScore, nameTight, false, 2
end

local function npcDetail(e, lib, ammoTag)
  local parts = {}
  if ammoTag == "arrow" and not hasAnyTitle(e.lsub, ARROW_TITLES) then
    parts[#parts + 1] = L["Arrow Vendor"]
  elseif ammoTag == "bullet" and not hasAnyTitle(e.lsub, BULLET_TITLES) then
    parts[#parts + 1] = L["Bullet Vendor"]
  end
  if e.sub then parts[#parts + 1] = e.sub end
  local lo = GS.SafeNum(GS.Call(lib.Npc.minLevel, e.id))
  local hi = GS.SafeNum(GS.Call(lib.Npc.maxLevel, e.id))
  if lo and lo > 0 then
    parts[#parts + 1] = (hi and hi > lo) and format(L["level %d-%d"], lo, hi) or format(L["level %d"], lo)
  end
  if RANKS[e.rank] then parts[#parts + 1] = L[RANKS[e.rank]] end
  if e.fac == "A" then parts[#parts + 1] = L["Alliance"] elseif e.fac == "H" then parts[#parts + 1] = L["Horde"] end
  return table.concat(parts, ", ")
end

-- Picks the nearest spawn point to the player (when on the same continent), else the first spawn.
local function resolveBestPoint(pts, pMap, px, py)
  local best, bestD
  for i = 1, #pts do
    local p = pts[i]
    if pMap and px and p.map == pMap and GS.GoodXY(p.x, p.y) then
      local d = sqrt((p.x - px) ^ 2 + (p.y - py) ^ 2)
      if not bestD or d < bestD then best, bestD = p, d end
    end
  end
  local here = best ~= nil
  best = best or pts[1]
  return best, here, bestD or 0
end

-- Searches NPCs, quests, services and places, appending rows to out and returning an optional status note.
function Sources.SearchPlaces(q, out)
  if q.slash then return nil end
  local fit, why = Sources.QuestieFit()
  local mine = GS.PlayerFaction()
  local pMap, px, py = GS.PlayerWorld()
  local note

  local pureFilter = q.ranks ~= nil or (not q.fuzzyService and (q.kind or q.ammo or q.specialty) ~= nil and #(q.serviceRest or q.rest) == 0)
  local words = q.coreWords or q.words

  -- 1. Places / Zones (works with or without QuestieDB).
  if not pureFilter then
    if not zoneIndex then zoneIndex = buildZoneIndex(fit) end
    for i = 1, #zoneIndex do
      local z = zoneIndex[i]
      local s, t = Sources.Score(z.lname, nil, words)
      if q.coreWords and q.coreWords ~= q.words then
        local s2, t2 = Sources.Score(z.lname, nil, q.words)
        if s2 and (not s or s2 < s or (s2 == s and t2 < t)) then s, t = s2, t2 end
      end
      if s ~= nil then
        local pt, here, dist = resolveBestPoint({ z }, pMap, px, py)
        out[#out + 1] = {
          kind = "place",
          tag = LocKey("Place"),
          name = z.name,
          detail = L["Zone"],
          uiMap = pt.uiMap, u = pt.u, v = pt.v,
          map = pt.map, x = pt.x, y = pt.y,
          here = here, dist = dist, spawns = 1,
          score = s, tight = t or 0, priority = 2,
        }
      end
    end
  end

  if not fit then
    if why == "waiting" then note = L["Questie is still starting; try again in a moment."] end
    return note
  end

  local lib = fit.lib
  local masks = {}
  for _, flag in pairs(Sources.SERVICE_KINDS) do
    if type(fit.flags[flag]) == "number" then masks[flag] = fit.flags[flag] end
  end
  for _, extra in ipairs({
    { "CLASS_TRAINER", "TRAINER_CLASS" },
    { "PROFESSION_TRAINER", "TRAINER_PROFESSION" },
  }) do
    local v = fit.flags[extra[1]] or fit.flags[extra[2]]
    if type(v) == "number" then masks[extra[1]] = v end
  end

  local bareTrainer = q.kind == "trainer"
    and not (q.classToken or q.trainerProf or q.trainerSkill or q.fuzzyService)
    and #(q.serviceRest or q.rest) == 0
  local ctx = {
    bareTrainer = bareTrainer,
    playerClass = bareTrainer and GS.PlayerClass() or nil,
    learnedProfs = bareTrainer and playerLearnedProfessions() or nil,
    ammoPref = q.ammo == "any" and GS.PlayerAmmoPreference() or nil,
  }

  -- 2. NPCs & Services.
  if not npcIndex then npcIndex = buildNpcIndex(lib) end
  if q.ammo and not ammoIndex then ammoIndex = buildAmmoVendorIndex(lib) end
  if q.specialty == "armor" and not armorIndex then armorIndex = buildItemClassVendorIndex(lib, Sources.ARMOR) end

  local npcHits = {}
  for i = 1, #npcIndex do
    local e = npcIndex[i]
    local s, t, isSvc, prio, bucket, ammoTag = matchNpc(e, q, mine, masks, ctx)
    if s ~= nil then
      npcHits[#npcHits + 1] = {
        e = e, score = s, tight = t or 0, isSvc = isSvc,
        priority = prio or 2, bucket = bucket, ammoTag = ammoTag,
      }
    end
    if i % 200 == 0 then GS.Slice() end
  end
  table.sort(npcHits, function(a, b)
    if a.score ~= b.score then return a.score < b.score end
    if a.tight ~= b.tight then return a.tight < b.tight end
    return a.e.id < b.e.id
  end)
  if #npcHits > Sources.MAX_PLACED then note = L["Too many matches; type more to narrow."] end

  local limit = min(#npcHits, Sources.MAX_PLACED)
  local placedStart = #out + 1
  local bucketBest = bareTrainer and {} or nil
  for i = 1, limit do
    local h = npcHits[i]
    local pts = spawnPoints(fit, GS.Call(lib.Npc.spawns, h.e.id))
    if #pts > 0 then
      local pt, here, dist = resolveBestPoint(pts, pMap, px, py)
      local isService = h.isSvc == true
      local row = {
        kind = isService and "service" or "npc",
        tag = isService and LocKey("Service") or LocKey("NPC"),
        name = h.e.name,
        detail = npcDetail(h.e, lib, h.ammoTag),
        npcId = h.e.id,
        npcName = h.e.name,
        uiMap = pt.uiMap, u = pt.u, v = pt.v,
        map = pt.map, x = pt.x, y = pt.y,
        here = here, dist = dist, spawns = #pts,
        score = h.score, tight = h.tight, priority = h.priority or 2,
        _bucket = h.bucket,
      }
      out[#out + 1] = row
      if bucketBest and h.bucket then
        local cur = bucketBest[h.bucket]
        if not cur
          or (row.here and not cur.here)
          or (row.here == cur.here and row.dist < cur.dist)
          or (row.here == cur.here and row.dist == cur.dist and lower(row.name) < lower(cur.name)) then
          bucketBest[h.bucket] = row
        end
      end
    end
    if i % 15 == 0 then GS.Slice() end
  end

  -- Keep only the single nearest trainer per character-aware bucket in the boosted top tier; demote farther duplicates.
  if bucketBest then
    for i = placedStart, #out do
      local r = out[i]
      local b = r._bucket
      r._bucket = nil
      if b and bucketBest[b] ~= r then
        r.score = 2
        r.tight = 0
        r.priority = 2
      end
    end
  end

  -- 3. Quests (when not filtering solely by service/ammo/rank).
  if not pureFilter and type(lib.Quest) == "table" then
    if not questIndex then questIndex = buildQuestIndex(lib) end
    local qHits = {}
    for i = 1, #questIndex do
      local qe = questIndex[i]
      local s, t = Sources.Score(qe.lname, nil, words)
      if q.coreWords and q.coreWords ~= q.words then
        local s2, t2 = Sources.Score(qe.lname, nil, q.words)
        if s2 and (not s or s2 < s or (s2 == s and t2 < t)) then s, t = s2, t2 end
      end
      if s ~= nil then qHits[#qHits + 1] = { q = qe, score = s, tight = t or 0 } end
      if i % 200 == 0 then GS.Slice() end
    end
    table.sort(qHits, function(a, b)
      if a.score ~= b.score then return a.score < b.score end
      if a.tight ~= b.tight then return a.tight < b.tight end
      return a.q.id < b.q.id
    end)
    local qLimit = min(#qHits, 40)
    for i = 1, qLimit do
      local h = qHits[i]
      local starters = GS.Call(lib.Quest.startedBy, h.q.id)
      local pts, giverName, giverNpcId = nil, nil, nil
      if type(starters) == "table" then
        if type(starters[1]) == "table" and starters[1][1] then
          local npcId = starters[1][1]
          pts = spawnPoints(fit, GS.Call(lib.Npc.spawns, npcId))
          giverName = GS.SafeStr(GS.Call(lib.Npc.name, npcId))
          giverNpcId = npcId
        elseif type(starters[2]) == "table" and starters[2][1] and type(lib.Object) == "table" then
          local objId = starters[2][1]
          pts = spawnPoints(fit, GS.Call(lib.Object.spawns, objId))
          giverName = GS.SafeStr(GS.Call(lib.Object.name, objId))
        end
      end
      if pts and #pts > 0 then
        local pt, here, dist = resolveBestPoint(pts, pMap, px, py)
        local parts = {}
        if h.q.level and h.q.level > 0 then parts[#parts + 1] = format(L["level %d"], h.q.level) end
        if giverName and giverName ~= "" then parts[#parts + 1] = giverName end
        out[#out + 1] = {
          kind = "quest",
          tag = LocKey("Quest"),
          name = h.q.name,
          detail = table.concat(parts, ", "),
          npcId = giverNpcId,
          npcName = giverNpcId and giverName or nil,
          uiMap = pt.uiMap, u = pt.u, v = pt.v,
          map = pt.map, x = pt.x, y = pt.y,
          here = here, dist = dist, spawns = #pts,
          score = h.score, tight = h.tight, priority = 2,
        }
      end
      if i % 10 == 0 then GS.Slice() end
    end
  end

  return note
end

-- Navigation action: GrandNavigatorAPI (version 1) or standalone Blizzard map pin fallback ---------------------------

-- True when GrandNavigatorAPI version 1 is loaded and exposes Go().
function Sources.HasNavigator()
  local api = _G.GrandNavigatorAPI
  return type(api) == "table" and api.version == 1 and type(api.Go) == "function"
end

-- Routes to a location row via GrandNavigatorAPI when available, else places a native Blizzard map pin.
function Sources.NavigateTo(row)
  if type(row) ~= "table" then return false, "bad_args" end

  if Sources.HasNavigator() then
    local api = _G.GrandNavigatorAPI
    local map, x, y = row.map, row.x, row.y
    if not (GS.SafeNum(map) and GS.GoodXY(x, y)) and row.uiMap and GS.GoodXY(row.u, row.v) and type(api.ToWorld) == "function" then
      local okW, wm, wx, wy = pcall(api.ToWorld, row.uiMap, row.u, row.v)
      if okW and GS.SafeNum(wm) and GS.GoodXY(wx, wy) then map, x, y = wm, wx, wy end
    end
    if GS.SafeNum(map) and GS.GoodXY(x, y) then
      local dest = { map = map, x = x, y = y }
      if type(row.name) == "string" and row.name ~= "" then
        dest.title = row.name
      end
      if type(row.npcId) == "number" and row.npcId > 0 and row.npcId == floor(row.npcId) then
        dest.npcId = row.npcId
      end
      if type(row.npcName) == "string" and row.npcName ~= "" then
        dest.npcName = row.npcName
      end
      local ok, routed, err = pcall(api.Go, dest)
      if ok and routed then
        GS.Print(format(L["Routing to %s via Grand Navigator."], row.name))
        return true, "navigator"
      end
      if ok and err ~= "no_data" and not (row.uiMap and GS.GoodXY(row.u, row.v)) then
        GS.Print(format(L["Cannot route to %s: %s"], row.name, tostring(err)))
        return false, err
      end
    end
  end

  -- Standalone fallback: native Blizzard map pin + super-tracking.
  local uiMap, u, v = row.uiMap, row.u, row.v
  if not (GS.SafeNum(uiMap) and GS.GoodXY(u, v)) and GS.SafeNum(row.map) and GS.GoodXY(row.x, row.y) then
    local cm, vec = _G.C_Map, _G.CreateVector2D
    if type(cm) == "table" and type(cm.GetMapPosFromWorldPos) == "function" and type(vec) == "function" then
      local curMap = type(cm.GetBestMapForUnit) == "function" and GS.SafeNum(GS.Call(cm.GetBestMapForUnit, "player")) or nil
      local okV, wvec = pcall(vec, row.x, row.y)
      if okV and wvec then
        local okP, gotMap, pos = pcall(cm.GetMapPosFromWorldPos, row.map, wvec, curMap)
        if okP and type(pos) == "table" and type(pos.GetXY) == "function" then
          local okXY, pu, pv = pcall(pos.GetXY, pos)
          if okXY and GS.GoodXY(pu, pv) then
            uiMap, u, v = GS.SafeNum(gotMap) or curMap, pu, pv
          end
        end
      end
    end
  end

  if GS.SafeNum(uiMap) and GS.GoodXY(u, v) then
    local cm, st, ump, vec = _G.C_Map, _G.C_SuperTrack, _G.UiMapPoint, _G.CreateVector2D
    if type(cm) == "table" and type(cm.SetUserWaypoint) == "function" then
      local canPin = true
      if type(cm.CanSetUserWaypointOnMap) == "function" then
        local okC, allowed = pcall(cm.CanSetUserWaypointOnMap, uiMap)
        if okC and allowed == false then canPin = false end
      end
      if canPin then
        local point
        if type(ump) == "table" and type(ump.CreateFromCoordinates) == "function" then
          point = GS.Call(ump.CreateFromCoordinates, uiMap, u, v)
        elseif type(vec) == "function" then
          point = { uiMapID = uiMap, position = GS.Call(vec, u, v) }
        else
          point = { uiMapID = uiMap, position = { x = u, y = v } }
        end
        if point then
          local okSet = pcall(cm.SetUserWaypoint, point)
          if okSet then
            if type(st) == "table" and type(st.SetSuperTrackedUserWaypoint) == "function" then
              pcall(st.SetSuperTrackedUserWaypoint, true)
            end
            GS.Print(format(L["Map pin set for %s (%.1f, %.1f)."], row.name, u * 100, v * 100))
            return true, "pin"
          end
        end
      end
    end
  end

  GS.Print(format(L["Could not set a waypoint for %s."], row.name))
  return false, "no_waypoint"
end
