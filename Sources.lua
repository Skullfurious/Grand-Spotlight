local _, ns = ...

-- Searchable sources and actions for Grand Spotlight:
--   1. Installed addon slash commands (SlashCmdList + SLASH_* globals)
--   2. Addon settings pages (Grand Minimap Hub + Blizzard Settings / Interface Options)
--   3. NPCs, quests, services and places (optional QuestieDB via LibQuestieDB + Blizzard C_Map)
--   4. Location navigation via GrandNavigatorAPI (version 1) or standalone Blizzard map pin fallback.
local GS = GrandSpotlight
local L, LocKey, Kit = GS.L, GS.LocKey, GS.ThemeKit
local sqrt, floor, lower, format, min = math.sqrt, math.floor, string.lower, string.format, math.min

local Sources = {
  SLICE = 40,
  MAX_PLACED = 400,
  MAX_POINTS = 200,
  PROJECTILE = 6,
  QDB_CONTRACT = 6,
  QDB_OLD_CONTRACT = 2,
}
GS.Sources = Sources

-- Shared text matching -----------------------------------------------------------------------------------------------

-- True when every word in words appears as a plain substring in text.
local function holds(text, words)
  for i = 1, #words do
    if not text:find(words[i], 1, true) then return false end
  end
  return true
end
Sources.Holds = holds

-- Match quality for lowercase name and optional subtitle: 0 exact, 1 prefix, 2 word start, 3 anywhere; nil no match.
function Sources.Score(name, sub, words)
  if type(name) ~= "string" or name == "" or #words == 0 then return nil end
  local all = table.concat(words, " ")
  if name == all then return 0 end
  if name:sub(1, #all) == all then return 1 end
  if (" " .. name):find(" " .. all, 1, true) then return 2 end
  if holds(sub and (name .. " " .. sub) or name, words) then return 3 end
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

-- Searches registered slash commands and appends matching rows to out.
function Sources.SearchCommands(q, out)
  local entries = Sources.ScanCommands()
  for i = 1, #entries do
    local e = entries[i]
    local best
    if q.slash then
      local tok = q.cmdToken
      for _, c in ipairs(e.cmds) do
        local lc = lower(c)
        local s
        if lc == tok then s = 0
        elseif lc:sub(1, #tok) == tok then s = 1
        elseif lc:find(tok:sub(2), 1, true) then s = 2 end
        if s and (not best or s < best) then best = s end
      end
    else
      local aliasText = #e.aliases > 0 and lower(table.concat(e.aliases, " ")) or ""
      local extra = lower(e.id) .. (e.desc and (" " .. lower(e.desc)) or "") .. (aliasText ~= "" and (" " .. aliasText) or "")
      for _, c in ipairs(e.cmds) do
        local bare = lower(c):gsub("^/", "")
        local s = Sources.Score(bare, extra, q.words)
        if s and (not best or s < best) then best = s end
      end
    end
    if best ~= nil then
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
        where = #e.aliases > 0 and e.aliases[1] or "",
        cmdId = e.id,
        args = q.slash and (q.cmdArgs or "") or "",
        score = best,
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
    local key = lower(title)
    if seen[key] then return end
    seen[key] = true
    out[#out + 1] = {
      title = title,
      ltitle = key,
      alias = alias and lower(alias) or nil,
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
  local suffix = "settings options " .. lower(L["Settings"])
  for i = 1, #entries do
    local e = entries[i]
    local sub = (e.alias and (e.alias .. " ") or "") .. suffix
    local s = Sources.Score(e.ltitle, sub, q.words)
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

-- Source 3: QuestieDB NPCs, quests, services & Blizzard map places ---------------------------------------------------

Sources.SERVICE_KINDS = {
  repair = "REPAIR", inn = "INNKEEPER", flight = "FLIGHT_MASTER", bank = "BANKER", auction = "AUCTIONEER",
  stable = "STABLEMASTER", battle = "BATTLEMASTER", vendor = "VENDOR", trainer = "TRAINER", spirit = "SPIRIT_HEALER",
}
local SERVICE_ALIASES = {
  repairs = "repair", smith = "repair", armorer = "repair",
  innkeeper = "inn", hearth = "inn", rest = "inn",
  fp = "flight", flightmaster = "flight", gryphon = "flight", taxi = "flight", wyvern = "flight",
  banker = "bank", ah = "auction", auctioneer = "auction", stables = "stable", stablemaster = "stable",
  bg = "battle", battlemaster = "battle", merchant = "vendor", trainers = "trainer",
  healer = "spirit", graveyard = "spirit", spirithealer = "spirit",
}
local AMMO_TITLES = { "gunsmith", "bowyer", "bow merchant", "gun merchant", "ammunition", "fletcher" }
local RANKS = { [1] = LocKey("elite"), [2] = LocKey("rare elite"), [3] = LocKey("boss"), [4] = LocKey("rare") }

-- Returns the canonical service kind for an English keyword or alias, or nil.
function Sources.ServiceKind(word)
  if type(word) ~= "string" then return nil end
  word = lower(word)
  return Sources.SERVICE_KINDS[word] and word or SERVICE_ALIASES[word]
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

local qdbFit, npcIndex, questIndex, ammoIndex, zoneIndex

-- Clears cached QuestieDB and zone indices so they rebuild on the next search.
function Sources.Forget()
  qdbFit, npcIndex, questIndex, ammoIndex, zoneIndex = nil, nil, nil, nil, nil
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
        lname = lower(name),
        sub = sub and sub ~= "" and sub or nil,
        lsub = sub and sub ~= "" and lower(sub) or nil,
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
        lname = lower(name),
        level = lvl,
      }
    end
    if i % Sources.SLICE == 0 then GS.Slice() end
  end
  return out
end

-- Builds the set of NPC IDs that sell projectile items.
local function buildAmmoIndex(lib)
  local out = {}
  local item = lib.Item
  if type(item) ~= "table" or type(item.GetAllIds) ~= "function"
    or type(item.class) ~= "function" or type(item.vendors) ~= "function" then
    return out
  end
  local ids = GS.Call(item.GetAllIds)
  if type(ids) ~= "table" then return out end
  for i = 1, #ids do
    if GS.Call(item.class, ids[i]) == Sources.PROJECTILE then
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
    local lname = lower(name)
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

-- Matches one NPC record against a parsed query; returns score (0..3) or nil.
local function matchNpc(e, q, mine, masks)
  local byName = Sources.Score(e.lname, e.lsub, q.words)
  if not (q.kind or q.ammo or q.ranks) then return byName end
  local text = e.lsub and (e.lname .. " " .. e.lsub) or e.lname
  local fits = holds(text, q.rest)
  if q.kind then
    local mask = masks[Sources.SERVICE_KINDS[q.kind]]
    fits = fits and mask ~= nil and hasBit(e.flags, mask) and (e.fac == nil or friendly(e, mine))
  end
  if q.ammo then
    local seller = ammoIndex and ammoIndex[e.id]
    if not seller and e.lsub then
      for _, t in ipairs(AMMO_TITLES) do
        if e.lsub:find(t, 1, true) then seller = true break end
      end
    end
    fits = fits and seller and (e.fac == nil or friendly(e, mine))
  end
  if q.ranks then
    fits = fits and q.ranks[e.rank] and not friendly(e, mine)
  end
  if fits then return 1 end
  return byName
end

local function npcDetail(e, lib)
  local parts = {}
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

  -- 1. Places / Zones (works with or without QuestieDB).
  if not (q.kind or q.ammo or q.ranks) then
    if not zoneIndex then zoneIndex = buildZoneIndex(fit) end
    for i = 1, #zoneIndex do
      local z = zoneIndex[i]
      local s = Sources.Score(z.lname, nil, q.words)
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
          score = s, priority = 2,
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

  -- 2. NPCs & Services.
  if not npcIndex then npcIndex = buildNpcIndex(lib) end
  if q.ammo and not ammoIndex then ammoIndex = buildAmmoIndex(lib) end

  local npcHits = {}
  for i = 1, #npcIndex do
    local e = npcIndex[i]
    local s = matchNpc(e, q, mine, masks)
    if s ~= nil then npcHits[#npcHits + 1] = { e = e, score = s } end
    if i % 400 == 0 then GS.Slice() end
  end
  table.sort(npcHits, function(a, b)
    if a.score ~= b.score then return a.score < b.score end
    return a.e.id < b.e.id
  end)
  if #npcHits > Sources.MAX_PLACED then note = L["Too many matches; type more to narrow."] end

  local limit = min(#npcHits, Sources.MAX_PLACED)
  for i = 1, limit do
    local h = npcHits[i]
    local pts = spawnPoints(fit, GS.Call(lib.Npc.spawns, h.e.id))
    if #pts > 0 then
      local pt, here, dist = resolveBestPoint(pts, pMap, px, py)
      local isService = (q.kind or q.ammo) ~= nil
      out[#out + 1] = {
        kind = isService and "service" or "npc",
        tag = isService and LocKey("Service") or LocKey("NPC"),
        name = h.e.name,
        detail = npcDetail(h.e, lib),
        uiMap = pt.uiMap, u = pt.u, v = pt.v,
        map = pt.map, x = pt.x, y = pt.y,
        here = here, dist = dist, spawns = #pts,
        score = h.score, priority = 2,
      }
    end
    if i % 15 == 0 then GS.Slice() end
  end

  -- 3. Quests (when not filtering solely by service/ammo/rank).
  if not (q.kind or q.ammo or q.ranks) and type(lib.Quest) == "table" then
    if not questIndex then questIndex = buildQuestIndex(lib) end
    local qHits = {}
    for i = 1, #questIndex do
      local qe = questIndex[i]
      local s = Sources.Score(qe.lname, nil, q.words)
      if s ~= nil then qHits[#qHits + 1] = { q = qe, score = s } end
      if i % 400 == 0 then GS.Slice() end
    end
    table.sort(qHits, function(a, b)
      if a.score ~= b.score then return a.score < b.score end
      return a.q.id < b.q.id
    end)
    local qLimit = min(#qHits, 40)
    for i = 1, qLimit do
      local h = qHits[i]
      local starters = GS.Call(lib.Quest.startedBy, h.q.id)
      local pts, giverName = nil, nil
      if type(starters) == "table" then
        if type(starters[1]) == "table" and starters[1][1] then
          local npcId = starters[1][1]
          pts = spawnPoints(fit, GS.Call(lib.Npc.spawns, npcId))
          giverName = GS.SafeStr(GS.Call(lib.Npc.name, npcId))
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
          uiMap = pt.uiMap, u = pt.u, v = pt.v,
          map = pt.map, x = pt.x, y = pt.y,
          here = here, dist = dist, spawns = #pts,
          score = h.score, priority = 2,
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
      local ok, routed, err = pcall(api.Go, { map = map, x = x, y = y })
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
