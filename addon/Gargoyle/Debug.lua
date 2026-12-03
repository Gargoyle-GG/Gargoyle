-- /gargoyle debug: asks the game how it shows a few things this addon reads (names,
-- talents, skills) and saves the answers in GargoyleDB.debug, for working out a game
-- version's differences. Read-only: it only calls the game's ordinary "get" functions.
-- The answers are written to the saved file on /reload or logout.
local _, ns = ...

local MAX_FOUND = 150

-- A value as saved data: numbers, text and true/false as they are, anything else described.
local function keep(value)
  local kind = type(value)
  if kind == "number" or kind == "string" or kind == "boolean" then return value end
  if kind == "table" then
    local copy = {}
    for k, v in pairs(value) do
      if type(k) == "string" or type(k) == "number" then
        local vk = type(v)
        if vk == "number" or vk == "string" or vk == "boolean" then copy[k] = v else copy[k] = "<" .. vk .. ">" end
      end
    end
    return copy
  end
  return "<" .. kind .. ">"
end

-- Every value a call returns (nil included), or the error it raised.
local function collect(ok, ...)
  if not ok then return { error = tostring((...)) } end
  local out = { count = select("#", ...) }
  for i = 1, out.count do
    local value = select(i, ...)
    out[i] = value == nil and "<nil>" or keep(value)
  end
  return out
end

local function try(fn, ...)
  if type(fn) ~= "function" then return { missing = true } end
  return collect(pcall(fn, ...))
end

-- Names of functions in a table (one of the game's C_ namespaces).
local function functions(table_)
  local names = {}
  for k, v in pairs(type(table_) == "table" and table_ or {}) do
    if type(k) == "string" and type(v) == "function" then names[#names + 1] = k end
  end
  table.sort(names)
  return names
end

-- Global functions and C_ namespace functions whose name contains one of the words.
local function find(words)
  local found = {}
  local function matches(name)
    local lower = name:lower()
    for _, word in ipairs(words) do
      if lower:find(word, 1, true) then return true end
    end
  end
  for k, v in pairs(_G) do
    if #found >= MAX_FOUND then break end
    if type(k) == "string" then
      if type(v) == "function" and matches(k) then
        found[#found + 1] = k
      elseif type(v) == "table" and k:sub(1, 2) == "C_" then
        for name, fn in pairs(v) do
          if type(name) == "string" and type(fn) == "function" and matches(name) and #found < MAX_FOUND then
            found[#found + 1] = k .. "." .. name
          end
        end
      end
    end
  end
  table.sort(found)
  return found
end

function ns.Debug()
  local spec = C_SpecializationInfo or {}
  local classID = select(3, UnitClass("player"))
  local guid = UnitGUID("player")
  local report = { at = time() }

  report.names = {
    UnitName = try(UnitName, "player"),
    UnitFullName = try(UnitFullName, "player"),
    GetUnitName = try(GetUnitName, "player", true),
    UnitPVPName = try(UnitPVPName, "player"),
    UnitNameUnmodified = try(UnitNameUnmodified, "player"),
    GetPlayerInfoByGUID = try(GetPlayerInfoByGUID, guid),
    ShouldDisplaySurname = try(C_PlayerInfo and C_PlayerInfo.ShouldDisplaySurname),
    C_PlayerInfo = functions(C_PlayerInfo),
    C_NameUtil = functions(C_NameUtil),
    found = find({ "surname", "lastname", "fullname", "secondaryname" }),
  }

  -- Talents, step by step as Modules/Characters.lua reads them (C_Traits).
  local traits = C_Traits or {}
  local configID = C_ClassTalents and C_ClassTalents.GetActiveConfigID and C_ClassTalents.GetActiveConfigID()
  local config = configID and traits.GetConfigInfo and traits.GetConfigInfo(configID)
  local treeID = type(config) == "table" and config.treeIDs and config.treeIDs[1]
  local nodes = treeID and traits.GetTreeNodes and traits.GetTreeNodes(treeID) or {}
  local spent = {}
  for _, nodeID in ipairs(nodes) do
    local node = traits.GetNodeInfo(configID, nodeID)
    if node and (node.ranksPurchased or 0) > 0 and #spent < 12 then
      local entryID = (node.activeEntry and node.activeEntry.entryID) or (node.entryIDs and node.entryIDs[1])
      local entry = entryID and traits.GetEntryInfo(configID, entryID)
      spent[#spent + 1] = { node = keep(node), entry = keep(entry),
                            definition = keep(entry and entry.definitionID and traits.GetDefinitionInfo(entry.definitionID)) }
    end
  end
  local groups = {}
  for _, group in ipairs(treeID and traits.GetGroupDisplayInfoByTreeID and traits.GetGroupDisplayInfoByTreeID(treeID) or {}) do
    groups[#groups + 1] = keep(group)
  end
  report.talents = {
    initialized = try(spec.IsInitialized),
    configID = configID or "<nil>",
    config = keep(config),
    groups = groups,
    nodes = #nodes,
    spent = spent,
    classID = classID or "<nil>",
    globals = { GetTalentInfo = type(GetTalentInfo), GetNumTalentTabs = type(GetNumTalentTabs) },
  }
  -- What the addon itself reads now.
  if ns.Characters and ns.Characters.Read then
    local ok, character = pcall(ns.Characters.Read)
    report.read = ok and { talents = character.talents and #character.talents or "<nil>",
                           gear = character.gear and #character.gear or "<nil>",
                           skills = character.skills and #character.skills or "<nil>" } or tostring(character)
  end

  -- Talent plans (Modules/Talents.lua): the points to spend, the first node as the talent
  -- window shows it, and what the plan finds.
  local window = PlayerSpellsFrame and PlayerSpellsFrame.TalentsFrame
  local currency = try(traits.GetTreeCurrencyInfo, configID, treeID, false)
  if currency.count then
    local ok, list = pcall(traits.GetTreeCurrencyInfo, configID, treeID, false)
    currency = {}
    for _, c in ipairs(ok and type(list) == "table" and list or {}) do currency[#currency + 1] = keep(c) end
  end
  report.plans = {
    currency = currency,
    firstNode = nodes[1] and keep(traits.GetNodeInfo(configID, nodes[1])) or "<none>",
    window = window and { shown = window:IsShown(), config = try(window.GetConfigID, window),
                          enumerate = type(window.EnumerateAllTalentButtons), buttonsParent = window.ButtonsParent ~= nil,
                          background = window.Background ~= nil } or "<not loaded>",
    eventRegistry = type(EventRegistry),
    specGroup = try(spec.GetActiveSpecGroup),
  }
  if ns.Talents then
    local ok, result = pcall(ns.Talents.Progress)
    report.plans.progress = ok and (result and { planned = result.planned, spent = result.spent, now = result.now,
      todo = #result.todo, over = #result.over, missing = #result.missing } or "<no plan>") or tostring(result)
  end

  report.skills = {
    C_SkillInfo = functions(C_SkillInfo),
    lines = try(C_SkillInfo and C_SkillInfo.GetNumSkillLines),
    first = try(C_SkillInfo and C_SkillInfo.GetSkillLineInfo, 1),
    globalLines = type(GetNumSkillLines),
  }

  GargoyleDB.debug = report
  ns.say("checked. /reload (or log out) to save the answers.")
end

-- ---- /gargoyle pet: measuring your demon (or pet) ----

-- How much of your stats a Warlock's demon gets isn't published, and the game works it out on
-- its own servers, so it's measured: /gargoyle pet starts a session (a name for it can follow:
-- /gargoyle pet no gear), /gargoyle pet again ends it. Each session keeps your stats and your
-- pet's as the game shows them at the start and the end (out of combat: the game hides stats
-- in a fight), and every hit your pet lands from the combat log, each ability on its own,
-- plus your own Demonic Brand hits. Two sessions on a target dummy, one with your spell damage
-- gear on and one without, show how the pet's damage follows yours. Read-only, like the rest
-- of this file. Saved in GargoyleDB.petlog on /reload or logout.
local KEEP_SESSIONS = 12
local KEEP_AMOUNTS = 400 -- (hits kept one by one, an ability: enough for its range)
local SCHOOLS = { "Physical", "Holy", "Fire", "Nature", "Frost", "Shadow", "Arcane" }

local session

local function snapshot()
  local snap = { at = time(), combat = (InCombatLockdown and InCombatLockdown()) and true or false }
  local you = {}
  for i = 2, 7 do you[SCHOOLS[i] .. "SpellDamage"] = try(GetSpellBonusDamage, i)[1] end
  you.spellCrit = try(GetSpellCritChance, 6)[1]
  you.spellHit = try(GetSpellHitModifier)[1]
  you.attackPower = try(UnitAttackPower, "player")
  you.stats = {}
  for i = 1, 5 do you.stats[i] = try(UnitStat, "player", i) end
  you.level = try(UnitLevel, "player")[1]
  snap.you = you
  if try(UnitExists, "pet")[1] ~= true then
    snap.pet = "<none>"
    return snap
  end
  local pet = {
    name = try(UnitName, "pet")[1],
    family = try(UnitCreatureFamily, "pet")[1],
    level = try(UnitLevel, "pet")[1],
    attackPower = try(UnitAttackPower, "pet"),
    damage = try(UnitDamage, "pet"),
    attackSpeed = try(UnitAttackSpeed, "pet"),
    armor = try(UnitArmor, "pet"),
    health = try(UnitHealthMax, "pet")[1],
    mana = try(UnitPowerMax, "pet", 0)[1],
    spellDamage = {},
    resistances = {},
    stats = {},
  }
  for i = 1, 5 do pet.stats[i] = try(UnitStat, "pet", i) end
  for i = 2, 7 do pet.resistances[SCHOOLS[i]] = try(UnitResistance, "pet", i - 1) end
  -- Pets' spell damage has no one well-known function: every one the game might have is asked.
  for _, name in ipairs({ "GetPetSpellBonusDamage", "GetPetSpellDamage", "ComputePetBonus" }) do
    pet.spellDamage[name] = try(_G[name])
  end
  pet.found = find({ "petspell", "petbonus", "petstat", "petscaling" })
  snap.pet = pet
  return snap
end

local function entryFor(name)
  local e = session.abilities[name]
  if not e then
    e = { hits = 0, crits = 0, glancing = 0, total = 0, amounts = {}, missed = {} }
    session.abilities[name] = e
  end
  return e
end

local function landed(name, amount, critical, glancing)
  local e = entryFor(name)
  e.hits = e.hits + 1
  e.total = e.total + amount
  if critical then e.crits = e.crits + 1 end
  if glancing then e.glancing = e.glancing + 1 end
  if not critical and not glancing then
    e.min = math.min(e.min or amount, amount)
    e.max = math.max(e.max or amount, amount)
    if #e.amounts < KEEP_AMOUNTS then e.amounts[#e.amounts + 1] = amount end
  end
end

local function missed(name, kind)
  local e = entryFor(name)
  e.missed[kind] = (e.missed[kind] or 0) + 1
end

-- One combat log line: only your pet's hits, and your own Demonic Brand.
local function onCombatLog(...)
  local _, event, _, source, _, _, _, _, destName = ...
  if not session or type(event) ~= "string" then return end
  local pet = UnitGUID and UnitGUID("pet")
  local fromPet = pet ~= nil and source == pet
  if not fromPet and source ~= (UnitGUID and UnitGUID("player")) then return end
  if fromPet and not session.target and type(destName) == "string" then session.target = destName end
  if event == "SWING_DAMAGE" then
    if not fromPet then return end
    local amount, _, _, _, _, _, critical, glancing = select(12, ...)
    if type(amount) == "number" then landed("Melee", amount, critical, glancing) end
  elseif event == "SWING_MISSED" then
    if fromPet then missed("Melee", tostring((select(12, ...)))) end
  elseif event == "SPELL_DAMAGE" or event == "SPELL_PERIODIC_DAMAGE" or event == "RANGE_DAMAGE" then
    local _, name = select(12, ...)
    local amount, _, _, _, _, _, critical, glancing = select(15, ...)
    if type(name) ~= "string" or type(amount) ~= "number" then return end
    if not fromPet and not name:find("Brand", 1, true) then return end
    landed((fromPet and "" or "You: ") .. name .. (event == "SPELL_PERIODIC_DAMAGE" and " (tick)" or ""), amount, critical, glancing)
  elseif event == "SPELL_MISSED" or event == "RANGE_MISSED" then
    local _, name, _, kind = select(12, ...)
    if fromPet and type(name) == "string" then missed(name, tostring(kind)) end
  end
end

local log = CreateFrame("Frame")
log:SetScript("OnEvent", function()
  if not CombatLogGetCurrentEventInfo then return end
  local ok, err = pcall(function() onCombatLog(CombatLogGetCurrentEventInfo()) end)
  if not ok and session then session.error = tostring(err) end
end)

local function summary(s)
  local names = {}
  for name in pairs(s.abilities) do names[#names + 1] = name end
  table.sort(names)
  local parts = {}
  for _, name in ipairs(names) do
    local e = s.abilities[name]
    local sum = 0
    for _, a in ipairs(e.amounts) do sum = sum + a end
    parts[#parts + 1] = string.format("%s %d hits%s", name, e.hits,
      #e.amounts > 0 and string.format(" (about %d a normal hit)", math.floor(sum / #e.amounts + 0.5)) or "")
  end
  return #parts > 0 and table.concat(parts, ", ") or "no hits from your pet"
end

function ns.PetLog(label)
  if type(GargoyleDB.petlog) ~= "table" then GargoyleDB.petlog = {} end
  local logs = GargoyleDB.petlog
  if session then
    pcall(log.UnregisterEvent, log, "COMBAT_LOG_EVENT_UNFILTERED")
    session.ended = snapshot()
    local s = session
    session = nil
    ns.say(string.format("pet session \"%s\" ended: %s. /reload to save it.", s.label, summary(s)))
    if s.ended.combat then ns.say("(it ended in combat, so the end stats may be hidden: the start stats count.)") end
    return
  end
  if InCombatLockdown and InCombatLockdown() then
    ns.say("start it out of combat: the game hides stats in a fight.")
    return
  end
  label = (label and label ~= "") and label or ("session " .. (#logs + 1))
  session = { label = label, started = snapshot(), abilities = {} }
  logs[#logs + 1] = session
  while #logs > KEEP_SESSIONS do table.remove(logs, 1) end
  pcall(log.RegisterEvent, log, "COMBAT_LOG_EVENT_UNFILTERED")
  if session.started.pet == "<none>" then
    ns.say("no pet out: summon one first, then start again (/gargoyle pet ends this one).")
  else
    ns.say(string.format("pet session \"%s\" started. Let your pet fight a target dummy for a few minutes, then /gargoyle pet again.", label))
  end
end
