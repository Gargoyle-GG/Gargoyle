-- Coalition chat: one chat for every guild in your coalition (the guilds linked on the website).
--
-- It's one of the game's own private chat channels. The website makes its name and password
-- and the Gargoyle app brings them (guild.chat, from Core.lua's ReadSync). You're asked once
-- before Gargoyle joins it, and it leaves the channel again when the coalition's chat was
-- reset, your guild left, or you turn this off.
--
-- Nothing is ever said for you. /co hello says "<Your Guild> hello" in the channel because you
-- typed it (the guild's name, so people know where you're from: the game's channels don't
-- show it). Guild chat is never copied anywhere.
--
-- Gargoyle shows the channel's lines itself, as [Coalition], in the main chat window, instead of
-- adding the channel to the window: an addon's changes to the game's chat windows can break
-- them in fights where the game keeps chat text secret from addons. For the same reason the
-- text and the speaker's name are only ever passed on to be shown, never looked at.
local _, ns = ...
local plain = ns.Plain

local Chat = {
  title = "Coalition chat",
  description = "One chat for all the guilds in your coalition. Type /co and what you want to say. You're asked before it joins.",
}
ns.CoalitionChat = Chat

local COLOR = { 1, 0.6, 0.35 }
local FIRST_JOIN = 10 -- seconds after login: the game's own channels (General, Trade) take their numbers first
local RETRY, TRIES = 10, 4
local MAX_BYTES = 255 -- what the game sends in one chat line
local POPUP = "GARGOYLE_COALITION_CHAT"

local running = false -- the first join has been tried (and the module is on)
local told = false -- said that the channel couldn't be joined

-- db.coalitionChat: answers (coalition id -> joined or not, as you picked) and joined (the
-- channels Gargoyle joined, so it only ever leaves its own).
local function saved()
  local db = GargoyleDB.coalitionChat
  if type(db) ~= "table" then
    db = {}
    GargoyleDB.coalitionChat = db
  end
  if type(db.answers) ~= "table" then db.answers = {} end
  if type(db.joined) ~= "table" then db.joined = {} end
  return db
end

-- Your coalitions' chats, one each (two of your guilds can be in the same one). The guild
-- you're in on this character comes first.
function Chat.List()
  local out, seen = {}, {}
  local playing = GetGuildInfo and GetGuildInfo("player")
  for pass = 1, 2 do
    for _, guild in ipairs(ns.sync.guilds) do
      local chat = guild.chat
      local here = playing ~= nil and (guild.gameName or guild.name) == playing
      if chat and not seen[chat.id] and (pass == 2 or here) then
        seen[chat.id] = true
        out[#out + 1] = chat
      end
    end
  end
  return out
end

-- The channel's number in the game, when you're in it.
local function number(chat)
  local id = GetChannelName and GetChannelName(chat.channel)
  return type(id) == "number" and id > 0 and id or nil
end

function Chat.Connected(chat)
  return ns.IsEnabled("coalition") and saved().answers[chat.id] == true and number(chat) ~= nil
end

function Chat.Answer(chat)
  return saved().answers[chat.id]
end

local function restricted()
  local check = C_ChatInfo and C_ChatInfo.InChatMessagingLockdown
  return check ~= nil and check() == true
end

-- The chat /co talks in: the first you joined.
local function current()
  for _, chat in ipairs(Chat.List()) do
    if Chat.Answer(chat) then return chat end
  end
end

-- Leaves the channels Gargoyle joined that it shouldn't be in any more.
local function leaveOld()
  local keep = {}
  if ns.IsEnabled("coalition") then
    for _, chat in ipairs(Chat.List()) do
      if Chat.Answer(chat) then keep[chat.channel] = true end
    end
  end
  for channel in pairs(saved().joined) do
    if not keep[channel] then
      if LeaveChannelByName then pcall(LeaveChannelByName, channel) end
      saved().joined[channel] = nil
    end
  end
end

local function refresh()
  if ns.RefreshWindow then ns.RefreshWindow() end
end

local function join(chat, try)
  if not running or not ns.IsEnabled("coalition") or not Chat.Answer(chat) then return end
  if number(chat) then
    saved().joined[chat.channel] = true
    refresh()
    return
  end
  if try > TRIES then
    if not told then
      told = true
      ns.say("couldn't join your coalition's chat. Sync with the Gargoyle app and /reload. If that doesn't help, leave a chat "
        .. "channel you don't use: the game only allows so many.")
    end
    return
  end
  if JoinTemporaryChannel then -- (temporary: the game forgets it when you log out)
    saved().joined[chat.channel] = true
    pcall(JoinTemporaryChannel, chat.channel, chat.password)
  end
  C_Timer.After(try == 1 and 2 or RETRY, function() join(chat, try + 1) end)
end

function Chat.Join(chat)
  saved().answers[chat.id] = true
  told = false
  running = true
  ns.say(string.format("joining the chat of %s. Type /co and what you want to say. Everyone in the coalition's guilds can read it. "
    .. "To leave it: the Raids tab's Coalition button.", plain(chat.name)))
  join(chat, 1)
  refresh()
end

function Chat.Leave(chat)
  saved().answers[chat.id] = false
  leaveOld()
  refresh()
end

-- The question, once per coalition.
local function askToJoin(chat)
  if not (StaticPopupDialogs and StaticPopup_Show) then
    ns.say("your coalition has a chat. Join it on the Raids tab (the Coalition button).")
    return
  end
  StaticPopupDialogs[POPUP] = StaticPopupDialogs[POPUP] or {
    text = "%s has a chat for all its guilds.\n\nJoin it? Everyone in those guilds can read what you say there.",
    button1 = "Join", button2 = "No thanks",
    OnAccept = function(_, data) Chat.Join(data) end,
    OnCancel = function(_, data, reason)
      -- (only the button is an answer, not Escape or another window taking its place)
      if reason == "clicked" then Chat.Leave(data) end
    end,
    timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3,
  }
  StaticPopup_Show(POPUP, plain(chat.name), nil, chat)
end

-- ---- Talking ----

-- Says it in the coalition's chat. Returns why not, or nil.
function Chat.Say(message)
  if not ns.IsEnabled("coalition") then return "coalition chat is turned off in Gargoyle's options." end
  local chat = current()
  if not chat then
    local first = Chat.List()[1]
    if not first then return "you have no coalition chat. A guild's leader makes a coalition on the guild's page on the website." end
    askToJoin(first)
    return
  end
  local channel = number(chat)
  if not channel then return "you're not in the coalition's chat yet. It joins a few seconds after you log in." end
  if restricted() then return "the game doesn't let addons send chat right now. Try again after the fight." end
  local line = string.format("<%s> %s", chat.tag, message)
  if #line > MAX_BYTES then return "that's too long for one chat line." end
  local send = (C_ChatInfo and C_ChatInfo.SendChatMessage) or SendChatMessage
  if not send or not pcall(send, line, "CHANNEL", nil, channel) then return "the game didn't send that." end
end

SLASH_GARGOYLECOALITION1 = "/co"
SLASH_GARGOYLECOALITION2 = "/coalition"
SlashCmdList.GARGOYLECOALITION = function(message)
  message = strtrim(message or "")
  if message == "" then
    ns.say("type /co and what you want to say to your coalition, like /co hello.")
    return
  end
  local problem = Chat.Say(message)
  if problem then ns.say(problem) end
end

-- Opens the game's chat box with /co typed in.
function Chat.Write()
  local open = (ChatFrameUtil and ChatFrameUtil.OpenChat) or ChatFrame_OpenChat
  if not (open and pcall(open, "/co ")) then ns.say("type /co and what you want to say.") end
end

-- ---- Showing it ----

local function isSecret(value)
  return issecretvalue ~= nil and issecretvalue(value) == true
end

-- Already in one of the game's chat windows? (Joined by hand with /join: not shown twice.)
local function inAWindow(chat)
  if not GetChatWindowChannels then return false end
  local wanted = chat.channel:lower()
  for window = 1, NUM_CHAT_WINDOWS or 10 do
    for _, name in ipairs({ GetChatWindowChannels(window) }) do -- (name, zone, name, zone...)
      if type(name) == "string" and name:lower() == wanted then return true end
    end
  end
  return false
end

local function classColor(guid)
  if isSecret(guid) or not guid or not GetPlayerInfoByGUID then return nil end
  local _, class = GetPlayerInfoByGUID(guid)
  local color = class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[class]
  return color and color.colorStr
end

-- `text`, `speaker` and `guid` can be secret: format and AddMessage take them, nothing else may.
local function onChat(text, speaker, _, _, _, _, _, index, _, _, line, guid)
  for _, chat in ipairs(Chat.List()) do
    if Chat.Answer(chat) and index == number(chat) and not inAWindow(chat) then
      if line and C_ChatInfo and C_ChatInfo.IsChatLineCensored and C_ChatInfo.IsChatLineCensored(line) then
        text = "|cff909090(a message the game hid)|r"
      end
      local color = classColor(guid)
      -- (the game's own player link: click to whisper, right-click to ignore or report)
      DEFAULT_CHAT_FRAME:AddMessage(string.format("[Coalition] |Hplayer:%s:%d:CHANNEL:%d|h[%s%s%s]|h: %s", speaker, line or 0, index,
        color and ("|c" .. color) or "", speaker, color and "|r" or "", text), COLOR[1], COLOR[2], COLOR[3])
      return
    end
  end
end

-- ---- Starting and stopping ----

local events = CreateFrame("Frame")
events:SetScript("OnEvent", function(_, _, ...)
  local ok, err = pcall(onChat, ...)
  if not ok and not told then
    told = true
    ns.say("couldn't show a line of coalition chat: " .. tostring(err))
  end
end)

local function start()
  if not ns.IsEnabled("coalition") then return end
  if InCombatLockdown and InCombatLockdown() then -- (no question popping up in a fight)
    C_Timer.After(RETRY, start)
    return
  end
  running = true
  leaveOld()
  local asked = false
  for _, chat in ipairs(Chat.List()) do
    if Chat.Answer(chat) then
      join(chat, 1)
    elseif Chat.Answer(chat) == nil and not asked then
      asked = true
      askToJoin(chat)
    end
  end
end

function Chat:OnEnable()
  if #Chat.List() == 0 and next(saved().joined) == nil then return end -- (no coalition, nothing to leave)
  events:RegisterEvent("CHAT_MSG_CHANNEL")
  C_Timer.After(FIRST_JOIN, start)
end

function Chat:OnDisable()
  events:UnregisterEvent("CHAT_MSG_CHANNEL")
  running = false
  leaveOld()
end

ns.RegisterModule("coalition", Chat)
