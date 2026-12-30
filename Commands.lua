local _, ns = ...

-- Slash commands for Grand Spotlight: /gspot and /grandspotlight.
local GS = GrandSpotlight
local L = GS.L
local lower = string.lower

-- Prints command usage lines in chat.
local function printHelp()
  GS.Print(L["Commands: /gspot [query], /gspot open, /gspot settings, /gspot reset, /gspot help"])
end

-- Dispatches /gspot and /grandspotlight input.
local function handleSlash(msg)
  local text = type(msg) == "string" and msg:gsub("^%s+", ""):gsub("%s+$", "") or ""
  local cmd = lower(text)
  if cmd == "" then
    if GS.UI and GS.UI.Toggle then GS.UI.Toggle() end
    return
  end
  if cmd == "open" then
    if GS.UI and GS.UI.Open then GS.UI.Open() end
    return
  end
  if cmd == "settings" or cmd == "options" or cmd == "config" then
    if GS.OpenSettings then GS.OpenSettings() end
    return
  end
  if cmd == "reset" then
    GS.Reset()
    return
  end
  if cmd == "help" or cmd == "?" then
    printHelp()
    return
  end
  if GS.UI and GS.UI.Open then GS.UI.Open(text) end
end

SLASH_GRANDSPOTLIGHT1 = "/gspot"
SLASH_GRANDSPOTLIGHT2 = "/grandspotlight"
SlashCmdList.GRANDSPOTLIGHT = GS.Guard("slash", handleSlash)
