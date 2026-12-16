-- Gargoyle Council: loot council. An addon of its own that needs Gargoyle (the core), which it
-- uses through the Gargoyle table. This file is what happens; Panel.lua is what you see.
--
--   * The host (the master looter, the raid leader or an assistant) opens a boss's loot, then
--     starts a council for its items with a button. Nothing starts by itself.
--   * Every raider with the addon gets one small window for the whole boss: Main spec, Off spec,
--     Minor upgrade or Pass for each item, and a short note. The answer carries what they wear in
--     that slot, and (from their Gargoyle account) how big an upgrade the item is and whether it's
--     on their wishlist. Those are the raider's own word: the council sees them as that.
--   * The council (players the host picked, by name) each have one vote per item, which they can
--     change. The host gives the item to someone: it's announced, written in everyone's history,
--     handed over when the host is the master looter with the loot open (traded otherwise), and
--     saved for the guild's loot history on the website (through the Gargoyle app).
--   * A tie: the host asks for rolls, and the candidates' own /roll shows in the table.
--
-- The addons talk in the game's hidden addon messages (to the raid or party only). Every message
-- is one small fact ("this raider answered Main spec for item 2"), so one that goes missing loses
-- only that fact, and someone who joins late or reloads asks the host for all of them again.
--
-- Who is believed: a council only from someone who may hand out loot (master looter, leader,
-- assistant), and once it runs only from that host; votes only from the council; an answer only
-- for the player the game says sent it. Text from other players is shown, never run.
--
-- Blizzard's add-on rules: free, plain code, nothing automated (every council, answer, vote and
-- award is someone's click).
local _, ns = ...
local G = Gargoyle
if not G then -- (Gargoyle, the core, isn't loaded: the .toc needs it)
  print("|cffd4a017Gargoyle|r: Gargoyle Council needs the Gargoyle addon. Install it with the Gargoyle app (or turn Gargoyle Council off).")
  return
end

local PREFIX = "GargCouncil"
local VERSION = "1" -- (the first letter of every message: another version's are left alone)
local MAX_ITEMS, MAX_COUNCIL, MAX_HISTORY, MAX_AWARDS = 20, 15, 300, 50
local NOTE = 60 -- (letters in an answer's note)
local STALE = 4 * 3600 -- (a council this old is over)
local WON_DAYS = 30 -- ("won lately")

-- The answers, best first; and what else an item can be given for.
local REPLIES = { m = "Main spec", o = "Off spec", u = "Minor upgrade", p = "Pass" }
local ORDER = { m = 1, o = 2, u = 3, p = 4 }
local WHY = { m = "Main spec", o = "Off spec", u = "Minor upgrade", p = "Pass", d = "Disenchant", b = "Guild bank" }

local Council = {
  title = "Council",
  description = "Loot council for raids: answer for each item, the council votes, and the winner is announced.",
  REPLIES = REPLIES, ORDER = ORDER, WHY = WHY,
}
G.RegisterModule("council", Council)
ns.Council, G.Council = Council, Council

local session -- (the council that's running, or nil)
local pending = {} -- (the items in the loot you have open, for a new council: item ids)
local refresh = function() end -- (Panel.lua's)

-- GargoyleDB.council: members (the council you picked: names), open (everyone may watch),
-- announce (awards in raid chat: on unless false), guild (the Gargoyle guild awards are saved
-- for; false: none), session (the running council, kept over a reload), history (what was given
-- to whom). GargoyleDB.lootAwards: the host's awards, waiting for the app to send them.
local function db()
  local saved = GargoyleDB
  if type(saved.council) ~= "table" then saved.council = {} end
  local c = saved.council
  if type(c.members) ~= "table" then c.members = {} end
  if type(c.history) ~= "table" then c.history = {} end
  if type(saved.lootAwards) ~= "table" then saved.lootAwards = {} end
  return c
end

local function hidden(value)
  return issecretvalue ~= nil and issecretvalue(value)
end

-- ---- Who is who ----

-- One spelling of a name, for comparing: the game may write the same player "Zed Zombie" or
-- "Zed-Zombie" depending on where the name comes from.
local function key(name)
  if type(name) ~= "string" or hidden(name) then return nil end
  local k = name:lower():gsub("[%s%-]", "")
  return k ~= "" and k or nil
end
Council.Key = key

local function nameOf(unit)
  local first, surname = UnitName(unit)
  if type(first) ~= "string" or hidden(first) or first == "" then return nil end
  if type(surname) == "string" and not hidden(surname) and surname ~= "" then return first .. " " .. surname end
  return first
end

local function inRaid()
  return IsInRaid ~= nil and IsInRaid() == true
end

local function lootMaster()
  if not (C_PartyInfo and C_PartyInfo.GetLootMethod) then return end
  local ok, method, partyID, raidID = pcall(C_PartyInfo.GetLootMethod)
  if not ok or method ~= ((Enum and Enum.LootMethod and Enum.LootMethod.Masterlooter) or 2) then return end
  return partyID, raidID
end

-- Everyone in your group: { key, name, class, lead (leader or assistant), ml (master looter),
-- me }, by name. Alone, it's just you (so a council can be tried out alone).
function Council.Roster()
  local list = {}
  local mlParty, mlRaid = lootMaster()
  local function add(unit, lead, ml)
    local name = nameOf(unit)
    local k = key(name)
    if not k then return end
    local _, class = UnitClass(unit)
    list[#list + 1] = { key = k, name = name, class = type(class) == "string" and class or nil, lead = lead == true,
                        ml = ml == true, me = UnitIsUnit ~= nil and UnitIsUnit(unit, "player") == true or unit == "player" }
  end
  if inRaid() then
    for i = 1, (GetNumGroupMembers and GetNumGroupMembers() or 0) do
      local _, rank, _, _, _, _, _, _, _, _, isML = GetRaidRosterInfo(i)
      add("raid" .. i, (tonumber(rank) or 0) >= 1, isML == true or mlRaid == i)
    end
  else
    local grouped = IsInGroup ~= nil and IsInGroup() == true
    add("player", not grouped or UnitIsGroupLeader("player") == true, not grouped or mlParty == 0)
    if grouped then
      for i = 1, 4 do
        if UnitExists("party" .. i) then add("party" .. i, UnitIsGroupLeader("party" .. i) == true, mlParty == i) end
      end
    end
  end
  table.sort(list, function(a, b) return a.name:lower() < b.name:lower() end)
  return list
end

local function rosterByKey()
  local by = {}
  for _, r in ipairs(Council.Roster()) do by[r.key] = r end
  return by
end

-- The player a message came from, or nil if they aren't in your group. (A sender the game
-- gives by first name only still counts, when only one player has that first name.)
local function sender(raw, by)
  local k = key(raw)
  if not k then return nil end
  if by[k] then return by[k] end
  local found
  for _, r in pairs(by) do
    if key(r.name:match("^(%S+)")) == k then
      if found then return nil end
      found = r
    end
  end
  return found
end

local function me()
  return key(nameOf("player"))
end

Council.Me = me

local function mayHost(r)
  return r ~= nil and (r.lead or r.ml)
end

function Council.CanHost()
  return mayHost(rosterByKey()[me() or ""])
end

function Council.IsHost()
  return session ~= nil and session.host == me()
end

function Council.OnCouncil(k)
  k = k or me()
  return session ~= nil and (session.host == k or session.council[k] ~= nil)
end

-- May you see the answers and votes? The council always; everyone when the host said so.
function Council.CanWatch()
  return session ~= nil and (session.open or Council.OnCouncil())
end

function Council.Session()
  return session
end

function Council.Pending()
  return pending
end

-- ---- Sending ----

-- The game takes about ten messages at once from an addon, then one a second: ours wait their turn.
local queue, budget, ticking = {}, 10, false
-- "Not now" from the game: too many of yours, too many in the channel, or addon messages are
-- closed for a while (a boss fight). The message waits and is tried again a second later.
local LATER = {}
do
  local results = Enum and Enum.SendAddonMessageResult or {}
  LATER[results.AddonMessageThrottle or 3] = true
  LATER[results.ChannelThrottle or 8] = true
  LATER[results.AddOnMessageLockdown or 11] = true
end

local function channel()
  if inRaid() then return "RAID" end
  if IsInGroup ~= nil and IsInGroup() == true then return "PARTY" end
end

local function pump()
  while budget > 0 and #queue > 0 do
    local m = table.remove(queue, 1)
    local where = m.to and "WHISPER" or channel()
    if where then
      local ok, result = pcall(C_ChatInfo.SendAddonMessage, PREFIX, m.text, where, m.to)
      budget = budget - 1
      if ok and LATER[result] then
        table.insert(queue, 1, m)
        budget = 0
      end
    end
  end
  if #queue > 0 and not ticking then
    ticking = true
    C_Timer.After(1, function()
      ticking = false
      budget = math.min(10, budget + 1)
      pump()
    end)
  elseif #queue == 0 then
    budget = 10
  end
end

local function clean(text) -- (";" keeps a message's parts apart)
  return (tostring(text or ""):gsub("[;%c]", " "))
end

local function pack(kind, ...)
  local parts = { VERSION .. kind }
  for i = 1, select("#", ...) do
    local v = select(i, ...)
    parts[#parts + 1] = v == nil and "" or clean(v)
  end
  return table.concat(parts, ";")
end

local handle -- (below)

-- Tells your group, and yourself (the game's own echo of it is left alone).
local function tell(kind, ...)
  local text = pack(kind, ...)
  queue[#queue + 1] = { text = text }
  pump()
  handle(text, me(), true)
end

local function whisper(to, kind, ...)
  queue[#queue + 1] = { text = pack(kind, ...), to = to }
end

-- ---- The history ----

local function remember(item, award)
  local history = db().history
  history[#history + 1] = { sid = session.id, idx = item.idx, item = item.id, name = award.name, key = award.key,
                            why = award.why, at = award.at, host = session.hostName }
  while #history > MAX_HISTORY do table.remove(history, 1) end
end

local function forget(sid, idx)
  local history = db().history
  for i = #history, 1, -1 do
    if history[i].sid == sid and history[i].idx == idx then table.remove(history, i) end
  end
end

-- How many items a player was given lately for their own use (not disenchanting or the bank).
function Council.Won(k)
  local count, since = 0, time() - WON_DAYS * 86400
  for _, h in ipairs(db().history) do
    if h.key == k and ORDER[h.why] and (h.at or 0) >= since then count = count + 1 end
  end
  return count
end

function Council.History()
  return db().history
end

-- ---- Awards for the website (the host's, through the Gargoyle app) ----

-- The Gargoyle guild your awards are saved for: the one picked, or the first you're an officer of.
function Council.Guild()
  local picked = db().guild
  if picked == false then return nil end
  local first
  for _, g in ipairs(G.sync and G.sync.guilds or {}) do
    if g.officer then
      if g.id == picked then return g end
      first = first or g
    end
  end
  return first
end

function Council.SetGuild(id)
  db().guild = id
end

-- That guild's raid going on now, if it has one (started up to 8 hours ago, or starting within 2).
local function raidNow(guild)
  local now, best = time(), nil
  for _, r in ipairs(guild.raids or {}) do
    if r and not r.host and r.start and r.start - now < 2 * 3600 and now - r.start < 8 * 3600 then
      if not best or math.abs(r.start - now) < math.abs(best.start - now) then best = r end
    end
  end
  return best
end

local function itemName(id)
  local getInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
  local name = getInfo and getInfo(id)
  return type(name) == "string" and name or ("Item " .. id)
end
Council.ItemName = itemName

local function saveAward(item, award)
  local guild = Council.Guild()
  if not guild or not ORDER[award.why] then return end
  local list = GargoyleDB.lootAwards
  if #list >= MAX_AWARDS then
    G.say("that's " .. MAX_AWARDS .. " awards waiting to sync, so this one isn't saved for the website. Reload UI with the Gargoyle app running.")
    return
  end
  local raid = raidNow(guild)
  list[#list + 1] = {
    id = string.format("l%x-%04x", time(), math.random(0, 0xffff)), guild = guild.id, raid = raid and raid.id or nil,
    character = award.name, item = item.id, item_name = itemName(item.id), note = WHY[award.why], at = award.at,
    sid = session.id, idx = item.idx,
  }
end

local function unsaveAward(sid, idx)
  local list = GargoyleDB.lootAwards
  for i = #list, 1, -1 do
    if list[i].sid == sid and list[i].idx == idx then table.remove(list, i) end
  end
end

-- Awards the website has answered are done with.
local function tidyAwards()
  local done, waiting = G.sync and G.sync.done or {}, {}
  for _, a in ipairs(GargoyleDB.lootAwards) do
    if type(a) == "table" and type(a.id) == "string" then
      local result = done[a.id]
      if result == nil then
        waiting[#waiting + 1] = a
      elseif result ~= "saved" then
        G.say(string.format("the award of %s to %s wasn't saved on the website (%s).", G.Plain(a.item_name or "an item"),
                            G.Plain(a.character or "?"), result == "full" and "the guild's loot history is full" or "you need to be an officer of that guild"))
      end
    end
  end
  GargoyleDB.lootAwards = waiting
end

-- ---- What arrives ----

local function number(text, low, high)
  local n = tonumber(text)
  if n and n == math.floor(n) and n >= low and n <= high then return n end
end

local function itemAt(sid, idx)
  if not session or session.id ~= sid then return end
  return session.items[number(idx, 1, MAX_ITEMS) or 0]
end

local function over(s)
  return time() - (s.started or 0) > STALE
end

local function keep()
  db().session = session
end

-- how: "1" the host put it in for the raider, "w" the raider whispered it to the host.
local function reply(item, r, code, eq1, eq2, gain, wish, note, how)
  if not REPLIES[code] then return end
  local gained = number(gain, 0, 100000)
  item.replies[r.key] = {
    key = r.key, name = r.name, class = r.class, code = code, eq = { number(eq1, 1, 9999999), number(eq2, 1, 9999999) },
    gain = gained and gained / 10 or nil, wish = wish == "1", note = G.Cut(strtrim(note or ""), NOTE), manual = how == "1",
    whisper = how == "w",
  }
end

local handlers = {}

-- S: a council starts (or, from the host again, still runs).
function handlers.S(from, by, sid, open, guildName)
  if not mayHost(from) or not sid or sid == "" then return end
  if session and session.id == sid then
    if session.host == from.key then session.open = open == "1" end
    return
  end
  if session and session.host ~= from.key and by[session.host] and not over(session) then return end -- (one at a time)
  session = { id = sid, host = from.key, hostName = from.name, open = open == "1", items = {}, council = {}, acks = {},
              started = time(), guild = guildName ~= "" and guildName or nil }
  if not from.me then tell("K", sid) end
end

-- I: one of its items.
function handlers.I(from, _, sid, idx, itemID)
  if not session or session.id ~= sid or session.host ~= from.key then return end
  idx, itemID = number(idx, 1, MAX_ITEMS), number(itemID, 1, 9999999)
  if not idx or not itemID or session.items[idx] then return end
  session.items[idx] = { idx = idx, id = itemID, replies = {}, votes = {}, rolls = {} }
  if G.Items and G.Items.Load then G.Items.Load(itemID, function() refresh() end) end
end

-- C: the council (part 1 starts the list afresh).
function handlers.C(from, _, sid, part, names)
  if not session or session.id ~= sid or session.host ~= from.key then return end
  if part == "1" then session.council = {} end
  local count = 0
  for _ in pairs(session.council) do count = count + 1 end
  for name in (names or ""):gmatch("[^,]+") do
    local k = key(name)
    if k and count < MAX_COUNCIL and not session.council[k] then
      session.council[k] = strtrim(name)
      count = count + 1
    end
  end
end

-- K: "I have the addon" (so the host sees who can't answer).
function handlers.K(from, _, sid)
  if session and session.id == sid then session.acks[from.key] = true end
end

-- R: a raider's answer for an item (their latest counts).
function handlers.R(from, _, sid, idx, code, eq1, eq2, gain, wish, note)
  local item = itemAt(sid, idx)
  if item and not item.award then reply(item, from, code, eq1, eq2, gain, wish, note) end
end

-- P: an answer the host passes on (to someone who joined late), put in for a raider without the
-- addon (how "1"), or that a raider whispered to the host (how "w").
function handlers.P(from, by, sid, idx, name, code, eq1, eq2, gain, wish, how, note)
  local item = itemAt(sid, idx)
  local k = key(name)
  if not item or session.host ~= from.key or not k then return end
  if code == "" then
    item.replies[k] = nil
    return
  end
  reply(item, by[k] or { key = k, name = strtrim(name) }, code, eq1, eq2, gain, wish, note, how)
end

local function vote(item, voter, candidate)
  if not Council.OnCouncil(voter) then return end
  item.votes[voter] = key(candidate)
end

-- V: a council member's vote (no name: taken back). W: one the host passes on.
function handlers.V(from, _, sid, idx, candidate)
  local item = itemAt(sid, idx)
  if item and not item.award then vote(item, from.key, candidate) end
end

function handlers.W(from, _, sid, idx, voter, candidate)
  local item = itemAt(sid, idx)
  if item and session.host == from.key and key(voter) then vote(item, key(voter), candidate) end
end

-- A: the host gives an item (why "x": takes that back).
function handlers.A(from, by, sid, idx, name, why, at)
  local item = itemAt(sid, idx)
  if not item or session.host ~= from.key then return end
  if why == "x" then
    if item.award then
      item.award = nil
      forget(sid, item.idx)
      if from.me then unsaveAward(sid, item.idx) end
    end
    return
  end
  local k = key(name)
  if not WHY[why] or item.award or (ORDER[why] and not k) then return end
  local who = k and (by[k] or item.replies[k]) or nil
  item.award = { key = k, name = who and who.name or strtrim(name or ""), why = why, at = number(at, 1, 4102444800) or time() }
  remember(item, item.award)
  if from.me then saveAward(item, item.award) end
  if session.rolling == item.idx then session.rolling = nil end
end

-- T: the host asks for rolls for an item.
function handlers.T(from, _, sid, idx)
  local item = itemAt(sid, idx)
  if item and session.host == from.key and not item.award then
    session.rolling = item.idx
    item.rolls = {}
  end
end

-- E: the council is over.
function handlers.E(from, _, sid)
  if session and session.id == sid and session.host == from.key then session = nil end
end

-- Q: "is a council running?", from someone who joined late or reloaded: the host tells them all of it.
local asked = {}
function handlers.Q(from, _, _, _, raw)
  if not Council.IsHost() or from.me or type(raw) ~= "string" then return end
  if asked[from.key] and time() - asked[from.key] < 20 then return end
  asked[from.key] = time()
  Council.Resend(raw)
end

local heard = {} -- (sender -> { since, count }: a flood from one player is dropped)

handle = function(text, from, mine, raw)
  if type(text) ~= "string" or text:sub(1, 1) ~= VERSION then return end
  local kind = text:sub(2, 2)
  local handler = handlers[kind]
  if not handler then return end
  local by = rosterByKey()
  local who = by[from or ""]
  if not who then return end
  if not mine and not (session and session.host == who.key) then
    local h = heard[who.key]
    if not h or time() - h.since >= 10 then
      h = { since = time(), count = 0 }
      heard[who.key] = h
    end
    h.count = h.count + 1
    if h.count > 40 then return end
  end
  local fields, n = {}, 0
  for field in (text:sub(4) .. ";"):gmatch("([^;]*);") do
    n = n + 1
    fields[n] = field
  end
  local had = session
  if kind == "Q" then
    handler(who, by, nil, nil, raw)
  else
    handler(who, by, unpack(fields, 1, 12))
  end
  keep()
  -- (a new council, also one that takes over from an old one whose host left without ending it)
  if Council.OnChange then Council.OnChange(kind, session ~= nil and (had == nil or had.id ~= session.id)) end
  refresh()
end

-- ---- The host ----

local function councilNames()
  local names, seen = {}, {}
  for _, name in ipairs(db().members) do
    local k = key(name)
    if k and not seen[k] and #names < MAX_COUNCIL then
      seen[k] = true
      names[#names + 1] = name
    end
  end
  return names
end

function Council.Members()
  return councilNames()
end

function Council.AddMember(name)
  if not key(name) then return end
  for _, n in ipairs(db().members) do
    if key(n) == key(name) then return end
  end
  if #db().members >= MAX_COUNCIL then return string.format("A council has up to %d members.", MAX_COUNCIL) end
  table.insert(db().members, name)
  if Council.IsHost() then Council.SendCouncil() end
  refresh()
end

function Council.RemoveMember(name)
  local members = db().members
  for i = #members, 1, -1 do
    if key(members[i]) == key(name) then table.remove(members, i) end
  end
  if Council.IsHost() then Council.SendCouncil() end
  refresh()
end

-- The council list goes out in parts that fit a message.
function Council.SendCouncil(to)
  local send = to and function(...) whisper(to, ...) end or tell
  local part, line = 1, ""
  for _, name in ipairs(councilNames()) do
    name = name:gsub(",", " ")
    if #line + #name + 1 > 200 then
      send("C", session.id, part, line)
      part, line = part + 1, ""
    end
    line = line == "" and name or (line .. "," .. name)
  end
  send("C", session.id, part, line)
end

-- ---- Raid chat (the host's announcements: only ever from a click) ----

local toldLocked -- (the council whose host was told raid chat is closed to addons)

-- Is chat closed to addons right now (during a boss fight, in this client)?
local function chatLocked()
  local check = C_ChatInfo and C_ChatInfo.InChatMessagingLockdown
  if type(check) ~= "function" then return false end
  local ok, locked = pcall(check)
  return ok and locked == true
end

local function announce(text)
  if db().announce == false then return end
  local where = channel()
  if not where then return end
  if chatLocked() then
    local sid = session and session.id or ""
    if toldLocked ~= sid then
      toldLocked = sid
      G.say("raid chat is closed to addons during a boss fight, so the council isn't announced there. Tell the raid yourself.")
    end
    return
  end
  -- (this client has it in C_ChatInfo; older ones as a global)
  local send = (C_ChatInfo and type(C_ChatInfo.SendChatMessage) == "function" and C_ChatInfo.SendChatMessage) or SendChatMessage
  if type(send) == "function" then pcall(send, text, where) end
end

local function linkOf(id)
  return (G.Items and G.Items.Link and G.Items.Link(id)) or itemName(id)
end

-- The line a council starts with: its items, by number, and how to answer without the addon.
local function announceStart(items)
  local count = math.min(#items, MAX_ITEMS)
  if count == 1 then
    announce(string.format("Loot council for %s. No Gargoyle Council? Whisper me ms, os, minor or pass (and a short note if you like).", linkOf(items[1])))
    return
  end
  announce(string.format("Loot council for %d items. No Gargoyle Council? Whisper me the item's number and ms, os, minor or pass, like: 2 ms", count))
  local line, lines = "", 0
  for i = 1, count do
    local part = i .. ": " .. linkOf(items[i])
    if line ~= "" and #line + #part + 2 > 250 then
      announce(line)
      lines, line = lines + 1, ""
      if lines >= 4 then return end -- (the rest are in the Council tab)
    end
    line = line == "" and part or (line .. "  " .. part)
  end
  if line ~= "" then announce(line) end
end

-- Starts a council for these items (item ids; the loot you have open if none are given).
-- Returns why not, or nil.
function Council.Start(items)
  items = items or pending
  if session and not over(session) and (Council.IsHost() or rosterByKey()[session.host]) then
    return Council.IsHost() and "End the council that's running first." or "A council is already running."
  end
  if not Council.CanHost() then return "Only the master looter, the raid leader or an assistant can start a council." end
  if #items == 0 then return "Open a boss's loot first, or add an item: /gargoyle council add, then Shift-click the item." end
  session = nil
  local guild = Council.Guild()
  local sid = string.format("%x%03x", time() % 0xfffffff, math.random(0, 0xfff))
  tell("S", sid, db().open and "1" or "0", guild and guild.name or "")
  for i = 1, math.min(#items, MAX_ITEMS) do tell("I", sid, i, items[i]) end
  Council.SendCouncil()
  announceStart(items)
  pending = {}
  return nil
end

function Council.End()
  if Council.IsHost() then
    tell("E", session.id)
  elseif session and (over(session) or not rosterByKey()[session.host]) then
    session = nil -- (the host has gone: nothing more will come)
    keep()
    refresh()
  end
end

-- Everything about the running council, to one player (who asked) by whisper.
function Council.Resend(to)
  local s = session
  whisper(to, "S", s.id, s.open and "1" or "0", s.guild or "")
  for idx = 1, MAX_ITEMS do
    if s.items[idx] then whisper(to, "I", s.id, idx, s.items[idx].id) end
  end
  Council.SendCouncil(to)
  for idx = 1, MAX_ITEMS do
    local item = s.items[idx]
    if item then
      for _, r in pairs(item.replies) do
        whisper(to, "P", s.id, idx, r.name, r.code, r.eq[1], r.eq[2], r.gain and math.floor(r.gain * 10 + 0.5) or "",
                r.wish and "1" or "0", r.manual and "1" or (r.whisper and "w" or "0"), r.note)
      end
      for voter, candidate in pairs(item.votes) do
        whisper(to, "W", s.id, idx, voter, candidate)
      end
      if item.award then whisper(to, "A", s.id, idx, item.award.name, item.award.why, item.award.at) end
    end
  end
  if s.rolling then whisper(to, "T", s.id, s.rolling) end
  pump()
end

-- The host's own entry for a raider without the addon (code nil: takes it out again).
function Council.ReplyFor(idx, name, code)
  if not Council.IsHost() or not session.items[idx] or not key(name) then return end
  tell("P", session.id, idx, name, code or "", "", "", "", "0", "1", "")
end

-- Hands the item over, when you're the master looter with that corpse's loot open and the game
-- lets addons do it. Returns true if it asked the game to.
function Council.Give(idx)
  local item = session and session.items[idx]
  local award = item and item.award
  if not (Council.IsHost() and award and award.key) then return false end
  if type(GiveMasterLoot) ~= "function" or type(GetMasterLootCandidate) ~= "function" or not GetNumLootItems then return false end
  for slot = 1, GetNumLootItems() do
    local link = GetLootSlotLink(slot)
    if type(link) == "string" and not hidden(link) and tonumber(link:match("item:(%d+)")) == item.id then
      for i = 1, 40 do
        local ok, candidate = pcall(GetMasterLootCandidate, slot, i)
        if ok and key(candidate) == award.key then
          GiveMasterLoot(slot, i)
          item.given = true
          return true
        end
      end
    end
  end
  return false
end

-- Gives an item: to a player (why: their answer, or "m" if they have none), or with no player
-- for disenchanting ("d") or the guild bank ("b"). Returns why not, or nil.
function Council.Award(idx, candidate, why)
  if not Council.IsHost() then return "Only the council's host gives items." end
  local item = session.items[idx]
  if not item then return "No such item." end
  if item.award then return "That item was given already. Take it back first." end
  local k = key(candidate)
  local r = k and (item.replies[k] or rosterByKey()[k])
  if k and not r then return "That player isn't here." end
  why = why or (k and item.replies[k] and item.replies[k].code) or "m"
  if not WHY[why] or (not k and ORDER[why]) then return "Pick a player." end
  tell("A", session.id, idx, r and r.name or "", why, time())
  local link = linkOf(item.id)
  if k then
    announce(string.format("%s goes to %s (%s).", link, r.name, WHY[why]))
    if Council.Give(idx) then
      G.say(string.format("%s handed to %s.", link, G.Plain(r.name)))
    else
      G.say(string.format("%s goes to %s: hand it over from the loot window, or trade it.", link, G.Plain(r.name)))
    end
  else
    announce(string.format("%s: %s.", link, WHY[why]))
  end
  return nil
end

function Council.TakeBack(idx)
  if Council.IsHost() and session.items[idx] and session.items[idx].award then
    tell("A", session.id, idx, "", "x")
  end
end

function Council.AskRolls(idx)
  local item = Council.IsHost() and session.items[idx]
  if not item or item.award then return end
  tell("T", session.id, idx)
  announce(string.format("Roll for %s (type /roll) if you were asked to.", linkOf(item.id)))
end

function Council.SetAnnounce(on)
  db().announce = on == true
end

function Council.SetOpen(on)
  db().open = on == true
  if Council.IsHost() then tell("S", session.id, on and "1" or "0", session.guild or "") end
end

-- ---- Everyone ----

-- Your answer for an item. Returns why not, or nil.
function Council.Reply(idx, code, note)
  local item = session and session.items[idx]
  if not item then return "That council is over." end
  if item.award then return "That item was given already." end
  if not REPLIES[code] then return "Pick an answer." end
  local eq = {}
  for _, link in ipairs(G.Items and G.Items.WornThere and G.Items.WornThere(item.id) or {}) do
    eq[#eq + 1] = type(link) == "string" and tonumber(link:match("item:(%d+)")) or nil
  end
  local gain = G.Upgrades and G.Upgrades.Gain and G.Upgrades.Gain(item.id)
  local wish = G.Wishlist and G.Wishlist.Has and G.Wishlist.Has(item.id)
  tell("R", session.id, idx, code, eq[1], eq[2], type(gain) == "table" and gain[2] and math.floor(gain[2] * 10 + 0.5) or "",
       wish and "1" or "0", G.Cut(strtrim(note or ""), NOTE))
  return nil
end

function Council.MyReply(idx)
  local item = session and session.items[idx]
  return item and item.replies[me() or ""]
end

-- Your vote for an item (candidate nil: taken back). Returns why not, or nil.
function Council.Vote(idx, candidate)
  local item = session and session.items[idx]
  if not item or item.award then return "That item was given already." end
  if not Council.OnCouncil() then return "Only the council votes." end
  tell("V", session.id, idx, candidate or "")
  return nil
end

-- ---- Can they use it? ----

-- Who may use which armour (at level 60) and weapons, under Classic rules: by the item's class and
-- subclass ids, and the game's class tokens. Anything not listed (rings, cloaks, trinkets,
-- fishing poles, relics of other kinds...) is "don't know", and nobody is marked.
local ALL = "WARRIOR PALADIN HUNTER ROGUE PRIEST SHAMAN MAGE WARLOCK DRUID"
local USERS = {
  [4] = { -- armour
    [1] = ALL, -- cloth
    [2] = "WARRIOR PALADIN HUNTER ROGUE SHAMAN DRUID", -- leather
    [3] = "WARRIOR PALADIN HUNTER SHAMAN", -- mail
    [4] = "WARRIOR PALADIN", -- plate
    [6] = "WARRIOR PALADIN SHAMAN", -- shields
    [7] = "PALADIN", [8] = "DRUID", [9] = "SHAMAN", -- librams, idols, totems
  },
  [2] = { -- weapons
    [0] = "WARRIOR PALADIN HUNTER SHAMAN", [1] = "WARRIOR PALADIN HUNTER SHAMAN", -- axes
    [4] = "WARRIOR PALADIN ROGUE PRIEST SHAMAN DRUID", [5] = "WARRIOR PALADIN SHAMAN DRUID", -- maces
    [7] = "WARRIOR PALADIN HUNTER ROGUE MAGE WARLOCK", [8] = "WARRIOR PALADIN HUNTER", -- swords
    [6] = "WARRIOR PALADIN HUNTER", -- polearms
    [10] = "WARRIOR HUNTER PRIEST SHAMAN MAGE WARLOCK DRUID", -- staves
    [13] = "WARRIOR HUNTER ROGUE SHAMAN DRUID", -- fist weapons
    [15] = "WARRIOR HUNTER ROGUE PRIEST SHAMAN MAGE WARLOCK DRUID", -- daggers
    [2] = "WARRIOR HUNTER ROGUE", [3] = "WARRIOR HUNTER ROGUE", [18] = "WARRIOR HUNTER ROGUE", -- bows, guns, crossbows
    [16] = "WARRIOR HUNTER ROGUE", -- thrown
    [19] = "PRIEST MAGE WARLOCK", -- wands
  },
}
local KNOWN = {}
for token in ALL:gmatch("%S+") do KNOWN[token] = true end

-- true / false, or nil when it isn't known (the item isn't loaded, or it's of a kind not listed).
function Council.CanUse(itemID, class)
  if type(class) ~= "string" or not KNOWN[class] or type(itemID) ~= "number" then return nil end
  local instant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
  if type(instant) ~= "function" then return nil end
  local ok, _, _, _, _, _, classID, subclassID = pcall(instant, itemID)
  if not ok or type(classID) ~= "number" or type(subclassID) ~= "number" then return nil end
  local users = USERS[classID] and USERS[classID][subclassID]
  if not users then return nil end
  return (" " .. users .. " "):find(" " .. class .. " ", 1, true) ~= nil
end

-- An item's candidates, as the council sees them: best answer first, then by name (never by
-- the upgrade number, which is the raider's own word). Each: the answer, votes, roll, won.
function Council.Candidates(idx)
  local item = session and session.items[idx]
  local list = {}
  if not item then return list end
  local votes = {}
  for voter, candidate in pairs(item.votes) do
    if Council.OnCouncil(voter) then votes[candidate] = (votes[candidate] or 0) + 1 end
  end
  local mine = item.votes[me() or ""]
  for k, r in pairs(item.replies) do
    list[#list + 1] = { key = k, name = r.name, class = r.class, code = r.code, eq = r.eq, gain = r.gain, wish = r.wish,
                        note = r.note, manual = r.manual, whisper = r.whisper, votes = votes[k] or 0, roll = item.rolls[k],
                        won = Council.Won(k), mine = mine == k, cantUse = Council.CanUse(item.id, r.class) == false }
  end
  table.sort(list, function(a, b)
    if ORDER[a.code] ~= ORDER[b.code] then return ORDER[a.code] < ORDER[b.code] end
    return a.name:lower() < b.name:lower()
  end)
  return list
end

-- Who hasn't answered an item yet: { name, addon (false: they don't have the addon) }.
function Council.Unanswered(idx)
  local item = session and session.items[idx]
  local list = {}
  if not item then return list end
  for _, r in ipairs(Council.Roster()) do
    if not item.replies[r.key] then
      list[#list + 1] = { name = r.name, key = r.key, addon = r.key == session.host or session.acks[r.key] == true }
    end
  end
  return list
end

-- What's waiting to sync, for the bottom of the window: "2 loot awards".
function Council.Waiting()
  local count = #GargoyleDB.lootAwards
  if count > 0 then return string.format("%d loot %s", count, count == 1 and "award" or "awards") end
end

-- ---- What the game tells us ----

-- The loot you have open: its items of the group's loot quality or better (rare at least).
local function readLoot()
  pending = {}
  if not (GetNumLootItems and GetLootSlotLink and GetLootSlotInfo) or not Council.CanHost() then return end
  local least = math.max(3, tonumber(GetLootThreshold and GetLootThreshold()) or 3)
  for slot = 1, GetNumLootItems() do
    local link = GetLootSlotLink(slot)
    local _, _, _, _, quality = GetLootSlotInfo(slot)
    if type(link) == "string" and not hidden(link) and type(quality) == "number" and not hidden(quality) and quality >= least then
      local id = tonumber(link:match("item:(%d+)"))
      if id and #pending < MAX_ITEMS then pending[#pending + 1] = id end
    end
  end
end

-- "/roll": the game's own line, "Name rolls 57 (1-100)". The first 1-100 roll of each
-- candidate counts, while the host is asking for rolls.
local ROLL = (RANDOM_ROLL_RESULT or "%s rolls %d (%d-%d)"):gsub("[%(%)%-%.%+%[%]]", "%%%0"):gsub("%%s", "(.+)"):gsub("%%d", "(%%d+)")

local function rolled(text)
  if not (session and session.rolling) or type(text) ~= "string" or hidden(text) then return end
  local name, roll, low, high = text:match("^" .. ROLL .. "$")
  local item = session.items[session.rolling]
  local who = sender(name, rosterByKey())
  if not (item and who and tonumber(low) == 1 and tonumber(high) == 100) then return end
  if item.replies[who.key] and item.rolls[who.key] == nil then
    item.rolls[who.key] = tonumber(roll)
    keep()
    refresh()
  end
end

-- ---- Answers whispered to the host (raiders without the addon) ----
--
-- "ms", "os", "minor" or "pass", maybe with a "!" first, the item's number when several are up
-- ("2 ms", "!2 ms") and a short note after it ("2 ms my last piece"). Read only by the host's
-- addon, only from players in the group, and only while that item is still up. It counts as
-- the raider's answer (their latest answer counts, whichever way it came). Nothing is answered
-- and nothing is hidden: the whisper shows in chat as always.

local WORDS = { ms = "m", main = "m", mainspec = "m", os = "o", off = "o", offspec = "o",
                minor = "u", mu = "u", upgrade = "u", minorupgrade = "u", pass = "p" }
local SECOND = { main = "spec", off = "spec", minor = "upgrade" } -- ("main spec", "minor upgrade")
local SAY = { m = "ms", o = "os", u = "minor", p = "pass" }

-- The item number (or nil), the answer and the note; or nothing, if it isn't an answer.
local function readWhisper(text)
  local rest = text:match("^%s*!?%s*(.-)%s*$") or ""
  local idx, after = rest:match("^(%d+)[%s%p]*(.*)$")
  if idx then rest = after end
  local word, note = rest:match("^(%a+)(.*)$")
  local code = word and WORDS[word:lower()]
  if not code then return end
  if note ~= "" and not note:match("^[%s%p]") then return end -- ("msg", "passed": other words)
  note = note:gsub("^[%s%p]+", "")
  local nextWord, tail = note:match("^(%a+)%s*(.*)$")
  if nextWord and SECOND[word:lower()] == nextWord:lower() then note = tail:gsub("^[%s%p]+", "") end
  return tonumber(idx), code, note
end
Council.ReadWhisper = readWhisper

local toldSecret -- (the council whose host was told whispers can't be read now)
local whispers = {} -- (sender -> { since, count }: a flood is dropped)

local function whispered(text, from)
  if not (session and Council.IsHost()) then return end
  if hidden(text) or hidden(from) then -- (chat is locked during a boss fight: nothing can be read)
    if toldSecret ~= session.id then
      toldSecret = session.id
      G.say("answers whispered to you can't be read during a boss fight. Ask for them again afterwards, or put them in with Answer for...")
    end
    return
  end
  if type(text) ~= "string" or type(from) ~= "string" or #text > 255 then return end
  local idx, code, note = readWhisper(text)
  if not code then return end
  local who = sender(from, rosterByKey())
  if not who or who.me then return end -- (strangers' whispers are just whispers)
  local w = whispers[who.key]
  if not w or time() - w.since >= 30 then
    w = { since = time(), count = 0 }
    whispers[who.key] = w
  end
  w.count = w.count + 1
  if w.count > 10 then return end
  local item
  if idx then
    item = session.items[idx]
  else -- (no number: fine while only one item is still up)
    for i = 1, MAX_ITEMS do
      local it = session.items[i]
      if it and not it.award then
        if item then
          G.say(string.format("%s whispered \"%s\", but several items are up: they need to whisper the item's number too (like: 2 %s).",
                              G.Plain(who.name), REPLIES[code], SAY[code]))
          return
        end
        item = it
      end
    end
  end
  if not item then
    G.say(string.format("%s whispered an answer for item %s, but there's no such item in this council.", G.Plain(who.name), idx or "?"))
    return
  end
  if item.award then
    G.say(string.format("%s whispered an answer for item %d, but it was given already.", G.Plain(who.name), item.idx))
    return
  end
  local had = item.replies[who.key]
  note = G.Cut(strtrim(note or ""), NOTE)
  if had and had.code == code and had.note == note then return end -- (the same again: nothing to send)
  tell("P", session.id, item.idx, who.name, code, "", "", "", "0", "w", note)
end

local toldLoot, wasGrouped

local watcher = CreateFrame("Frame")
watcher:SetScript("OnEvent", function(_, event, a, b, c, d)
  if not G.IsEnabled("council") then return end
  if event == "CHAT_MSG_ADDON" then
    if a ~= PREFIX or (c ~= "RAID" and c ~= "PARTY" and c ~= "WHISPER") then return end
    local who = sender(d, rosterByKey())
    if who and not who.me then handle(b, who.key, false, d) end
  elseif event == "CHAT_MSG_WHISPER" then
    pcall(whispered, a, b) -- (an ordinary whisper must never cause an error)
  elseif event == "CHAT_MSG_SYSTEM" then
    rolled(a)
  elseif event == "LOOT_OPENED" then
    readLoot()
    if #pending > 0 and not session then
      local first = pending[1]
      if toldLoot ~= first then
        toldLoot = first
        G.say(string.format("%d %s for the council: open Gargoyle's Council tab and press Start council.", #pending, #pending == 1 and "item" or "items"))
      end
    end
    refresh()
  elseif event == "GROUP_ROSTER_UPDATE" then
    -- (you just joined a group: is a council running in it?)
    local grouped = channel() ~= nil
    if grouped and not wasGrouped and not session then
      queue[#queue + 1] = { text = pack("Q") }
      pump()
    end
    wasGrouped = grouped
    refresh()
  end
end)

function Council.SetRefresh(fn)
  refresh = fn
end

-- "/gargoyle council ..." (the core's /gargoyle handles everything else).
local HELP = "/gargoyle council opens the Council tab; /gargoyle council add [item] puts an item (Shift-click it) up for the next council; "
  .. "/gargoyle council clear empties that list."
local gargoyle = SlashCmdList.GARGOYLE
SlashCmdList.GARGOYLE = function(message)
  local text = strtrim(message or "")
  local command = text:lower():match("^council%s*(.*)$")
  if not command then
    gargoyle(message)
    if text:lower() == "help" then G.say(HELP) end
  elseif command == "" then
    G.OpenWindow("council")
  elseif command == "clear" then
    pending = {}
    refresh()
  elseif command:sub(1, 3) == "add" then
    local added = 0
    for id in text:gmatch("item:(%d+)") do
      if #pending < MAX_ITEMS then
        pending[#pending + 1] = tonumber(id)
        added = added + 1
      end
    end
    G.say(added > 0 and string.format("%d %s waiting for the council.", #pending, #pending == 1 and "item" or "items")
      or "Type /gargoyle council add, a space, then Shift-click the item.")
    refresh()
  else
    G.say(HELP)
  end
end

function Council:OnLogin()
  local c = db()
  tidyAwards()
  if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix then
    local ok, registered = pcall(C_ChatInfo.RegisterAddonMessagePrefix, PREFIX)
    if not ok or registered == false then
      G.say("Gargoyle Council can't talk to other players' addons right now (the game has no room for its messages). Reload to try again.")
    end
  end
  for _, event in ipairs({ "CHAT_MSG_ADDON", "CHAT_MSG_SYSTEM", "CHAT_MSG_WHISPER", "LOOT_OPENED", "GROUP_ROSTER_UPDATE" }) do
    pcall(watcher.RegisterEvent, watcher, event)
  end
  -- A council from before the reload: still yours to run, or ask its host what happened since.
  local saved = c.session
  if type(saved) == "table" and type(saved.items) == "table" and type(saved.council) == "table" and not over(saved)
    and type(saved.id) == "string" and type(saved.host) == "string" then
    saved.acks = type(saved.acks) == "table" and saved.acks or {}
    for _, item in pairs(saved.items) do
      item.replies, item.votes, item.rolls = item.replies or {}, item.votes or {}, item.rolls or {}
    end
    session = saved
  else
    c.session = nil
  end
  wasGrouped = channel() ~= nil
  if wasGrouped and not Council.IsHost() then
    queue[#queue + 1] = { text = pack("Q") }
    pump()
  end
end

function Council:OnDisable()
  session = nil
  keep()
end
