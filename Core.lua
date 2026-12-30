local ADDON, ns = ...

-- Core runtime for Grand Spotlight: saved settings, safe client wrappers, coroutine slicer,
-- ThemeKit and shared minimap hub registration, and one-time Ctrl+Space keybind claim.
local GS = GrandSpotlight
local L, Kit = GS.L, GS.ThemeKit
local format = string.format

GS.version = "0.1.0"
GS.NAME = "Grand Spotlight"
GS.KEY = "CTRL-SPACE"
GS.BINDING_ACTION = "GRANDSPOTLIGHT_TOGGLE"
GS.BUDGET_MS = 4
GS.errors = {}

-- Returns a client global by name.
function GS.Global(name)
  return _G[name]
end

-- True when v is a client secret value that must not be compared, indexed or used in math.
function GS.IsSecret(v)
  local fn = _G.issecretvalue
  if type(fn) ~= "function" then return false end
  local ok, secret = pcall(fn, v)
  return ok and secret == true
end

-- Returns v when it is a readable finite number, otherwise nil.
function GS.SafeNum(v)
  if GS.IsSecret(v) then return nil end
  if type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge then return v end
  return nil
end

-- Returns v when it is a readable string, otherwise nil.
function GS.SafeStr(v)
  if GS.IsSecret(v) then return nil end
  if type(v) == "string" then return v end
  return nil
end

-- True when both x and y are readable finite numbers.
function GS.GoodXY(x, y)
  return GS.SafeNum(x) ~= nil and GS.SafeNum(y) ~= nil
end

-- Calls fn safely inside pcall and returns up to three values on success, or nil on failure.
function GS.Call(fn, ...)
  if type(fn) ~= "function" then return nil end
  local ok, a, b, c = pcall(fn, ...)
  if ok then return a, b, c end
  return nil
end

-- Records an error and forwards it to the client error handler.
function GS.Fail(where, err)
  local msg = tostring(where) .. ": " .. tostring(err)
  GS.errors[#GS.errors + 1] = msg
  if #GS.errors > 50 then table.remove(GS.errors, 1) end
  local report = _G.geterrorhandler
  if type(report) == "function" then
    local handler = report()
    if type(handler) == "function" then handler(msg) end
  end
end

-- Wraps a callback so errors are caught, recorded and reported cleanly.
function GS.Guard(where, fn)
  return function(...)
    local ok, a, b, c = pcall(fn, ...)
    if not ok then
      GS.Fail(where, a)
      return nil
    end
    return a, b, c
  end
end

-- Prints a plain chat message prefixed with the addon name.
function GS.Print(msg)
  local chat = _G.DEFAULT_CHAT_FRAME
  local line = "|cffd9bf4d" .. GS.NAME .. ":|r " .. tostring(msg)
  if chat and type(chat.AddMessage) == "function" then
    pcall(chat.AddMessage, chat, line)
  elseif type(print) == "function" then
    print(line)
  end
end

-- Returns "A" for Alliance, "H" for Horde, or nil when neutral/unknown.
function GS.PlayerFaction()
  local f = GS.SafeStr(GS.Call(_G.UnitFactionGroup, "player"))
  if f == "Alliance" then return "A" elseif f == "Horde" then return "H" end
  return nil
end

-- Returns the locale-independent uppercase English class token (e.g. "HUNTER"), or nil when unavailable.
function GS.PlayerClass()
  local fn = _G.UnitClass
  if type(fn) ~= "function" then return nil end
  local ok, _, token = pcall(fn, "player")
  if not ok then return nil end
  token = GS.SafeStr(token)
  if not token or token == "" then return nil end
  return string.upper(token)
end

-- Returns a list of learned non-header skill names from the client Skills/Professions APIs.
function GS.PlayerSkillNames()
  local out = {}
  local getNum, getInfo = _G.GetNumSkillLines, _G.GetSkillLineInfo
  if type(getNum) == "function" and type(getInfo) == "function" then
    local n = GS.SafeNum(GS.Call(getNum))
    if n and n > 0 then
      for i = 1, n do
        local ok, name, isHeader, _, rank = pcall(getInfo, i)
        if ok then
          if GS.IsSecret(isHeader) then isHeader = nil end
          if not (isHeader == true or isHeader == 1) then
            local safeName = GS.SafeStr(name)
            local safeRank = GS.SafeNum(rank)
            if safeName and safeName ~= "" and (safeRank == nil or safeRank > 0) then
              out[#out + 1] = safeName
            end
          end
        end
      end
    end
    return out
  end
  local getProfs, getProfInfo = _G.GetProfessions, _G.GetProfessionInfo
  if type(getProfs) == "function" and type(getProfInfo) == "function" then
    local ok, p1, p2, p3, p4, p5 = pcall(getProfs)
    if ok then
      local slots = { p1, p2, p3, p4, p5 }
      for i = 1, 5 do
        local idx = GS.SafeNum(slots[i])
        if idx then
          local okP, name = pcall(getProfInfo, idx)
          local safeName = okP and GS.SafeStr(name) or nil
          if safeName and safeName ~= "" then out[#out + 1] = safeName end
        end
      end
    end
  end
  return out
end

-- Returns "arrow" (bow/crossbow), "bullet" (gun), or nil based on the player's equipped ranged weapon (slot 18).
function GS.PlayerAmmoPreference()
  local getSlot, getInfo = _G.GetInventoryItemID, _G.GetItemInfoInstant
  if type(getSlot) ~= "function" or type(getInfo) ~= "function" then return nil end
  local okId, itemId = pcall(getSlot, "player", 18)
  itemId = okId and GS.SafeNum(itemId) or nil
  if not itemId then return nil end
  local okInfo, _, _, _, _, _, classID, subClassID = pcall(getInfo, itemId)
  if not okInfo then return nil end
  classID = GS.SafeNum(classID)
  subClassID = GS.SafeNum(subClassID)
  if classID ~= 2 then return nil end
  if subClassID == 2 or subClassID == 18 then return "arrow" end
  if subClassID == 3 then return "bullet" end
  return nil
end

-- Converts a UI map id and 0..1 coordinates to world continent id and world yards (map, x, y).
function GS.ToWorld(uiMapID, u, v)
  if not (GS.SafeNum(uiMapID) and GS.GoodXY(u, v)) then return nil end
  local navApi = _G.GrandNavigatorAPI
  if type(navApi) == "table" and navApi.version == 1 and type(navApi.ToWorld) == "function" then
    local ok, m, x, y = pcall(navApi.ToWorld, uiMapID, u, v)
    if ok and GS.SafeNum(m) and GS.GoodXY(x, y) then return m, x, y end
  end
  local cm, vec = _G.C_Map, _G.CreateVector2D
  if type(cm) == "table" and type(cm.GetWorldPosFromMapPos) == "function" and type(vec) == "function" then
    local okV, pt = pcall(vec, u, v)
    if okV and pt then
      local okW, continent, worldPos = pcall(cm.GetWorldPosFromMapPos, uiMapID, pt)
      if okW and GS.SafeNum(continent) and worldPos and type(worldPos.GetXY) == "function" then
        local okXY, x, y = pcall(worldPos.GetXY, worldPos)
        if okXY and GS.GoodXY(x, y) then return continent, x, y end
      end
    end
  end
  return nil
end

-- Returns the player's current world continent id and yards (map, x, y), or nil when unavailable.
function GS.PlayerWorld()
  local navApi = _G.GrandNavigatorAPI
  if type(navApi) == "table" and navApi.version == 1 and type(navApi.Player) == "function" then
    local ok, p = pcall(navApi.Player)
    if ok and type(p) == "table" and GS.SafeNum(p.map) and GS.GoodXY(p.x, p.y) then
      return p.map, p.x, p.y
    end
  end
  local cm = _G.C_Map
  if type(cm) ~= "table" or type(cm.GetBestMapForUnit) ~= "function" or type(cm.GetPlayerMapPosition) ~= "function" then
    return nil
  end
  local uiMap = GS.SafeNum(GS.Call(cm.GetBestMapForUnit, "player"))
  if not uiMap then return nil end
  local pos = GS.Call(cm.GetPlayerMapPosition, uiMap, "player")
  if type(pos) ~= "table" or type(pos.GetXY) ~= "function" then return nil end
  local okXY, u, v = pcall(pos.GetXY, pos)
  if not (okXY and GS.GoodXY(u, v)) then return nil end
  return GS.ToWorld(uiMap, u, v)
end

-- Saved settings -----------------------------------------------------------------------------------------------------

local DEFAULTS = {
  theme = Kit.DEFAULT,
  language = "auto",
  maxRows = 8,
  typingShake = true,
}
local DEFAULT_SOURCES = {
  commands = true,
  settings = true,
  toggles = true,
  cvars = true,
  places = true,
}

-- Returns the saved settings table, creating defaults without overwriting existing saved state.
function GS.DB()
  if type(GrandSpotlightDB) ~= "table" then GrandSpotlightDB = {} end
  local db = GrandSpotlightDB
  for k, v in pairs(DEFAULTS) do
    if type(db[k]) ~= type(v) then db[k] = v end
  end
  if type(db.sources) ~= "table" then db.sources = {} end
  for k, v in pairs(DEFAULT_SOURCES) do
    if type(db.sources[k]) ~= "boolean" then db.sources[k] = v end
  end
  if type(db.keySets) ~= "table" then db.keySets = {} end
  return db
end

-- Resets Grand Spotlight settings to defaults while preserving language, keybind memory, shared theme and hub state.
function GS.Reset()
  local db = GS.DB()
  db.theme = Kit.DEFAULT
  db.maxRows = DEFAULTS.maxRows
  db.typingShake = DEFAULTS.typingShake
  for k, v in pairs(DEFAULT_SOURCES) do db.sources[k] = v end
  if GS.UI and GS.UI.StopShake then GS.UI.StopShake() end
  Kit.Rejoin()
  GS.ApplyTheme(true)
  if GS.RefreshSettings then GS.RefreshSettings() end
  GS.Print(L["Settings reset to defaults."])
end

-- Event bus ----------------------------------------------------------------------------------------------------------

local listeners = {}
local eventFrame = CreateFrame and CreateFrame("Frame") or nil

if eventFrame then
  eventFrame:SetScript("OnEvent", function(_, event, ...)
    local list = listeners[event]
    if not list then return end
    for i = 1, #list do
      local ok, err = pcall(list[i], ...)
      if not ok then GS.Fail("event " .. tostring(event), err) end
    end
  end)
end

-- Registers fn for a client event.
function GS.On(event, fn)
  if type(event) ~= "string" or type(fn) ~= "function" then return end
  if not listeners[event] then
    listeners[event] = {}
    if eventFrame then eventFrame:RegisterEvent(event) end
  end
  listeners[event][#listeners[event] + 1] = fn
end

-- Sliced coroutine runner (zero idle OnUpdate, zero per-frame allocations) -------------------------------------------

local jobs = {}
local sliceStart = 0
local runner = CreateFrame and CreateFrame("Frame") or nil

local function nowMs()
  local fn = _G.debugprofilestop
  if type(fn) == "function" then
    local ok, v = pcall(fn)
    if ok and type(v) == "number" then return v end
  end
  return os.clock and (os.clock() * 1000) or 0
end

local function stepJobs()
  local i = 1
  while i <= #jobs do
    local job = jobs[i]
    if job.cancelled then
      table.remove(jobs, i)
    else
      sliceStart = nowMs()
      local ok, res = coroutine.resume(job.co)
      if not ok or coroutine.status(job.co) == "dead" then
        table.remove(jobs, i)
        if not job.cancelled and type(job.done) == "function" then
          local okDone, errDone = pcall(job.done, ok, res)
          if not okDone then GS.Fail("job callback", errDone) end
        end
      else
        i = i + 1
      end
      if nowMs() - sliceStart >= GS.BUDGET_MS then break end
    end
  end
  if #jobs == 0 and runner then runner:Hide() end
end

if runner then
  runner:Hide()
  runner:SetScript("OnUpdate", stepJobs)
end

-- Yields from inside a GS.Run coroutine when the current frame budget has been spent.
function GS.Slice()
  if not coroutine.running() then return end
  if nowMs() - sliceStart >= GS.BUDGET_MS then
    coroutine.yield()
  end
end

-- Cancels a running job returned by GS.Run so its callback will never fire.
function GS.Cancel(job)
  if type(job) == "table" then job.cancelled = true end
end

-- Runs work() inside a sliced coroutine and delivers (ok, result) to done.
function GS.Run(work, done)
  local job = { co = coroutine.create(work), done = done, cancelled = false }
  jobs[#jobs + 1] = job
  if runner then runner:Show() end
  stepJobs()
  return job
end

-- Theme & shared hub integration -------------------------------------------------------------------------------------

-- Returns the active flat theme palette for drawing the Spotlight bar.
function GS.Theme()
  local db = GS.DB()
  return Kit.Palette(db.theme, db)
end

-- Repaints the Spotlight bar and any open themed settings popup with the current theme.
function GS.ApplyTheme()
  if GS.UI and GS.UI.Skin then GS.UI.Skin() end
  if GS.SkinSettings then GS.SkinSettings() end
end

-- Picks a theme by id, notifies shared matching, and refreshes UI and settings.
function GS.SetTheme(id)
  local db = GS.DB()
  db.theme = id or Kit.DEFAULT
  GS.ApplyTheme()
  Kit.Picked(db.theme)
  if GS.RefreshSettings then GS.RefreshSettings() end
end

Kit.Connect({
  id = "GrandSpotlight",
  title = GS.NAME,
  Get = function() return GS.DB().theme end,
  Set = function(id)
    GS.DB().theme = id or Kit.DEFAULT
    GS.ApplyTheme()
    Kit.Picked(GS.DB().theme)
    if GS.RefreshSettings then GS.RefreshSettings() end
  end,
  Store = function() return GS.DB() end,
  Refresh = function()
    GS.ApplyTheme()
    if GS.RefreshSettings then GS.RefreshSettings() end
  end,
})

Kit.RegisterHub("spotlight", {
  title = GS.NAME,
  order = 25,
  open = function()
    if GS.OpenSettings then GS.OpenSettings() end
  end,
  store = function() return GS.DB() end,
  refresh = function()
    if GS.RefreshSettings then GS.RefreshSettings() end
  end,
})

-- Concise status summary for the shared /gdebug command.
local function DebugStatus()
  local db = GS.DB()
  local s = db.sources or {}
  local navApi = _G.GrandNavigatorAPI
  local navOk = type(navApi) == "table" and navApi.version == 1
  local qdbOk = GS.Sources and GS.Sources.QuestieFit and (GS.Sources.QuestieFit() ~= nil)
  return {
    string.format("v%s | bar=%s | theme=%s | shake=%s | sources=cmd:%s set:%s tog:%s cvar:%s plc:%s",
      tostring(GS.version), GS.UI and GS.UI.IsShown and GS.UI.IsShown() and "open" or "closed",
      tostring(db.theme), db.typingShake and "on" or "off",
      s.commands and "on" or "off", s.settings and "on" or "off", s.toggles and "on" or "off",
      s.cvars and "on" or "off", s.places and "on" or "off"),
    string.format("navAPI=%s | questieDB=%s | matchAll=%s | errors=%d",
      navOk and "yes" or "no", qdbOk and "yes" or "no", Kit.Linked() and "on" or "off", #(GS.errors or {})),
  }
end

-- Detailed chat breakdown for /gdebug spotlight.
local function DebugDetail()
  local chat = DEFAULT_CHAT_FRAME
  local function say(s)
    if chat and chat.AddMessage then pcall(chat.AddMessage, chat, s) else print(s) end
  end
  local lines = DebugStatus()
  say("|cffd9bf4d[Grand Spotlight]|r " .. lines[1])
  say("  " .. lines[2])
  if GS.errors and #GS.errors > 0 then
    for _, e in ipairs(GS.errors) do say("  error: " .. tostring(e)) end
  end
end

Kit.RegisterDebug("spotlight", {
  title = GS.NAME,
  order = 30,
  aliases = { "spot", "gspot" },
  status = DebugStatus,
  detail = DebugDetail,
})

-- Registers or updates Grand Spotlight's boolean settings in the shared ThemeKit settings registry.
local function RegisterSharedSettings()
  if not (Kit and type(Kit.RegisterSettings) == "function") then return end
  Kit.RegisterSettings("GrandSpotlight", {
    {
      id = "spotlight.typingShake",
      label = L["Typing Shake"],
      get = function() return GS.DB().typingShake end,
      set = function(v)
        GS.DB().typingShake = v and true or false
        if not GS.DB().typingShake and GS.UI and GS.UI.StopShake then GS.UI.StopShake() end
        if GS.RefreshSettings then GS.RefreshSettings() end
      end,
      combatSafe = true,
      keywords = "typing shake micro shake snow vibrate animation bar spotlight",
    },
    {
      id = "spotlight.matchAll",
      label = L["Match All Grand Addons"],
      get = Kit.Linked,
      set = function(v)
        Kit.SetLinked(v and true or false)
        if GS.RefreshSettings then GS.RefreshSettings() end
      end,
      combatSafe = true,
      keywords = "theme match link grand addons spotlight",
    },
    {
      id = "spotlight.minimapHub",
      label = L["Grand Minimap Button"],
      get = Kit.HubShown,
      set = function(v)
        Kit.SetHubShown(v and true or false)
        if GS.RefreshSettings then GS.RefreshSettings() end
      end,
      combatSafe = true,
      keywords = "minimap button hub icon spotlight",
    },
    {
      id = "spotlight.sourceCommands",
      label = L["Slash Commands"],
      get = function() return GS.DB().sources.commands end,
      set = function(v)
        GS.DB().sources.commands = v and true or false
        if GS.RefreshSettings then GS.RefreshSettings() end
      end,
      combatSafe = true,
      keywords = "source slash commands search spotlight",
    },
    {
      id = "spotlight.sourceSettings",
      label = L["Addon Settings Pages"],
      get = function() return GS.DB().sources.settings end,
      set = function(v)
        GS.DB().sources.settings = v and true or false
        if GS.RefreshSettings then GS.RefreshSettings() end
      end,
      combatSafe = true,
      keywords = "source addon settings pages options search spotlight",
    },
    {
      id = "spotlight.sourceToggles",
      label = L["Grand Addon Toggles"],
      get = function() return GS.DB().sources.toggles end,
      set = function(v)
        GS.DB().sources.toggles = v and true or false
        if GS.RefreshSettings then GS.RefreshSettings() end
      end,
      combatSafe = true,
      keywords = "source grand addon setting toggles search spotlight",
    },
    {
      id = "spotlight.sourceCVars",
      label = L["Interface CVars"],
      get = function() return GS.DB().sources.cvars end,
      set = function(v)
        GS.DB().sources.cvars = v and true or false
        if GS.RefreshSettings then GS.RefreshSettings() end
      end,
      combatSafe = true,
      keywords = "source interface cvar cvars toggles search spotlight",
    },
    {
      id = "spotlight.sourcePlaces",
      label = L["NPCs, Quests, Services & Places"],
      get = function() return GS.DB().sources.places end,
      set = function(v)
        GS.DB().sources.places = v and true or false
        if GS.RefreshSettings then GS.RefreshSettings() end
      end,
      combatSafe = true,
      keywords = "source npc quest service vendor place zone map search spotlight",
    },
  })
end
GS.OnLocaleChange(RegisterSharedSettings)

-- Key bindings -------------------------------------------------------------------------------------------------------

-- Refreshes the localized names shown under Key Bindings > AddOns > Grand Spotlight.
local function UpdateBindingLabels()
  BINDING_HEADER_GRANDSPOTLIGHT = GS.NAME
  BINDING_NAME_GRANDSPOTLIGHT_TOGGLE = L["Toggle Grand Spotlight"]
end
GS.OnLocaleChange(UpdateBindingLabels)

-- Global entry point called by Bindings.xml.
function GrandSpotlight_Binding(action)
  if action == "toggle" and GS.UI and GS.UI.Toggle then
    GS.UI.Toggle()
  end
end

local waitingForCombat = false

-- Claims Ctrl+Space once per binding set when free (skipped on macOS, deferred during combat).
function GS.ClaimKey()
  if GS.Call(_G.IsMacClient) then return end
  if GS.Call(_G.InCombatLockdown) then
    waitingForCombat = true
    return
  end
  waitingForCombat = false
  local set = GS.Call(_G.GetCurrentBindingSet)
  if not ((set == 1 or set == 2) and type(_G.SetBinding) == "function"
    and type(_G.GetBindingKey) == "function" and type(_G.GetBindingAction) == "function") then
    return
  end
  local id = "account"
  if set == 2 then
    local who = GS.SafeStr(GS.Call(_G.UnitName, "player"))
    local realm = GS.SafeStr(GS.Call(_G.GetRealmName))
    if not (who and realm) then return end
    id = who .. "-" .. realm
  end
  local db = GS.DB()
  if db.keySets[id] then return end
  db.keySets[id] = true
  if GS.Call(_G.GetBindingKey, GS.BINDING_ACTION) then return end
  local owner = GS.SafeStr(GS.Call(_G.GetBindingAction, GS.KEY))
  -- Reclaim an orphaned legacy GrandNavigator Spotlight binding only when GrandNavigator no longer hosts Spotlight.
  local legacyOwner = owner == "GRANDNAVIGATOR_FIND" and not (_G.GrandNavigator and _G.GrandNavigator.Spotlight)
  if owner and owner ~= "" and not legacyOwner then
    GS.Print(L["Ctrl+Space is already in use; choose a key under Key Bindings > AddOns > Grand Spotlight."])
    return
  end
  if GS.Call(_G.SetBinding, GS.KEY, GS.BINDING_ACTION) then
    GS.Call(_G.SaveBindings, set)
    GS.Print(L["Ctrl+Space opens Grand Spotlight (change it under Key Bindings > AddOns)."])
  end
end

-- Lifecycle ----------------------------------------------------------------------------------------------------------

GS.On("ADDON_LOADED", function(name)
  if name ~= ADDON then return end
  GS.DB()
  GS.ApplyLocale()
  UpdateBindingLabels()
  RegisterSharedSettings()
  if GS.RegisterSettings then GS.RegisterSettings() end
end)

GS.On("PLAYER_LOGIN", function()
  GS.ClaimKey()
  GS.ApplyTheme()
end)

GS.On("PLAYER_REGEN_ENABLED", function()
  if waitingForCombat then GS.ClaimKey() end
end)
