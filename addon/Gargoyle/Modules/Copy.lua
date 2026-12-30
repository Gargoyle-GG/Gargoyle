-- Copy for the website: a text of the character you're playing, to paste on the Gargoyle website
-- (My characters > Paste from the game). For players without the Gargoyle app, or who'd rather
-- send a character by hand. The button is in the Characters tab, or type /gargoyle copy.
--
-- The game doesn't let addons put anything on the clipboard, so the text is shown in a box,
-- selected, and you press Ctrl+C. It's made only when you ask, from what the Characters tab
-- reads (Characters.Snapshot); nothing is saved or sent.
--
-- The text is GARGOYLE1:<the character as JSON, in base64>:<checksum>. Base64 (letters, digits,
-- + / =) comes through chats and forms unharmed; the checksum (Adler-32) tells the website when
-- a part was lost in copying. The website reads it in game_import.read_paste.
local _, ns = ...

local Copy = {}
ns.Copy = Copy

local PREFIX = "GARGOYLE1" -- (the number goes up if older websites couldn't read a new text)
local window

-- ---- Making the text ----

-- A Lua value as JSON: whole numbers, true/false, texts and tables (numbered from 1, or empty: a
-- list; anything else: an object).
local function json(value)
  local kind = type(value)
  if kind == "number" then return string.format("%.0f", value) end
  if kind == "boolean" then return tostring(value) end
  if kind == "string" then
    return '"' .. value:gsub('[%c"\\]', function(c) return string.format("\\u%04x", c:byte()) end) .. '"'
  end
  local parts = {}
  if next(value) == nil or value[1] ~= nil then
    for i, entry in ipairs(value) do parts[i] = json(entry) end
    return "[" .. table.concat(parts, ",") .. "]"
  end
  for k, v in pairs(value) do parts[#parts + 1] = json(k) .. ":" .. json(v) end
  return "{" .. table.concat(parts, ",") .. "}"
end

local DIGITS = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"

local function base64(text)
  local out = {}
  local function digit(n) return DIGITS:sub(n % 64 + 1, n % 64 + 1) end
  for i = 1, #text, 3 do -- (three bytes make four digits)
    local a, b, c = text:byte(i, i + 2)
    local n = a * 65536 + (b or 0) * 256 + (c or 0)
    out[#out + 1] = digit(math.floor(n / 262144)) .. digit(math.floor(n / 4096))
      .. (b and digit(math.floor(n / 64)) or "=") .. (c and digit(n) or "=")
  end
  return table.concat(out)
end

local function checksum(text)
  local a, b = 1, 0
  for i = 1, #text do
    a = (a + text:byte(i)) % 65521
    b = (b + a) % 65521
  end
  return string.format("%04x%04x", b, a)
end

function Copy.Encode(character)
  local text = json(character)
  return PREFIX .. ":" .. base64(text) .. ":" .. checksum(text)
end

-- What to know about this text: the parts the game didn't show this time (the website keeps
-- what it had for those), or that only the active one of two specs is in it.
local function notes(character, missing)
  local parts = {}
  if not character.talents then parts[#parts + 1] = "your talents" end
  if not character.gear then parts[#parts + 1] = "your gear" elseif missing then parts[#parts + 1] = "some of your gear" end
  if not character.skills then parts[#parts + 1] = "your professions (open every heading on the game's skills page)" end
  if #parts == 0 then
    if ns.TalentGroups() == 1 or character.groups then return "" end
    return "This is the spec you're playing now. For your other one, switch to it and copy again."
  end
  return "The game didn't show " .. table.concat(parts, ", ") .. ". Close this and try again in a moment, or copy it without."
end

-- ---- The window ----

local WIDTH, HEIGHT = 460, 260

local function create()
  window = CreateFrame("Frame", "GargoyleCopyWindow", UIParent)
  local border = CreateFrame("Frame", nil, window, "DialogBorderTemplate")
  border:SetAllPoints()
  local header = CreateFrame("Frame", nil, window, "DialogHeaderTemplate")
  if header.Setup then header:Setup("Copy for the website") end
  tinsert(UISpecialFrames, "GargoyleCopyWindow") -- Escape closes it
  window:SetSize(WIDTH, HEIGHT)
  window:SetPoint("CENTER")
  window:SetFrameStrata("DIALOG") -- (in front of the Gargoyle window)
  window:SetClampedToScreen(true)
  window:SetMovable(true)
  window:EnableMouse(true)
  window:RegisterForDrag("LeftButton")
  window:SetScript("OnDragStart", window.StartMoving)
  window:SetScript("OnDragStop", window.StopMovingOrSizing)
  window:Hide()

  local function line(font, anchor, gap)
    local fs = window:CreateFontString(nil, "ARTWORK", font)
    if anchor then
      fs:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -gap)
    else
      fs:SetPoint("TOPLEFT", 24, -gap)
    end
    fs:SetWidth(WIDTH - 48)
    fs:SetJustifyH("LEFT")
    return fs
  end
  window.name = line("GameFontNormal", nil, 30)
  local how = line("GameFontHighlightSmall", window.name, 6)
  how:SetText("Press Ctrl+C (Cmd+C on a Mac) to copy the text below. On the Gargoyle website, open My characters, "
    .. "choose Paste from the game and press Ctrl+V. Copy again whenever something changed: it updates the same character.")
  window.notes = line("GameFontNormalSmall", how, 6)

  -- The text, in a box that scrolls. (ScrollFrameTemplate, or the older one: see Core.lua.)
  local inset = CreateFrame("Frame", nil, window, "InsetFrameTemplate")
  inset:SetPoint("TOPLEFT", window, "BOTTOMLEFT", 22, 122)
  inset:SetPoint("BOTTOMRIGHT", -22, 48)
  local made, scroll = pcall(CreateFrame, "ScrollFrame", nil, inset, "ScrollFrameTemplate")
  if not made then scroll = CreateFrame("ScrollFrame", nil, inset, "UIPanelScrollFrameTemplate") end
  scroll:SetPoint("TOPLEFT", 8, -6)
  scroll:SetPoint("BOTTOMRIGHT", -28, 6)
  local box = CreateFrame("EditBox", nil, scroll)
  box:SetMultiLine(true)
  box:SetAutoFocus(false)
  box:SetFontObject("GameFontHighlightSmall")
  box:SetWidth(WIDTH - 44 - 36)
  scroll:SetScrollChild(box)
  -- Always the whole text, selected: a click selects it all again, and typing or cutting puts it back.
  local function selectAll()
    box:SetFocus()
    box:HighlightText()
  end
  box:SetScript("OnEditFocusGained", function() box:HighlightText() end)
  box:SetScript("OnMouseUp", selectAll)
  box:SetScript("OnTextChanged", function(_, typed)
    if typed then
      box:SetText(window.text)
      box:HighlightText()
    end
  end)
  box:SetScript("OnEscapePressed", function() window:Hide() end)
  inset:EnableMouse(true)
  inset:SetScript("OnMouseUp", selectAll)
  window.box, window.selectAll = box, selectAll

  local close = CreateFrame("Button", nil, window, "UIPanelButtonTemplate")
  close:SetSize(110, 22)
  close:SetPoint("BOTTOM", 0, 18)
  close:SetText("Close")
  close:SetScript("OnClick", function() window:Hide() end)
  window:SetScript("OnHide", function()
    box:ClearFocus() -- (or the box would keep the keyboard)
    window.text = ""
    box:SetText("")
  end)
  ns.Sharpen(window)
end

-- Reads the character you're playing and shows its text, selected.
function Copy.Show()
  if InCombatLockdown and InCombatLockdown() then
    ns.say("you're in combat. Copy your character after the fight.")
    return
  end
  local character, missing = ns.Characters.Snapshot()
  if not character then
    ns.say("the game didn't say who you're playing. Try again in a moment.")
    return
  end
  if not window then create() end
  window.text = Copy.Encode(character)
  window.name:SetText(ns.Plain(character.name))
  window.notes:SetText(notes(character, missing))
  window.box:SetText(window.text)
  window:Show()
  window:Raise()
  window.selectAll()
end
