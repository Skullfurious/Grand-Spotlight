local _, ns = ...

-- Query parser, multi-source ranking, sliced search runner and result execution for Grand Spotlight.
local GS = GrandSpotlight
local L, Sources = GS.L, GS.Sources
local lower, format = string.lower, string.format

local Search = {}
GS.Search = Search

local AMMO_WORDS = { ammo = true, ammunition = true, arrows = true, arrow = true, bullets = true, bullet = true }
local RANK_WORDS = { rare = { [2] = true, [4] = true }, elite = { [1] = true, [2] = true }, boss = { [3] = true } }

-- Placeholder hint shown while the search box is empty.
function Search.Hint()
  local s = GS.DB().sources
  if not (s.commands or s.settings or s.places) then
    return L["All search sources are turned off in settings."]
  end
  return format(L["Search /commands, addon settings, NPCs, quests or %s"], "repair, trainer, rare")
end

-- Parses raw user text into a query table, or nil when too short to search.
function Search.Parse(text)
  if type(text) ~= "string" then return nil end
  text = text:gsub("^%s+", ""):gsub("%s+$", "")
  if text == "" then return nil end

  if text:sub(1, 1) == "/" then
    if #text < 2 then return nil end
    local tok, args = text:match("^(%S+)%s*(.-)$")
    local bare = lower(tok:sub(2))
    return {
      raw = text,
      slash = true,
      cmdToken = lower(tok),
      cmdArgs = args or "",
      words = { bare },
      rest = {},
    }
  end

  local q, n = { raw = text, words = {}, rest = {} }, 0
  for w in lower(text):gmatch("[^%s]+") do
    q.words[#q.words + 1] = w
    n = n + #w
    local rank = RANK_WORDS[w] or RANK_WORDS[w:gsub("s$", "")]
    if AMMO_WORDS[w] then
      q.ammo = true
    elseif rank then
      q.ranks = rank
    elseif Sources.ServiceKind(w) then
      q.kind = Sources.ServiceKind(w)
    else
      q.rest[#q.rest + 1] = w
    end
  end
  if n < 2 then return nil end
  return q
end

-- Orders merged search results: explicit slash priority, match quality, same continent & nearer distance, then name.
local function better(a, b)
  local pa, pb = a.priority or 2, b.priority or 2
  if (pa == 0) ~= (pb == 0) then return pa == 0 end
  if a.score ~= b.score then return a.score < b.score end
  if pa ~= pb then return pa < pb end
  if a.here ~= nil and b.here ~= nil then
    if a.here ~= b.here then return a.here end
    if a.here and a.dist ~= b.dist then return a.dist < b.dist end
  end
  return lower(a.name) < lower(b.name)
end

-- Deduplicates, sorts and slices raw candidates into a final display result.
local function finalize(found, note)
  table.sort(found, better)
  local limit = GS.DB().maxRows or 8
  local rows, seen, total = {}, {}, 0
  for i = 1, #found do
    local r = found[i]
    local key = r.kind .. "|" .. lower(r.name) .. "|" .. lower(r.detail or "")
    if not seen[key] then
      seen[key] = true
      total = total + 1
      if #rows < limit then rows[#rows + 1] = r end
    end
  end
  if total == 0 and not note then note = L["Nothing found."] end
  return { rows = rows, total = total, note = note }
end

local activeJob

-- Cancels any in-flight search job.
function Search.Cancel()
  if activeJob then
    GS.Cancel(activeJob)
    activeJob = nil
  end
end

-- Searches all enabled sources for text and calls done({ rows, total, note }).
function Search.Query(text, done)
  Search.Cancel()
  if type(done) ~= "function" then return end
  local q = Search.Parse(text)
  if not q then
    done({ rows = {}, total = 0, note = Search.Hint() })
    return
  end

  local enabled = GS.DB().sources
  if not (enabled.commands or enabled.settings or enabled.places) then
    done({ rows = {}, total = 0, note = Search.Hint() })
    return
  end

  -- Slash-prefixed queries only scan commands and finish synchronously.
  if q.slash then
    local found = {}
    if enabled.commands then Sources.SearchCommands(q, found) end
    done(finalize(found, nil))
    return
  end

  local myJob
  myJob = GS.Run(function()
    local found, note = {}, nil
    if enabled.commands then Sources.SearchCommands(q, found) end
    if enabled.settings then Sources.SearchSettings(q, found) end
    if enabled.places then note = Sources.SearchPlaces(q, found) end
    return finalize(found, note)
  end, function(ok, res)
    if myJob and myJob.cancelled then return end
    if activeJob == myJob then activeJob = nil end
    if ok then
      done(res)
    else
      GS.Fail("search", res)
      done({ rows = {}, total = 0, note = L["The search failed."] })
    end
  end)
  activeJob = myJob
end

-- Runs the action associated with a picked result row.
function Search.Execute(row)
  if type(row) ~= "table" then return false, "no_result" end
  if row.kind == "command" then return Sources.RunCommand(row) end
  if row.kind == "settings" then return Sources.OpenSettingsPage(row) end
  return Sources.NavigateTo(row)
end
