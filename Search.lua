local _, ns = ...

-- Query parser, multi-source ranking, sliced search runner and result execution for Grand Spotlight.
local GS = GrandSpotlight
local L, Sources = GS.L, GS.Sources
local lower, format = string.lower, string.format

local Search = {}
GS.Search = Search

local RANK_WORDS = { rare = { [2] = true, [4] = true }, elite = { [1] = true, [2] = true }, boss = { [3] = true } }

-- Applies a classified service/proximity token (category, value, subFilter) to parsed query q.
local function applyToken(q, cat, val, sub, isFuzzy, dist)
  if cat == "near" then
    q.near = true
    return true
  elseif cat == "ammo" then
    if not q.ammo or (q.ammo == "any" and val ~= "any") then
      q.ammo = val
    end
  elseif cat == "class" then
    if not q.classToken then q.classToken = val end
  elseif cat == "profession" then
    if not q.profCandidate then q.profCandidate = val end
  elseif cat == "specialty" then
    if not q.specialty or (q.specialty == "goods" and val == "trade") then
      q.specialty = val
    end
    if sub then q.subFilter = sub end
  elseif cat == "vendor" then
    q.vendor = true
  elseif cat == "kind" then
    if not q.kind or q.kind == "vendor" or (q.kind == "repair" and val == "trainer") then
      q.kind = val
    end
  else
    return false
  end
  if isFuzzy then
    q.fuzzyService = true
    q.fuzzyDist = (q.fuzzyDist or 0) + (dist or 1)
  end
  return true
end

-- Removes words matching dropSet from list in place, returning the remaining words.
local function filterWords(list, dropSet)
  if not next(dropSet) then return list end
  local out = {}
  for i = 1, #list do
    if not dropSet[list[i]] then out[#out + 1] = list[i] end
  end
  return out
end

-- Placeholder hint shown while the search box is empty.
function Search.Hint()
  local s = GS.DB().sources
  if not (s.commands or s.settings or s.toggles or s.cvars or s.places) then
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

  local q, n = { raw = text, words = {}, rest = {}, serviceRest = {} }, 0
  local unmatched = {}
  local rawWords = {}
  for w in Sources.Lower(text):gmatch("[^%s]+") do
    rawWords[#rawWords + 1] = w
    n = n + #w
  end
  if n < 2 then return nil end

  -- Pass 1: classify exact proximity, rank, class and service/shop keywords.
  local coreWords = {}
  local multiWord = #rawWords > 1
  for i = 1, #rawWords do
    local w = rawWords[i]
    q.words[i] = w
    local rank = RANK_WORDS[w] or RANK_WORDS[w:gsub("s$", "")]
    local cat, val, sub = Sources.ClassifyWord(w)
    if cat == "near" and multiWord then
      q.near = true
    elseif rank then
      q.ranks = rank
      coreWords[#coreWords + 1] = w
    elseif cat and cat ~= "near" then
      applyToken(q, cat, val, sub, false, 0)
      coreWords[#coreWords + 1] = w
      if cat == "profession" then
        q.serviceRest[#q.serviceRest + 1] = w
      end
    else
      coreWords[#coreWords + 1] = w
      unmatched[#unmatched + 1] = w
    end
  end

  -- Pass 2: typo-tolerant fuzzy classification for remaining words (length >= 4).
  local fuzzyNearWords = {}
  for i = 1, #unmatched do
    local w = unmatched[i]
    local cat, val, sub, dist = Sources.FuzzyClassifyWord(w, multiWord)
    if cat == "near" and multiWord then
      q.near = true
      fuzzyNearWords[w] = true
    elseif cat and cat ~= "near" then
      applyToken(q, cat, val, sub, true, dist)
      q.rest[#q.rest + 1] = w
    else
      q.rest[#q.rest + 1] = w
      q.serviceRest[#q.serviceRest + 1] = w
    end
  end

  -- Strip fuzzy-matched proximity words from coreWords when other core words remain.
  if next(fuzzyNearWords) then
    local filtered = filterWords(coreWords, fuzzyNearWords)
    if #filtered > 0 then coreWords = filtered end
  end

  -- Pass 3: resolve multi-word skill/profession trainers ("weapon master", "riding trainer", "first aid trainer")
  -- and profession + trainer pairs ("alchemy trainer", "blacksmith trainer", "skinning trainer").
  local wordSet = {}
  for i = 1, #rawWords do wordSet[rawWords[i]] = true end
  local dropService = {}
  if (wordSet["weapon"] or wordSet["weapons"]) and (wordSet["master"] or wordSet["masters"] or q.kind == "trainer") then
    q.kind = "trainer"
    q.trainerSkill = "weapon"
    dropService["weapon"], dropService["weapons"], dropService["master"], dropService["masters"] = true, true, true, true
  elseif wordSet["riding"] and (q.kind == "trainer" or wordSet["instructor"]) then
    q.kind = "trainer"
    q.trainerSkill = "riding"
    dropService["riding"], dropService["instructor"] = true, true
  end

  if q.kind == "trainer" and not (q.trainerProf or q.trainerSkill or q.classToken) then
    local prof = q.profCandidate
    local profWord
    -- Check 3-word and 2-word profession names first (e.g. "first aid", "travail du cuir", "erste hilfe").
    for span = 3, 2, -1 do
      if #rawWords >= span and not prof then
        for i = 1, #rawWords - span + 1 do
          local phrase = table.concat(rawWords, " ", i, i + span - 1)
          local p = Sources.ProfessionForSkill(phrase)
          if p then
            prof = p
            for j = i, i + span - 1 do dropService[rawWords[j]] = true end
            break
          end
        end
      end
    end
    if not prof then
      for i = 1, #rawWords do
        local p = Sources.ProfessionForWord(rawWords[i])
        if p then
          prof, profWord = p, rawWords[i]
          break
        end
      end
    else
      for i = 1, #rawWords do
        if Sources.ProfessionForWord(rawWords[i]) == prof then
          profWord = rawWords[i]
          break
        end
      end
    end
    if prof then
      q.trainerProf = prof
      q.specialty = nil
      if profWord then dropService[profWord] = true end
    end
  end
  if next(dropService) then
    q.serviceRest = filterWords(q.serviceRest, dropService)
  end

  if q.vendor and not (q.kind or q.ammo or q.specialty or q.classToken) then
    q.kind = "vendor"
  end
  q.coreWords = #coreWords > 0 and coreWords or q.words
  return q
end

-- Orders merged search results by accuracy tier, match tightness, explicit slash/source priority, proximity, then name.
local function better(a, b)
  local pa, pb = a.priority or 2, b.priority or 2
  if (pa == 0) ~= (pb == 0) then return pa == 0 end
  if a.score ~= b.score then return a.score < b.score end
  local ta, tb = a.tight or 0, b.tight or 0
  if ta ~= tb then return ta < tb end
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
    local key = r.kind .. "|" .. (r.dedupKey or (lower(r.name) .. "|" .. lower(r.detail or "")))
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
  if not (enabled.commands or enabled.settings or enabled.toggles or enabled.cvars or enabled.places) then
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
    if enabled.toggles then Sources.SearchToggles(q, found) end
    if enabled.cvars then Sources.SearchCVars(q, found) end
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
  if row.kind == "toggle" then return Sources.ToggleSetting(row) end
  if row.kind == "cvar" then return Sources.ToggleCVar(row) end
  return Sources.NavigateTo(row)
end
