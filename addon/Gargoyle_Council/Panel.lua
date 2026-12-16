-- Gargoyle Council: what you see. The Council tab in the Gargoyle window (the items on the
-- left, who wants the picked one on the right, and the host's and council's buttons), and the
-- small Answers window every raider gets when a council starts.
local _, ns = ...
local G = Gargoyle
local Council = ns.Council
if not (G and Council) then return end

local REPLIES, ORDER, WHY = Council.REPLIES, Council.ORDER, Council.WHY
local CODES = { "m", "o", "u", "p" }
local SHORT = { m = "Main", o = "Off", u = "Minor", p = "Pass" }
local ITEM_ROWS, ITEM_HEIGHT, ITEM_WIDTH = 9, 30, 236
local ROWS, ROW_HEIGHT, LIST_WIDTH = 11, 22, 528
local ANSWER_ROWS = 8

local ui = { itemOffset = 0, offset = 0, answerOffset = 0 }
local picked -- (the item shown: its number in the council)
local chosen -- (the candidate picked in the list: their name's key)
local confirm -- (the award the host pressed once: "<item>:<player>")

local function text(parent, font, wrap)
  local fs = parent:CreateFontString(nil, "ARTWORK", font or "GameFontHighlightSmall")
  fs:SetJustifyH("LEFT")
  if not wrap then fs:SetWordWrap(false) end
  return fs
end

local function button(parent, label, width, onClick)
  local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
  b:SetSize(width, 22)
  b:SetText(label)
  b:SetScript("OnClick", onClick)
  return b
end

local function colored(name, class)
  local color = class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[class]
  name = G.Plain(name)
  return color and color.colorStr and ("|c" .. color.colorStr .. name .. "|r") or name
end

local function itemIcon(id)
  local instant = (C_Item and C_Item.GetItemIconByID) or GetItemIcon
  return instant and instant(id) or nil
end

local function items()
  local s, list = Council.Session(), {}
  if s then
    for idx = 1, 20 do
      if s.items[idx] then list[#list + 1] = s.items[idx] end
    end
  end
  return list
end

local function say(why)
  if why then G.say(why) end
end

-- ---- The Answers window (every raider's) ----

local answers

local function myClass()
  local _, class = UnitClass("player")
  return type(class) == "string" and class or nil
end

local function refreshAnswers()
  if not answers or not answers:IsShown() then return end
  local list = items()
  if #list == 0 then return answers:Hide() end
  ui.answerOffset = math.max(0, math.min(ui.answerOffset, #list - ANSWER_ROWS))
  local s = Council.Session()
  answers.title:SetText(string.format("Loot council (%s): what would you like?", G.Plain(s.hostName or "?")))
  for i, row in ipairs(answers.rows) do
    local item = list[i + ui.answerOffset]
    row:SetShown(item ~= nil)
    if item then
      row.idx, row.itemID = item.idx, item.id
      row.icon:SetTexture(itemIcon(item.id))
      local mine = Council.MyReply(item.idx)
      local state = item.award and ("|cff999999given to " .. G.Plain(item.award.key and item.award.name or WHY[item.award.why]) .. "|r")
        or (mine and ("|cff40d45cyour answer: " .. REPLIES[mine.code] .. "|r")) or "|cffffd100no answer yet|r"
      row.name:SetText(G.Plain(Council.ItemName(item.id)))
      -- (only a word beside it: every button still works)
      if Council.CanUse(item.id, myClass()) == false then state = state .. "  |cff999999(you can't use it)|r" end
      row.state:SetText(state)
      for _, code in ipairs(CODES) do
        row.buttons[code]:SetEnabled(not item.award and not (mine and mine.code == code))
      end
    end
  end
  answers.more:SetText(#list > ANSWER_ROWS and string.format("%d items: scroll for the rest.", #list) or "")
end

local function createAnswers()
  answers = CreateFrame("Frame", "GargoyleCouncilAnswers", UIParent)
  -- The game's dialog box, with its name plate on top (as Gargoyle's raid reminder has).
  local border = CreateFrame("Frame", nil, answers, "DialogBorderTemplate")
  border:SetAllPoints()
  local header = CreateFrame("Frame", nil, answers, "DialogHeaderTemplate")
  if header.Setup then header:Setup("Gargoyle Council") end
  tinsert(UISpecialFrames, "GargoyleCouncilAnswers") -- Escape closes it
  answers:SetSize(520, 96 + ANSWER_ROWS * 34)
  answers:SetPoint("CENTER", 0, 120)
  answers:SetFrameStrata("HIGH")
  answers:SetClampedToScreen(true)
  answers:SetMovable(true)
  answers:EnableMouse(true)
  answers:RegisterForDrag("LeftButton")
  answers:SetScript("OnDragStart", answers.StartMoving)
  answers:SetScript("OnDragStop", answers.StopMovingOrSizing)
  answers:Hide()
  answers.title = text(answers, "GameFontNormal")
  answers.title:SetPoint("TOPLEFT", 18, -22)
  local noteLabel = text(answers)
  noteLabel:SetPoint("TOPLEFT", 18, -44)
  noteLabel:SetText("A note for the council (optional):")
  answers.note = CreateFrame("EditBox", nil, answers, "InputBoxTemplate")
  answers.note:SetSize(270, 20)
  answers.note:SetPoint("LEFT", noteLabel, "RIGHT", 10, 0)
  answers.note:SetAutoFocus(false)
  answers.note:SetMaxLetters(60)
  answers.rows = {}
  for i = 1, ANSWER_ROWS do
    local row = CreateFrame("Button", nil, answers)
    row:SetSize(484, 32)
    row:SetPoint("TOPLEFT", 18, -66 - (i - 1) * 34)
    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(28, 28)
    row.icon:SetPoint("LEFT", 0, 0)
    row.name = text(row)
    row.name:SetPoint("TOPLEFT", 34, -2)
    row.name:SetWidth(200)
    row.state = text(row)
    row.state:SetPoint("BOTTOMLEFT", 34, 2)
    row.state:SetWidth(200)
    row.buttons = {}
    local x = 238
    for _, code in ipairs(CODES) do
      local b = button(row, SHORT[code], 60, function()
        say(Council.Reply(row.idx, code, answers.note:GetText()))
      end)
      b:SetPoint("LEFT", x, 0)
      G.Tooltip(b, REPLIES[code], code == "p" and "You don't want this item." or "Tell the council you'd like this item.")
      row.buttons[code] = b
      x = x + 62
    end
    row:SetScript("OnEnter", function(self)
      if self.itemID and G.Items then G.Items.Tooltip(self, self.itemID) end
    end)
    row:SetScript("OnLeave", function() GameTooltip:Hide() end)
    row:SetScript("OnClick", function(self)
      if self.itemID and G.Items then G.Items.Click(self.itemID) end
    end)
    answers.rows[i] = row
  end
  answers:EnableMouseWheel(true)
  answers:SetScript("OnMouseWheel", function(_, delta)
    ui.answerOffset = ui.answerOffset - delta
    refreshAnswers()
  end)
  answers.more = text(answers)
  answers.more:SetPoint("BOTTOMLEFT", 18, 14)
  local close = button(answers, "Close", 80, function() answers:Hide() end)
  close:SetPoint("BOTTOMRIGHT", -16, 12)
  G.Sharpen(answers)
end

local wanted -- (the Answers window waits for combat to end)

function Council.ShowAnswers()
  if #items() == 0 then return end
  if InCombatLockdown and InCombatLockdown() then
    wanted = true
    return
  end
  wanted = nil
  if not answers then createAnswers() end
  answers:Show()
  refreshAnswers()
end

-- ---- The Council tab ----

local function wearsText(c)
  local names = {}
  for i = 1, 2 do
    if c.eq[i] then names[#names + 1] = G.Plain(Council.ItemName(c.eq[i])) end
  end
  if #names > 0 then return table.concat(names, ", ") end
  if c.whisper then return "|cff999999by whisper|r" end -- (no addon: nothing known of what they wear)
  return c.manual and "" or "nothing there"
end

local function statusText()
  local s = Council.Session()
  if not G.sync then return "" end
  if s then
    local list, open = items(), 0
    for _, item in ipairs(list) do
      if not item.award then open = open + 1 end
    end
    local who = Council.IsHost() and "You're running this council." or ("Run by " .. G.Plain(s.hostName or "?") .. ".")
    local role = Council.IsHost() and "" or (Council.OnCouncil() and " You're on the council: pick a player and vote."
      or (s.open and " Everyone may watch." or " Only the council sees the answers and votes."))
    return string.format("%s %d of %d items still to give.%s", who, open, #list, role)
  end
  local waiting = #Council.Pending()
  if waiting > 0 and Council.CanHost() then
    return string.format("%d %s ready: press Start council and every raider with Gargoyle Council is asked.", waiting, waiting == 1 and "item" or "items")
  end
  if Council.CanHost() then
    return "No council is running. Open a boss's loot (or /gargoyle council add, then Shift-click an item), then press Start council."
  end
  return "No council is running. The master looter, the raid leader or an assistant starts one, and you're asked what you'd like."
end

local function refreshItems(list)
  ui.itemOffset = math.max(0, math.min(ui.itemOffset, #list - ITEM_ROWS))
  for i, row in ipairs(ui.itemRows) do
    local item = list[i + ui.itemOffset]
    row:SetShown(item ~= nil)
    if item then
      row.idx, row.itemID = item.idx, item.id
      row.icon:SetTexture(itemIcon(item.id))
      row.name:SetText(item.idx .. ". " .. G.Plain(Council.ItemName(item.id))) -- (the number raiders whisper)
      local count = 0
      for _, r in pairs(item.replies) do
        if r.code ~= "p" then count = count + 1 end
      end
      row.state:SetText(item.award and ("|cff40d45c" .. G.Plain(item.award.key and item.award.name or WHY[item.award.why]) .. "|r")
        or string.format("%d %s", count, count == 1 and "wants it" or "want it"))
      row.selected:SetShown(item.idx == picked)
    end
  end
end

local function refreshCandidates(item)
  local watch = Council.CanWatch()
  local list = (item and watch) and Council.Candidates(item.idx) or {}
  ui.offset = math.max(0, math.min(ui.offset, #list - ROWS))
  local found = false
  for i, row in ipairs(ui.rows) do
    local c = list[i + ui.offset]
    row:SetShown(c ~= nil)
    if c then
      row.cand = c
      found = found or c.key == chosen
      row.name:SetText(colored(c.name, c.class) .. (c.mine and " |cffffd100(your vote)|r" or ""))
      -- (a muted word only: nobody is moved or hidden for it)
      row.answer:SetText((c.cantUse and SHORT[c.code] or REPLIES[c.code]) .. (c.manual and " *" or "")
        .. (c.cantUse and " |cff999999can't use|r" or ""))
      row.wears:SetText(wearsText(c))
      row.gain:SetText((c.gain and string.format("+%.1f%%", c.gain) or ((c.manual or c.whisper) and "" or "?")) .. (c.wish and " wish" or ""))
      row.won:SetText(tostring(c.won))
      row.votes:SetText(c.votes > 0 and tostring(c.votes) or "")
      row.roll:SetText(c.roll and tostring(c.roll) or "")
      row.selected:SetShown(c.key == chosen)
    end
  end
  if not found then chosen = nil end
  ui.header:SetShown(item ~= nil and watch)
  if not item then
    ui.note:SetText("")
  elseif not watch then
    local mine = Council.MyReply(item.idx)
    ui.note:SetText(item.award and ("Given to " .. G.Plain(item.award.key and item.award.name or WHY[item.award.why]) .. ".")
      or (mine and ("Your answer: " .. REPLIES[mine.code] .. ". The council is deciding.") or "You haven't answered yet: press Answers."))
  else
    local waiting, without = Council.Unanswered(item.idx), 0
    for _, w in ipairs(waiting) do
      if not w.addon then without = without + 1 end
    end
    local line = item.award and ("Given to " .. G.Plain(item.award.key and item.award.name or WHY[item.award.why])
      .. (item.award.key and (" (" .. WHY[item.award.why] .. ").") or "."))
      or string.format("Waiting for %d %s%s.", #waiting, #waiting == 1 and "answer" or "answers",
                       without > 0 and string.format(" (%d without the addon)", without) or "")
    if chosen and item.replies[chosen] and item.replies[chosen].note ~= "" then
      line = line .. "  " .. G.Plain(item.replies[chosen].name) .. ": \"" .. G.Plain(item.replies[chosen].note) .. "\""
    end
    ui.note:SetText(line .. "  What a raider wears and their upgrade are the raider's own word.")
  end
end

local function refreshButtons(item)
  local s = Council.Session()
  local host, council = Council.IsHost(), s ~= nil and Council.OnCouncil()
  local open = item ~= nil and not item.award
  ui.start:SetShown(s == nil and Council.CanHost())
  ui.start:SetEnabled(#Council.Pending() > 0)
  ui.finish:SetShown(s ~= nil)
  ui.finish:SetText(host and "End council" or "Leave council")
  ui.answer:SetShown(s ~= nil)
  ui.vote:SetShown(council and open)
  ui.vote:SetEnabled(chosen ~= nil)
  local cand = item and chosen and item.replies[chosen]
  for _, b in ipairs({ ui.give, ui.rolls, ui.shard, ui.bank, ui.enter }) do b:SetShown(host and open) end
  ui.give:SetEnabled(cand ~= nil)
  ui.give:SetText(cand and confirm == item.idx .. ":" .. chosen and "Really give it?" or "Give item")
  ui.back:SetShown(host and item ~= nil and item.award ~= nil)
  ui.hand:SetShown(host and item ~= nil and item.award ~= nil and item.award.key ~= nil and not item.given)
  -- The council list, and where awards are saved: the host's own business.
  local setup = Council.CanHost() and (s == nil or host)
  for _, w in ipairs({ ui.members, ui.add, ui.remove, ui.guild, ui.guildLabel }) do w:SetShown(setup) end
  if setup then
    local names = Council.Members()
    for i, name in ipairs(names) do names[i] = G.Plain(name) end
    ui.members:SetText("Council: you" .. (#names > 0 and (", " .. table.concat(names, ", ")) or " (add the players who vote with you)"))
    for _, menu in ipairs({ ui.add, ui.remove, ui.guild }) do menu:GenerateMenu() end
  end
end

-- A new council starts with nothing picked (nothing half-given) from the one before.
local function freshCouncil()
  local s = Council.Session()
  local sid = s and s.id or nil
  if sid == ui.sid then return end
  ui.sid = sid
  picked, chosen, confirm = nil, nil, nil
  ui.itemOffset, ui.offset, ui.answerOffset = 0, 0, 0
  if answers then answers.note:SetText("") end -- (the last boss's note isn't this one's)
end

function Council:Refresh()
  freshCouncil()
  if not ui.panel then return end
  local list = items()
  local item
  for _, it in ipairs(list) do
    if it.idx == picked then item = it end
  end
  if not item then
    item = list[1]
    picked = item and item.idx or nil
    chosen = nil
  end
  if confirm and not (item and chosen and confirm == item.idx .. ":" .. chosen) then confirm = nil end
  ui.status:SetText(statusText())
  refreshItems(list)
  refreshCandidates(item)
  refreshButtons(item)
end

local function column(row, x, width, right)
  local fs = text(row)
  fs:SetPoint("LEFT", x, 0)
  fs:SetWidth(width)
  if right then fs:SetJustifyH("RIGHT") end
  return fs
end

local COLUMNS = { name = { 4, 130 }, answer = { 138, 100 }, wears = { 240, 134 }, gain = { 376, 66 }, won = { 444, 28 },
                  votes = { 474, 26 }, roll = { 502, 24 } }

local function createLists(panel)
  ui.itemRows = {}
  local left = CreateFrame("Frame", nil, panel)
  left:SetPoint("TOPLEFT", 8, -66)
  left:SetSize(ITEM_WIDTH, ITEM_ROWS * ITEM_HEIGHT)
  left:EnableMouseWheel(true)
  left:SetScript("OnMouseWheel", function(_, delta)
    ui.itemOffset = ui.itemOffset - delta
    Council:Refresh()
  end)
  for i = 1, ITEM_ROWS do
    local row = CreateFrame("Button", nil, left)
    row:SetSize(ITEM_WIDTH, ITEM_HEIGHT - 2)
    row:SetPoint("TOPLEFT", 0, -(i - 1) * ITEM_HEIGHT)
    row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
    row.selected = row:CreateTexture(nil, "BACKGROUND")
    row.selected:SetAllPoints()
    row.selected:SetColorTexture(1, 0.82, 0, 0.14)
    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(24, 24)
    row.icon:SetPoint("LEFT", 2, 0)
    row.name = text(row)
    row.name:SetPoint("TOPLEFT", 30, -2)
    row.name:SetWidth(ITEM_WIDTH - 34)
    row.state = text(row)
    row.state:SetPoint("BOTTOMLEFT", 30, 2)
    row.state:SetWidth(ITEM_WIDTH - 34)
    row:SetScript("OnEnter", function(self)
      if self.itemID and G.Items then G.Items.Tooltip(self, self.itemID) end
    end)
    row:SetScript("OnLeave", function() GameTooltip:Hide() end)
    row:SetScript("OnClick", function(self)
      if self.itemID and G.Items and G.Items.Click(self.itemID) then return end
      picked, chosen = self.idx, nil
      Council:Refresh()
    end)
    ui.itemRows[i] = row
  end

  local right = CreateFrame("Frame", nil, panel)
  right:SetPoint("TOPLEFT", 8 + ITEM_WIDTH + 8, -66)
  right:SetSize(LIST_WIDTH, (ROWS + 1) * ROW_HEIGHT)
  right:EnableMouseWheel(true)
  right:SetScript("OnMouseWheel", function(_, delta)
    ui.offset = ui.offset - delta
    Council:Refresh()
  end)
  ui.header = CreateFrame("Frame", nil, right)
  ui.header:SetPoint("TOPLEFT", 0, 0)
  ui.header:SetSize(LIST_WIDTH, ROW_HEIGHT)
  for name, label in pairs({ name = "Player", answer = "Answer", wears = "Wears", gain = "Upgrade", won = "Won", votes = "Votes", roll = "Roll" }) do
    local fs = column(ui.header, COLUMNS[name][1], COLUMNS[name][2])
    fs:SetText("|cffffd100" .. label .. "|r")
  end
  G.Tooltip(ui.header, "The candidates", "Best answer first, then by name. Won: items given to the player for their own use in the last 30 days. "
    .. "A * marks an answer the host put in for a raider without the addon; \"by whisper\" one the raider whispered to the host. "
    .. "\"can't use\": the player's class can't equip that kind of item (a hint only).")
  ui.rows = {}
  for i = 1, ROWS do
    local row = CreateFrame("Button", nil, right)
    row:SetSize(LIST_WIDTH, ROW_HEIGHT - 2)
    row:SetPoint("TOPLEFT", 0, -i * ROW_HEIGHT)
    row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
    row.selected = row:CreateTexture(nil, "BACKGROUND")
    row.selected:SetAllPoints()
    row.selected:SetColorTexture(1, 0.82, 0, 0.14)
    for name, at in pairs(COLUMNS) do row[name] = column(row, at[1], at[2]) end
    row:SetScript("OnClick", function(self)
      chosen = self.cand and self.cand.key or nil
      Council:Refresh()
    end)
    ui.rows[i] = row
  end
  ui.note = text(panel, nil, true)
  ui.note:SetPoint("TOPLEFT", right, "BOTTOMLEFT", 0, -4)
  ui.note:SetWidth(LIST_WIDTH)
  ui.note:SetMaxLines(2)
end

local function createButtons(panel)
  ui.start = button(panel, "Start council", 120, function()
    say(Council.Start())
    Council:Refresh()
  end)
  ui.start:SetPoint("TOPLEFT", 8, -38)
  ui.finish = button(panel, "End council", 120, function()
    if Council.IsHost() then Council.End() else Council.End(); if answers then answers:Hide() end end
    Council:Refresh()
  end)
  ui.finish:SetPoint("TOPLEFT", 8, -38)
  ui.answer = button(panel, "Answers", 90, function() Council.ShowAnswers() end)
  ui.answer:SetPoint("LEFT", ui.finish, "RIGHT", 6, 0)
  G.Tooltip(ui.answer, "Answers", "The window where you say which items you'd like.")

  -- Under the candidates: the council's vote, and the host's buttons.
  local y = -66 - (ROWS + 1) * ROW_HEIGHT - 34
  local x = 8 + ITEM_WIDTH + 8
  ui.vote = button(panel, "Vote", 70, function()
    local item = Council.Session() and Council.Session().items[picked]
    if not item then return end
    say(Council.Vote(picked, item.votes[Council.Me() or ""] == chosen and nil or item.replies[chosen].name))
  end)
  ui.vote:SetPoint("TOPLEFT", x, y)
  G.Tooltip(ui.vote, "Vote", "Your one vote for this item goes to the picked player. Press it again to take it back; pick someone else to move it.")
  ui.give = button(panel, "Give item", 110, function()
    local item = Council.Session() and Council.Session().items[picked]
    local cand = item and chosen and item.replies[chosen]
    if not cand then return end
    if confirm ~= picked .. ":" .. chosen then
      confirm = picked .. ":" .. chosen
      return Council:Refresh()
    end
    confirm = nil
    say(Council.Award(picked, cand.name))
  end)
  ui.give:SetPoint("LEFT", ui.vote, "RIGHT", 6, 0)
  G.Tooltip(ui.give, "Give item", "Gives the item to the picked player (press twice). It's announced, and handed over if you're the master looter with the loot open.")
  ui.rolls = button(panel, "Ask for rolls", 100, function() Council.AskRolls(picked) end)
  ui.rolls:SetPoint("LEFT", ui.give, "RIGHT", 6, 0)
  G.Tooltip(ui.rolls, "Ask for rolls", "For a tie: the candidates type /roll, and their rolls show in the list.")
  ui.shard = button(panel, "Disenchant", 90, function() say(Council.Award(picked, nil, "d")) end)
  ui.shard:SetPoint("LEFT", ui.rolls, "RIGHT", 6, 0)
  ui.bank = button(panel, "Guild bank", 90, function() say(Council.Award(picked, nil, "b")) end)
  ui.bank:SetPoint("LEFT", ui.shard, "RIGHT", 6, 0)
  ui.back = button(panel, "Take it back", 110, function() Council.TakeBack(picked) end)
  ui.back:SetPoint("TOPLEFT", x, y)
  G.Tooltip(ui.back, "Take it back", "Undoes this award, so the item can be given again. (It doesn't move the item itself.)")
  ui.hand = button(panel, "Hand it over", 110, function()
    if not Council.Give(picked) then G.say("Open that boss's loot as the master looter first, with the player nearby. Otherwise trade it.") end
    Council:Refresh()
  end)
  ui.hand:SetPoint("LEFT", ui.back, "RIGHT", 6, 0)

  -- An answer for a raider without the addon.
  ui.enter = CreateFrame("DropdownButton", nil, panel, "WowStyle1DropdownTemplate")
  ui.enter:SetWidth(150)
  ui.enter:SetPoint("TOPLEFT", x, y - 28)
  ui.enter:SetDefaultText("Answer for...")
  ui.enter:SetupMenu(function(_, root)
    if not (picked and Council.IsHost()) then return end
    for _, w in ipairs(Council.Unanswered(picked)) do
      local sub = root:CreateButton(G.Plain(w.name) .. (w.addon and "" or " (no addon)"))
      for _, code in ipairs(CODES) do
        sub:CreateButton(REPLIES[code], function() Council.ReplyFor(picked, w.name, code) end)
      end
    end
  end)
end

local function createSetup(panel)
  ui.members = text(panel, nil, true)
  ui.members:SetPoint("BOTTOMLEFT", 10, 34)
  ui.members:SetWidth(760)
  ui.members:SetMaxLines(2)
  ui.add = CreateFrame("DropdownButton", nil, panel, "WowStyle1DropdownTemplate")
  ui.add:SetWidth(170)
  ui.add:SetPoint("BOTTOMLEFT", 8, 6)
  ui.add:SetDefaultText("Add to council...")
  ui.add:SetupMenu(function(_, root)
    local on = {}
    for _, name in ipairs(Council.Members()) do on[Council.Key(name)] = true end
    for _, r in ipairs(Council.Roster()) do
      if not r.me and not on[r.key] then
        root:CreateButton(G.Plain(r.name), function() say(Council.AddMember(r.name)) end)
      end
    end
  end)
  ui.remove = CreateFrame("DropdownButton", nil, panel, "WowStyle1DropdownTemplate")
  ui.remove:SetWidth(190)
  ui.remove:SetPoint("LEFT", ui.add, "RIGHT", 8, 0)
  ui.remove:SetDefaultText("Take off the council...")
  ui.remove:SetupMenu(function(_, root)
    for _, name in ipairs(Council.Members()) do
      root:CreateButton(G.Plain(name), function() Council.RemoveMember(name) end)
    end
  end)
  ui.guildLabel = text(panel)
  ui.guildLabel:SetPoint("LEFT", ui.remove, "RIGHT", 14, 0)
  ui.guildLabel:SetText("Save awards for:")
  ui.guild = CreateFrame("DropdownButton", nil, panel, "WowStyle1DropdownTemplate")
  ui.guild:SetWidth(190)
  ui.guild:SetPoint("LEFT", ui.guildLabel, "RIGHT", 8, 0)
  ui.guild:SetDefaultText("No guild")
  ui.guild:SetupMenu(function(_, root)
    root:CreateRadio("No guild (keep them in game only)", function() return Council.Guild() == nil end, function() Council.SetGuild(false) end)
    for _, g in ipairs(G.sync and G.sync.guilds or {}) do
      if g.officer then
        root:CreateRadio(G.Plain(g.name), function(id)
          local now = Council.Guild()
          return now ~= nil and now.id == id
        end, function(id) Council.SetGuild(id) end, g.id)
      end
    end
  end)
end

function Council:CreatePanel(panel)
  ui.panel = panel
  ui.status = text(panel, nil, true)
  ui.status:SetPoint("TOPLEFT", 10, -6)
  ui.status:SetWidth(760)
  ui.status:SetMaxLines(2)
  createLists(panel)
  createButtons(panel)
  createSetup(panel)
  panel:SetScript("OnShow", function() Council:Refresh() end)
end

Council.options = {
  { "Loot council: announce the council and each award in raid chat (when you run the council; raiders without the addon can then whisper you their answers)",
    function() return type(GargoyleDB.council) ~= "table" or GargoyleDB.council.announce ~= false end,
    function(on) Council.SetAnnounce(on) end },
  { "Loot council: let every raider watch the answers and votes (when you run the council)",
    function() return type(GargoyleDB.council) == "table" and GargoyleDB.council.open == true end,
    function(on) Council.SetOpen(on) end },
}

-- A council started, or something in it changed.
function Council.OnChange(kind, started)
  if started and not Council.IsHost() then
    G.say(string.format("%s started a loot council: say what you'd like in the Answers window.", G.Plain(Council.Session().hostName or "?")))
    Council.ShowAnswers()
  elseif kind == "I" and not Council.IsHost() then
    Council.ShowAnswers()
  end
  if kind == "E" and answers then answers:Hide() end
end

Council.SetRefresh(function()
  freshCouncil()
  refreshAnswers()
  if ui.panel and ui.panel:IsVisible() then Council:Refresh() end
end)

local combat = CreateFrame("Frame")
combat:SetScript("OnEvent", function()
  if wanted and G.IsEnabled("council") then Council.ShowAnswers() end
end)
pcall(combat.RegisterEvent, combat, "PLAYER_REGEN_ENABLED")
