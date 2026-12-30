-- Characters: keep the characters you pick up to date on your Gargoyle account.
--
-- Pick a character in this tab. While it's picked, the addon reads it as you play: level,
-- race, talents, equipped gear with enchants, and professions. That goes into
-- GargoyleDB.characters, which the game writes on reload or logout; the Gargoyle app
-- sends it to the website, which makes a Gargoyle character from it the first time and
-- updates that one after (game_import.py). Characters that aren't picked are only read when
-- you ask for it: "Copy for the website" (Copy.lua) reads the one you're playing, once, into a
-- text to paste on the website, for players without the app.
--
-- Only the game's ordinary addon functions are used, the ones the character sheet, the
-- talent window and the skills page show. Kept light: nothing at all is watched unless the
-- character you're playing is picked; a change re-reads only the part it touches (new gear:
-- the gear); reading waits a few seconds after a change, and for the end of combat; and of
-- the skills only the professions are kept, so weapon skills going up as you fight don't
-- count as a change to send. (Not read at logout: by then the game reports no gear.)
--
-- Dual spec: the game's two sets of talents are kept apart (entry.groups, see Save), each
-- read only while it's active (the other set's talents too where the game shows them).
-- Gargoyle only reads which set is active: it never switches sets, talents or gear.
--
-- Equipment sets (the game's Equipment Manager): only their names and the item in each slot are
-- read, with three read-only functions (readSets). Gargoyle never puts a set on, saves, changes
-- or deletes one, and never moves an item. Kept only for an app that passes them on
-- (GargoyleSync.sends_gearsets).
local _, ns = ...

local Characters = {
  title = "Characters",
  description = "Keep the characters you pick up to date on your Gargoyle account (level, talents, gear, professions).",
}
ns.RegisterModule("characters", Characters)
ns.Characters = Characters

local DELAY = 3 -- seconds after a change before reading (gear swaps come in bursts)
local RETRIES = 3 -- tries when the game hasn't loaded every equipped item's details yet
local MAX_SKILLS = 80
local PARTS = { "talents", "gear", "skills" }
-- What each change can touch ("all": everything). Only read while the character is picked.
local EVENTS = {
  PLAYER_ENTERING_WORLD = "all", PLAYER_LEVEL_UP = "all",
  PLAYER_EQUIPMENT_CHANGED = "gear",
  CHARACTER_POINTS_CHANGED = "talents", PLAYER_TALENT_UPDATE = "talents", TRAIT_CONFIG_UPDATED = "talents",
  ACTIVE_TALENT_GROUP_CHANGED = "all", -- (dual spec: read once the switch has settled, see switched())
  SKILL_LINES_CHANGED = "skills",
  EQUIPMENT_SETS_CHANGED = "sets", -- (a set made, changed or deleted in the Equipment Manager)
}
local MAX_SETS, SET_NAME = 10, 30
-- The professions the website knows. A skill the game says can be unlearned counts too
-- (that's every profession, in any language), so a new one from Forever isn't missed.
local PROFESSIONS = {
  Alchemy = true, Blacksmithing = true, Enchanting = true, Engineering = true, Leatherworking = true, Tailoring = true,
  Herbalism = true, Mining = true, Skinning = true, Cooking = true, ["First Aid"] = true, Fishing = true,
}
local ui = {}
-- Why the website didn't take a character (results from the app; see game_import.py).
local PROBLEMS = {
  limit = "not added: your account has as many characters from the game as it can hold",
  invalid = "not added: the website couldn't read it",
}

local plain = ns.Plain

-- ---- Reading the character ----

-- WoW Forever: the talents with points in them, from the class's one talent tree
-- (ns.TalentNodes). Each: its tree number, name, spell and the points spent.
local function readTreeTalents()
  local configID = C_ClassTalents and C_ClassTalents.GetActiveConfigID and C_ClassTalents.GetActiveConfigID()
  local nodes = ns.TalentNodes(configID)
  if not nodes then return end
  local talents = {}
  for _, node in ipairs(nodes) do
    if node.rank > 0 then talents[#talents + 1] = { tab = node.tab, rank = node.rank, name = node.name, spell = node.spell } end
  end
  return talents
end

-- Older clients: three talent tabs, each with its talents in rows and columns. `group`: a set
-- of talents (dual spec) other than the active one, as GetTalentInfo's 5th value.
local function readTabTalents(group)
  local talents = {}
  for tab = 1, GetNumTalentTabs() do
    for index = 1, GetNumTalents(tab) do
      local name, _, row, col, rank
      if group then
        name, _, row, col, rank = GetTalentInfo(tab, index, false, false, group)
      else
        name, _, row, col, rank = GetTalentInfo(tab, index)
      end
      if type(name) ~= "string" or type(rank) ~= "number" then return end
      if rank > 0 then talents[#talents + 1] = { tab = tab, row = row, col = col, rank = rank, name = name } end
    end
  end
  return talents
end

-- The points spent, talent by talent. Nil if the game doesn't show talents (or hasn't
-- loaded them yet), so the website keeps what it had.
local function readTalents(level)
  local talents
  if C_Traits and C_Traits.GetTreeNodes then
    if C_SpecializationInfo and C_SpecializationInfo.IsInitialized and not C_SpecializationInfo.IsInitialized() then return end
    talents = readTreeTalents()
  elseif GetNumTalentTabs and GetNumTalents and GetTalentInfo then
    talents = readTabTalents()
  end
  -- None spent from level 10 on: most likely not loaded yet.
  if not talents or (#talents == 0 and level >= 10) then return end
  return talents
end

local function same(a, b)
  if type(a) ~= "table" or type(b) ~= "table" then return a == b end
  for k, v in pairs(a) do
    if not same(v, b[k]) then return false end
  end
  for k in pairs(b) do
    if a[k] == nil then return false end
  end
  return true
end

-- Dual spec: the set of talents that isn't active, where the game shows it. Only with the
-- older talent functions (GetTalentInfo's 5th value names the set; WoW Forever's talent tree
-- shows the active set only), and only trusted when it differs from the active set's: a game
-- that ignores the 5th value shows the active set again. Nil otherwise.
local function readOtherTalents(level, active, activeTalents)
  if not activeTalents or (C_Traits and C_Traits.GetTreeNodes) then return end
  if not (GetNumTalentTabs and GetNumTalents and GetTalentInfo) or ns.TalentGroups() ~= 2 then return end
  local talents = readTabTalents(3 - active)
  if not talents or (#talents == 0 and level >= 10) or same(talents, activeTalents) then return end
  return talents
end

-- Equipped items: slot number, item id and enchant id, from each item's link. Also says
-- whether an item's details weren't loaded yet (it's read again shortly). Nil when nothing
-- is equipped: far more likely the game not showing it than a character with no gear.
local function readGear()
  local gear, missing = {}, false
  for slot = 1, 19 do
    local link = GetInventoryItemLink("player", slot)
    local item, enchant
    if type(link) == "string" then
      item, enchant = link:match("item:(%d+):(%d*)")
    end
    item, enchant = tonumber(item), tonumber(enchant)
    if item then
      gear[#gear + 1] = { slot = slot, item = item, enchant = enchant ~= 0 and enchant or nil }
    elseif GetInventoryItemID and GetInventoryItemID("player", slot) then
      missing = true
    end
  end
  return #gear > 0 and gear or nil, missing
end

-- The game's equipment sets: { { name =, items = { { slot =, item = }, ... } }, ... }, at most
-- MAX_SETS, in the game's own order (by id), each with its slots 1-19 that hold an item (the
-- game answers 0, 1 or -1 for a slot that's empty or left out of the set; slot 0, the ammo, is
-- skipped). Sets without any item are left out. Only these three functions are used, all
-- read-only. Nil (keep what was read before) when the game doesn't have them or one fails.
local function readSets()
  local api = C_EquipmentSet
  if type(api) ~= "table" or type(api.GetEquipmentSetIDs) ~= "function"
      or type(api.GetEquipmentSetInfo) ~= "function" or type(api.GetItemIDs) ~= "function" then return end
  local ok, ids = pcall(api.GetEquipmentSetIDs)
  if not ok or type(ids) ~= "table" then return end
  local sorted = {}
  for _, id in pairs(ids) do
    if type(id) == "number" then sorted[#sorted + 1] = id end
  end
  table.sort(sorted)
  local sets = {}
  for _, id in ipairs(sorted) do
    if #sets >= MAX_SETS then break end
    local fine, name = pcall(api.GetEquipmentSetInfo, id)
    local got, items = pcall(api.GetItemIDs, id)
    if not (fine and got) then return end
    if type(name) == "string" and name ~= "" and type(items) == "table" then
      local kept = {}
      for slot = 1, 19 do
        local item = items[slot]
        if type(item) == "number" and item > 1 and item == math.floor(item) then
          kept[#kept + 1] = { slot = slot, item = item }
        end
      end
      if #kept > 0 then sets[#sets + 1] = { name = ns.Cut(name, SET_NAME), items = kept } end
    end
  end
  return sets
end

-- Professions with their level (all the website uses). Nil if a group of skills is folded
-- away on the skills page, or none are shown yet, so the website keeps what it had.
local function readSkills()
  local skills = {}
  if GetNumSkillLines and GetSkillLineInfo then
    local lines = 0
    for i = 1, GetNumSkillLines() do
      local name, isHeader, isExpanded, rank, _, _, _, canUnlearn = GetSkillLineInfo(i)
      if isHeader and not isExpanded then return end
      if type(name) == "string" and not isHeader and type(rank) == "number" and rank > 0 then
        lines = lines + 1
        -- (canUnlearn is nil where the game doesn't say: then every skill is kept, as before)
        local profession = canUnlearn == true or canUnlearn == nil or PROFESSIONS[name]
        if profession and #skills < MAX_SKILLS then skills[#skills + 1] = { name = name, rank = rank } end
      end
    end
    return lines > 0 and skills or nil -- (every character has some skills: none means not loaded)
  elseif GetProfessions and GetProfessionInfo then
    local indexes = { GetProfessions() } -- (with gaps where there's no profession)
    for i = 1, 6 do
      if indexes[i] then
        local name, _, rank = GetProfessionInfo(indexes[i])
        if type(name) == "string" and type(rank) == "number" and rank > 0 then
          skills[#skills + 1] = { name = name, rank = rank }
        end
      end
    end
    return skills
  end
end

-- Everything the website uses, as the game shows it now (or only the parts asked for, as
-- { gear = true }). Each part is read on its own: one that fails is left out (and kept as it
-- was) without stopping the rest. Also: whether an item's details weren't loaded yet, which
-- set of talents is active (1 or 2), and the other set's talents when the game shows them.
-- The game's equipment sets (part "sets") only for an app that passes them on, or `withSets`.
function Characters.Read(parts, withSets)
  local raceName, raceFile = UnitRace("player")
  local _, classFile = UnitClass("player")
  local level = UnitLevel("player") or 0
  local character = {
    name = ns.PlayerName(), class = classFile, race = raceFile, race_name = raceName,
    faction = UnitFactionGroup("player"), level = level, at = time(),
  }
  local missing, other = false, nil
  local group = ns.TalentGroups() == 2 and ns.ActiveTalentGroup() or 1
  if not parts or parts.talents then
    local ok, talents = pcall(readTalents, level)
    character.talents = ok and talents or nil
    if ns.TalentGroups() == 2 then
      local fine, found = pcall(readOtherTalents, level, group, character.talents)
      other = fine and found or nil
    end
  end
  if not parts or parts.gear then
    local ok, gear, notLoaded = pcall(readGear)
    character.gear = ok and gear or nil
    missing = ok and notLoaded
  end
  if not parts or parts.skills then
    local ok, skills = pcall(readSkills)
    character.skills = ok and skills or nil
  end
  if (not parts or parts.sets) and (withSets or (ns.sync and ns.sync.sendsGearsets)) then
    local ok, sets = pcall(readSets)
    if ok and sets then character.game_sets, character.game_sets_read = sets, true end
  end
  return character, missing, group, other
end

-- ---- Picking ----

function Characters.Entry(key)
  local entry = key and GargoyleDB.characters[key]
  if type(entry) == "table" and type(entry.picked) == "number" then return entry end
end

local retries = 0
local switch -- while the game is switching sets of talents (see Watching below)

-- Dual spec: the last read of each set of talents kept in the saved entry, checked:
-- [1], [2] = { talents, gear, at }.
local function savedGroups(entry)
  local groups = {}
  for g = 1, 2 do
    local set = type(entry.groups) == "table" and entry.groups[g]
    if type(set) == "table" and type(set.at) == "number" then
      groups[g] = { talents = type(set.talents) == "table" and set.talents or nil,
                    gear = type(set.gear) == "table" and set.gear or nil, at = set.at }
    end
  end
  return groups
end

-- Read the character you're playing into GargoyleDB, if it's picked (all of it, or only the
-- parts asked for). A part not read, or that the game didn't show this time, stays as it
-- was. If nothing changed, the saved entry is left alone, keeping the time it was last
-- read, so there's nothing new for the app to send.
--
-- Dual spec: the entry's talents and gear are always the active set's (what older apps and
-- the website read), and entry.groups keeps the last read of each set, with its own time.
-- A set is only filled from reads made while it was active (gear is always what's worn), so
-- one set's talents or gear never end up in the other's. entry.talent_group (the active set)
-- is written only for an app that passes the sets on (GargoyleSync.sends_specs).
function Characters.Save(parts)
  local key = ns.PlayerKey()
  local entry = Characters.Entry(key)
  if not entry then return end
  local character, missing, group, other = Characters.Read(parts)
  character.picked = entry.picked
  local oneSet = ns.TalentGroups() == 1
  local groups = savedGroups(entry)
  if oneSet then groups[2] = nil end
  local set = groups[group]
  for _, part in ipairs(PARTS) do
    if character[part] == nil then
      if part ~= "skills" then character[part] = set and set[part] end
      -- (the entry's own: the active set's when there's only one; skills are shared)
      if character[part] == nil and (oneSet or part == "skills") then character[part] = entry[part] end
    end
  end
  local at = character.at
  if (character.talents ~= nil or character.gear ~= nil)
      and not (set and same(set.talents, character.talents) and same(set.gear, character.gear)) then
    groups[group] = { talents = character.talents, gear = character.gear, at = at }
  end
  if other then
    local was = groups[3 - group]
    if not (was and same(was.talents, other)) then groups[3 - group] = { talents = other, gear = was and was.gear, at = at } end
  end
  character.groups = next(groups) and groups or nil
  if ns.sync and ns.sync.sendsSpecs then character.talent_group = group end
  -- Equipment sets: game_sets_read says they were read (an empty list is lost on the way to the
  -- app); not read this time, the last read stays. None at all for an app that doesn't pass them on.
  if not (ns.sync and ns.sync.sendsGearsets) then
    character.game_sets, character.game_sets_read = nil, nil
  elseif not character.game_sets_read and entry.game_sets_read == true and type(entry.game_sets) == "table" then
    character.game_sets, character.game_sets_read = entry.game_sets, true
  end
  character.at = entry.at
  if not (entry.at and same(character, entry)) then
    character.at = at
    GargoyleDB.characters[key] = character
  end
  -- Items whose details the game hadn't loaded: their gear is read again shortly, a few times.
  if not missing then
    retries = 0
  elseif retries < RETRIES and C_Timer then
    retries = retries + 1
    C_Timer.After(5, function()
      if not switch then Characters.Save({ gear = true }) end -- (a switch of talents reads everything after)
    end)
  end
end

-- The character you're playing, read now, in the shape the website takes (game_import.read), for
-- Copy.lua. Picked or not, and nothing is saved. Dual spec: with the other set of talents too, as
-- far as it's known (what the game shows, or its last read while the character is picked). Also:
-- whether an item's details weren't loaded yet. Nil if the game doesn't say who you are.
function Characters.Snapshot()
  local key = ns.PlayerKey()
  local character, missing, group, other = Characters.Read(nil, true)
  if not (key and character.name and character.class) then return end
  character.key, character.picked, character.talent_group = key, character.at, group
  if ns.TalentGroups() == 2 then
    local entry = Characters.Entry(key)
    local set = entry and savedGroups(entry)[3 - group]
    if other then set = { talents = other, gear = set and set.gear, at = character.at } end
    if set then character.groups = { { group = 3 - group, at = set.at, talents = set.talents, gear = set.gear } } end
  end
  return character, missing
end

function Characters.Pick(on)
  local key = ns.PlayerKey()
  if not key then return end
  if on then
    GargoyleDB.characters[key] = { picked = time() }
    Characters.Save()
  else
    GargoyleDB.characters[key] = nil
  end
  Characters.Watch()
end

-- The website's copy of a picked character (from the app), if it has one.
function Characters.OnWebsite(key)
  for _, c in ipairs(ns.sync.characters) do
    if c.game == key then return c end
  end
end

-- What became of a picked character on its way to the website: "saved" (the website has
-- it as it is now), "problem" (it said no) or "waiting". Also the website's copy, if any.
function Characters.State(key, entry)
  local website = Characters.OnWebsite(key)
  if website and website.read and entry.at and website.read >= entry.at then return "saved", website end
  if not website and PROBLEMS[ns.sync.imports[key]] then return "problem", website end
  return "waiting", website
end

function Characters.Status(key, entry)
  local state, website = Characters.State(key, entry)
  if state == "saved" then return "|cff40c040On your Gargoyle account|r" end
  if state == "problem" then return "|cffe05050" .. PROBLEMS[ns.sync.imports[key]] .. "|r" end
  return website and "|cffe0c040Changes waiting to sync|r" or "|cffe0c040Waiting to sync|r"
end

function Characters.Waiting()
  local n = 0
  for key, entry in pairs(GargoyleDB.characters) do
    if Characters.Entry(key) and Characters.State(key, entry) == "waiting" then n = n + 1 end
  end
  if n == 1 then return "1 character" end
  if n > 1 then return n .. " characters" end
end

-- At login: let go of characters deleted on the website (unless picked again since), and
-- of anything odd in the saved file.
function Characters:OnLogin()
  for key, entry in pairs(GargoyleDB.characters) do
    if type(key) ~= "string" or type(entry) ~= "table" or type(entry.picked) ~= "number" then
      GargoyleDB.characters[key] = nil
    else
      local removed = ns.sync.removed[key]
      if removed and removed >= entry.picked then
        GargoyleDB.characters[key] = nil
        ns.say(string.format("%s was deleted from your Gargoyle account, so it's no longer kept up to date there. "
          .. "Pick it again in the Characters tab to bring it back.", plain(entry.name or "A character")))
      end
    end
  end
end

-- ---- Watching for changes ----

local watcher = CreateFrame("Frame")
local scheduled, afterCombat = false, false
local pending = {} -- the parts to read when the timer's up
local lastGear = 0 -- when the worn gear last changed

local function readPending()
  scheduled = false
  if switch then return end -- (a switch of talents is settling: its own read comes after)
  if InCombatLockdown and InCombatLockdown() then
    afterCombat = true -- (kept for after the fight: no work while it lasts)
    return
  end
  local parts = pending
  pending = {}
  Characters.Save(parts)
  if ui.name and ui.name:IsVisible() then Characters:Refresh() end
end

local function readSoon(part)
  if part == "all" then
    for _, p in ipairs(PARTS) do pending[p] = true end
    pending.sets = true
  elseif part then
    pending[part] = true
  end
  if scheduled or not C_Timer then return end
  scheduled = true
  C_Timer.After(DELAY, readPending)
end

-- Dual spec: after the game switches sets of talents, the new set's talents and its gear (an
-- equipment set swapping in, item by item) take a while to arrive. Everything is read once it
-- has settled: SWITCH_DELAY seconds after the switch, and only while the same set is still
-- active and no gear has changed for SETTLE seconds; otherwise it waits again (a few times
-- at most). Nothing is read in between, so a half-swapped set is never kept.
local SWITCH_DELAY, SETTLE, SWITCH_WAITS = 8, 3, 10

local function switchRead(token)
  if switch ~= token then return end -- (another switch since: its own wait)
  local group = ns.ActiveTalentGroup()
  if (group ~= token.group or time() - lastGear < SETTLE) and token.waits < SWITCH_WAITS then
    token.waits, token.group = token.waits + 1, group
    C_Timer.After(SETTLE, function() switchRead(token) end)
    return
  end
  switch = nil
  readPending() -- (in combat: kept for after the fight, as any read)
end

local function switched()
  for _, p in ipairs(PARTS) do pending[p] = true end
  pending.sets = true
  if not C_Timer then return end
  local token = { group = ns.ActiveTalentGroup(), waits = 0 }
  switch = token
  C_Timer.After(SWITCH_DELAY, function() switchRead(token) end)
end

watcher:SetScript("OnEvent", function(_, event)
  if event == "PLAYER_EQUIPMENT_CHANGED" then lastGear = time() end
  if event == "ACTIVE_TALENT_GROUP_CHANGED" then
    switched()
  elseif event == "PLAYER_REGEN_ENABLED" then
    if afterCombat then
      afterCombat = false
      readSoon()
    end
  else
    readSoon(EVENTS[event])
  end
end)

-- Watches for changes only while the character you're playing is picked (and the feature
-- is on); otherwise the addon does nothing at all here.
function Characters.Watch()
  watcher:UnregisterAllEvents()
  if not (ns.IsEnabled("characters") and Characters.Entry(ns.PlayerKey())) then return end
  for event in pairs(EVENTS) do
    pcall(watcher.RegisterEvent, watcher, event) -- (one this version of the game doesn't have is skipped)
  end
  pcall(watcher.RegisterEvent, watcher, "PLAYER_REGEN_ENABLED")
end

function Characters:OnEnable()
  Characters.Watch()
  if Characters.Entry(ns.PlayerKey()) then readSoon("all") end
end

function Characters:OnDisable()
  watcher:UnregisterAllEvents()
end

-- ---- The tab ----

local ROWS, ROW_HEIGHT = 8, 26

local function className(classFile)
  local name = classFile and LOCALIZED_CLASS_NAMES_MALE and LOCALIZED_CLASS_NAMES_MALE[classFile]
  return name or (classFile or ""):lower()
end

local function describe(entry)
  return string.format("Level %s %s", tostring(entry.level or "?"), plain(className(entry.class)))
end

local function classColor(classFile)
  local color = RAID_CLASS_COLORS and RAID_CLASS_COLORS[classFile or ""]
  return color and color.colorStr and ("|c" .. color.colorStr) or "|cffffffff"
end

local function classIcon(classFile, size)
  local name = type(classFile) == "string" and classFile:match("^%a+$")
  return name and ns.Icon("classicon-" .. name:lower(), size) or ""
end

function Characters:Refresh()
  if not ui.name then return end
  if ns.UpdateStatus then ns.UpdateStatus() end
  local key = ns.PlayerKey()
  local entry = Characters.Entry(key)
  local _, classFile = UnitClass("player")
  if SetPortraitTexture then SetPortraitTexture(ui.portrait, "player") end
  ui.name:SetText(plain(ns.PlayerName()))
  ui.level:SetText(describe({ level = UnitLevel("player"), class = classFile }))
  if not key then
    ui.status:SetText("The game didn't say who you're playing. Try again after a reload.")
  elseif entry then
    ui.status:SetText(Characters.Status(key, entry))
  elseif Characters.OnWebsite(key) then -- (pasted there, or no longer picked)
    ui.status:SetText("On your Gargoyle account, but not kept up to date.")
  elseif not ns.sync.loaded then -- (no app: the addon can't know what's on the account)
    ui.status:SetText("Not kept up to date by the Gargoyle app.")
  else
    ui.status:SetText("Not on your Gargoyle account.")
  end
  ui.pick:SetText(entry and "Stop keeping it up to date" or "Keep it up to date")
  ui.pick:SetEnabled(key ~= nil)

  local picked = {}
  for k, e in pairs(GargoyleDB.characters) do
    if Characters.Entry(k) then picked[#picked + 1] = { key = k, entry = e } end
  end
  table.sort(picked, function(a, b) return tostring(a.entry.name):lower() < tostring(b.entry.name):lower() end)
  for i, row in ipairs(ui.rows) do
    local p = picked[i]
    row:SetShown(p ~= nil)
    if p then
      local e = p.entry
      row.name:SetText(string.format("%s %s%s|r   |cffb0b0b0%s|r", classIcon(e.class, 16), classColor(e.class),
        plain(e.name or "?"), describe(e)))
      row.status:SetText(Characters.Status(p.key, e))
    end
  end
  ui.more:SetText(#picked > ROWS and string.format("and %d more", #picked - ROWS) or "")
  ui.none:SetShown(#picked == 0)
end

function Characters:CreatePanel(panel)
  -- Top: the character you're playing.
  local card = CreateFrame("Frame", nil, panel, "InsetFrameTemplate")
  card:SetPoint("TOPLEFT")
  card:SetPoint("TOPRIGHT")
  card:SetHeight(150)
  ui.portrait = card:CreateTexture(nil, "ARTWORK")
  ui.portrait:SetSize(60, 60)
  ui.portrait:SetPoint("TOPLEFT", 16, -14)
  ui.pick = CreateFrame("Button", nil, card, "UIPanelButtonTemplate")
  ui.pick:SetSize(230, 24)
  ui.pick:SetPoint("TOPRIGHT", -16, -18)
  ui.pick:SetScript("OnClick", function()
    local picking = not Characters.Entry(ns.PlayerKey())
    Characters.Pick(picking)
    if picking and not Characters.toldAboutSync then
      Characters.toldAboutSync = true
      ns.say("this character is sent to your Gargoyle account the next time you reload (Reload UI) or log out, "
        .. "with the Gargoyle app running.")
    end
    Characters:Refresh()
  end)
  ui.copy = CreateFrame("Button", nil, card, "UIPanelButtonTemplate")
  ui.copy:SetSize(230, 24)
  ui.copy:SetPoint("TOPRIGHT", ui.pick, "BOTTOMRIGHT", 0, -6)
  ui.copy:SetText("Copy for the website")
  ui.copy:SetScript("OnClick", function() ns.Copy.Show() end)
  ns.Tooltip(ui.copy, "Copy for the website", "Makes a text of this character to copy and paste on the Gargoyle "
    .. "website. No app needed.")
  local function text(font, anchor, gap)
    local fs = card:CreateFontString(nil, "ARTWORK", font)
    fs:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -gap)
    fs:SetPoint("RIGHT", ui.pick, "LEFT", -12, 0)
    fs:SetJustifyH("LEFT")
    return fs
  end
  ui.name = card:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
  ui.name:SetPoint("TOPLEFT", ui.portrait, "TOPRIGHT", 14, -4)
  ui.name:SetPoint("RIGHT", ui.pick, "LEFT", -12, 0)
  ui.name:SetJustifyH("LEFT")
  ui.level = text("GameFontHighlight", ui.name, 4)
  ui.status = text("GameFontHighlight", ui.level, 6)
  local about = card:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
  about:SetPoint("TOPLEFT", ui.portrait, "BOTTOMLEFT", 0, -14)
  about:SetPoint("RIGHT", -16, 0)
  about:SetJustifyH("LEFT")
  about:SetText("While it's kept up to date, this character's level, race, talents, gear, enchants and professions are "
    .. "read as you play. The Gargoyle app sends them to your account when you reload or log out, and it updates the "
    .. "same character there each time. Stopping leaves it on your account as it last was. Without the app: "
    .. "Copy for the website, and paste it there.")

  -- Below: every character picked on this game account.
  local list = CreateFrame("Frame", nil, panel, "InsetFrameTemplate")
  list:SetPoint("TOPLEFT", card, "BOTTOMLEFT", 0, -6)
  list:SetPoint("BOTTOMRIGHT")
  local heading = list:CreateFontString(nil, "ARTWORK", "GameFontNormal")
  heading:SetPoint("TOPLEFT", 12, -10)
  heading:SetText("Kept up to date (characters on this game account)")
  ui.more = list:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
  ui.more:SetPoint("TOPRIGHT", -12, -12)
  ui.none = list:CreateFontString(nil, "ARTWORK", "GameFontDisable")
  ui.none:SetPoint("TOPLEFT", heading, "BOTTOMLEFT", 0, -10)
  ui.none:SetText("None yet.")
  ui.rows = {}
  for i = 1, ROWS do
    local row = CreateFrame("Frame", nil, list)
    row:SetHeight(ROW_HEIGHT)
    row:SetPoint("TOPLEFT", 6, -32 - (i - 1) * ROW_HEIGHT)
    row:SetPoint("RIGHT", -6, 0)
    if i % 2 == 0 then -- (faint stripes, as in the game's lists)
      local stripe = row:CreateTexture(nil, "BACKGROUND")
      stripe:SetAllPoints()
      stripe:SetColorTexture(1, 1, 1, 0.04)
    end
    row.status = row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    row.status:SetPoint("RIGHT", -8, 0)
    row.status:SetJustifyH("RIGHT")
    row.name = row:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    row.name:SetPoint("LEFT", 8, 0)
    row.name:SetPoint("RIGHT", row.status, "LEFT", -10, 0)
    row.name:SetJustifyH("LEFT")
    row.name:SetWordWrap(false)
    ui.rows[i] = row
  end
end
