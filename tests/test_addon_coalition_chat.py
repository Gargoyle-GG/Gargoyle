"""Coalition chat in game (addon/Gargoyle/Modules/Coalition.lua), in the stand-in game of
tests/test_addon.py: asked once, joined and left again, /co says one line with your guild's name,
and the channel's lines are shown without ever looking at text the game keeps secret."""
import pytest

pytest.importorskip("lupa")
from test_addon import API, NOW, Game, sync_lua  # noqa: E402

GUILD = API["guilds"][0]
CHANNEL = "CoalitionABCD2345"
CHAT = {"id": 3, "name": "Dawn Alliance", "channel": CHANNEL, "password": "ABCDEFGH2345", "tag": GUILD["name"]}

# The game's side of chat channels.
CHAT_GAME = """
fake.channels, fake.sent, fake.left, fake.shown, fake.popups, fake.windowChannels = {}, {}, {}, {}, {}, {}
fake.joins = 0
GetGuildInfo = function() return fake.guild end
GetChannelName = function(name) return fake.channels[name] or 0, name, 0 end
JoinTemporaryChannel = function(name, password)
  fake.joins = fake.joins + 1
  if fake.refuse then return end
  fake.password = password
  fake.channels[name] = 5
end
JoinPermanentChannel = function() error("only temporary channels") end
LeaveChannelByName = function(name) fake.channels[name] = nil; table.insert(fake.left, name) end
GetChatWindowChannels = function(i) if i == 1 then return unpack(fake.windowChannels) end end
C_ChatInfo = C_ChatInfo or {}
C_ChatInfo.InChatMessagingLockdown = function() return fake.lockdown == true end
C_ChatInfo.SendChatMessage = function(text, where, language, target) table.insert(fake.sent, where .. " " .. target .. ": " .. text) end
DEFAULT_CHAT_FRAME = { AddMessage = function(_, text) table.insert(fake.shown, text) end }
StaticPopupDialogs = {}
StaticPopup_Show = function(which, a, b, data) table.insert(fake.popups, { which = which, name = a, data = data }) end
"""


def game(chat=CHAT, saved=None, before=""):
    api = {**API, "guilds": [{**GUILD, "coalition": [{"id": 9, "name": "Dawn Patrol"}], "notices": [], "busy": []}]}
    sync = sync_lua(api, {})
    g = Game(sync, saved, before=CHAT_GAME + before + (chat_lua(chat) if chat else ""))
    return g


def chat_lua(chat, guild=1):
    """The app's part, put in the sync table by hand (helper/sync_file.py has its own tests)."""
    fields = ", ".join(f"{k} = {v!r}" if isinstance(v, int) else f'{k} = "{v}"' for k, v in chat.items())
    return f"\nGargoyleSync.guilds[{guild}].coalition_chat = {{ {fields} }}\n"


def joined(**more):
    return game(saved="GargoyleDB = { coalitionChat = { answers = { [3] = true } } }", **more)


def answer(g, accept):
    g.lua.execute("local p = fake.popups[#fake.popups]; local d = StaticPopupDialogs[p.which]; "
                  + ("d.OnAccept({}, p.data)" if accept else "d.OnCancel({}, p.data, 'clicked')"))


def speak(g, text='"hi all"', who='"Anna Archer"', index=5):
    g.lua.execute(f'fake.fire("CHAT_MSG_CHANNEL", {text}, {who}, "", "5. x", "", "", 0, {index}, "x", 0, 77, "guid")')


def co(g, text):
    g.lua.globals().SlashCmdList.GARGOYLECOALITION(text)


def test_asks_once_and_joins_only_on_yes():
    g = game()
    assert g.fake.joins == 0 and len(g.fake.popups) == 0  # (not at login: a few seconds later)
    g.fake.runTimers()
    assert g.fake.popups[1].name == "Dawn Alliance" and g.fake.joins == 0
    answer(g, True)
    assert g.fake.channels[CHANNEL] == 5 and g.fake.password == CHAT["password"]
    assert "Everyone in the coalition's guilds can read it" in g.printed()
    # Next login: joined without asking.
    again = joined()
    again.fake.runTimers()
    assert again.fake.channels[CHANNEL] == 5 and len(again.fake.popups) == 0
    # No: never asked again, and never joined.
    no = game()
    no.fake.runTimers()
    answer(no, False)
    assert no.db.coalitionChat.answers[3] is False and no.fake.joins == 0
    later = game(saved="GargoyleDB = { coalitionChat = { answers = { [3] = false } } }")
    later.fake.runTimers()
    assert len(later.fake.popups) == 0 and later.fake.joins == 0
    # Escape isn't an answer.
    escaped = game()
    escaped.fake.runTimers()
    escaped.lua.execute("local p = fake.popups[1]; StaticPopupDialogs[p.which].OnCancel({}, p.data, 'override')")
    assert escaped.db.coalitionChat.answers[3] is None


def test_no_question_in_a_fight():
    g = game(before="fake.combat = true")
    g.fake.runTimers()
    assert len(g.fake.popups) == 0
    g.fake.combat = False
    g.fake.runTimers()
    assert len(g.fake.popups) == 1


def test_a_reset_or_left_chat_is_left_and_other_channels_never():
    saved = 'GargoyleDB = { coalitionChat = { answers = { [3] = true }, joined = { CoalitionOLD22222 = true } } }'
    mine = "fake.channels.CoalitionOLD22222 = 6; fake.channels.CoalitionOfMyOwn = 7\n"
    g = game(saved=saved, before=mine)
    g.fake.runTimers()
    assert list(g.fake.left.values()) == ["CoalitionOLD22222"] and g.fake.channels[CHANNEL] == 5
    # Out of the coalition: no chat any more.
    out = game(chat=None, saved=saved, before=mine)
    out.fake.runTimers()
    assert list(out.fake.left.values()) == ["CoalitionOLD22222"] and out.fake.joins == 0
    assert out.fake.channels.CoalitionOfMyOwn == 7
    # Turned off in the options: left at once, and nothing is said.
    g.ns.SetEnabled("coalition", False)
    assert g.fake.channels[CHANNEL] is None
    co(g, "hello")
    assert len(g.fake.sent) == 0 and "turned off" in g.printed()


def test_co_says_one_line_with_your_guild():
    g = joined()
    co(g, "hello")  # (before it joined)
    assert len(g.fake.sent) == 0 and "not in the coalition's chat yet" in g.printed()
    g.fake.runTimers()
    co(g, "  hello there ")
    assert list(g.fake.sent.values()) == [f"CHANNEL 5: <{GUILD['name']}> hello there"]
    co(g, "")
    co(g, "x" * 300)
    g.fake.lockdown = True
    co(g, "in a fight")
    assert len(g.fake.sent) == 1
    assert "too long" in g.printed() and "after the fight" in g.printed() and "like /co hello" in g.printed()
    # Nothing is said without /co.
    g.fake.lockdown = False
    for _ in range(5):
        g.fake.runTimers()
    speak(g)
    assert len(g.fake.sent) == 1
    # Not joined: it asks. No coalition: it says so.
    asks = game()
    co(asks, "hello")
    assert len(asks.fake.popups) == 1 and len(asks.fake.sent) == 0
    alone = game(chat=None)
    co(alone, "hello")
    assert "no coalition chat" in alone.printed()


def test_the_channels_lines_are_shown():
    g = joined()
    speak(g)
    assert len(g.fake.shown) == 0  # (not joined yet)
    g.fake.runTimers()
    speak(g)
    speak(g, index=2)  # (Trade)
    assert list(g.fake.shown.values()) == ["[Coalition] |Hplayer:Anna Archer:77:CHANNEL:5|h[Anna Archer]|h: hi all"]
    # Added to a chat window by hand: the game shows it, so Gargoyle doesn't.
    g.lua.execute(f'fake.windowChannels = {{ "General", 1, "{CHANNEL.upper()}", 0 }}')
    speak(g)
    assert len(g.fake.shown) == 1
    # A line the game hid stays hidden.
    g.lua.execute("fake.windowChannels = {}; C_ChatInfo.IsChatLineCensored = function() return true end")
    speak(g, text='"something rude"')
    assert "rude" not in g.fake.shown[2] and "the game hid" in g.fake.shown[2]


def test_secret_text_is_only_passed_on():
    g = joined()
    g.fake.runTimers()
    # Secret values: formatting them is allowed, anything else is an error.
    g.lua.execute("""
        local function no() error("looked at a secret value") end
        local meta = { __eq = no, __lt = no, __le = no, __len = no, __concat = no, __index = no, __tostring = function() return "SECRET" end }
        fake.secrets = {}
        function fake.secret() local s = setmetatable({}, meta); fake.secrets[s] = true; return s end
        issecretvalue = function(v) return fake.secrets[v] == true end
        local format = string.format
        string.format = function(f, ...)
          local args = { n = select("#", ...), ... }
          for i = 1, args.n do if fake.secrets[args[i]] then args[i] = "SECRET" end end
          return format(f, unpack(args, 1, args.n))
        end
        GetPlayerInfoByGUID = function() return "Mage", "MAGE" end
        fake.fire("CHAT_MSG_CHANNEL", fake.secret(), fake.secret(), "", "5. x", "", "", 0, 5, "x", 0, 77, fake.secret())
    """)
    assert list(g.fake.shown.values()) == ["[Coalition] |Hplayer:SECRET:77:CHANNEL:5|h[SECRET]|h: SECRET"]
    assert "couldn't show" not in g.printed()


def test_a_channel_that_cant_be_joined_is_said_once():
    g = joined(before="fake.refuse = true")
    for _ in range(8):
        g.fake.runTimers()
    assert g.fake.joins == 4 and g.printed().count("couldn't join your coalition's chat") == 1


def test_odd_chat_data_is_left_out():
    for odd in ({"channel": "Trade"}, {"channel": "Coalition; /run"}, {"password": "a b"}, {"password": ""}):
        g = game(chat={**CHAT, **odd})
        g.fake.runTimers()
        assert len(g.fake.popups) == 0 and g.fake.joins == 0, odd
    g = joined(chat={**CHAT, "tag": "A|cffff0000<b>"})
    g.fake.runTimers()
    co(g, "hi")
    assert g.fake.sent[1] == "CHANNEL 5: <Acffff0000b> hi"


def test_two_guilds_in_one_coalition_share_its_chat_and_the_guild_you_play_in_comes_first():
    second = {**GUILD, "id": 6, "name": "Second Guild", "game_name": "Second Guild", "raids": []}
    api = {**API, "guilds": [GUILD, second]}
    same = chat_lua(CHAT) + chat_lua({**CHAT, "tag": "Second Guild"}, 2)
    g = Game(sync_lua(api, {}), "GargoyleDB = { coalitionChat = { answers = { [3] = true } } }",
             before=CHAT_GAME + 'fake.guild = "Second Guild"' + same)
    g.fake.runTimers()
    assert g.fake.joins == 1
    co(g, "hi")
    assert g.fake.sent[1] == "CHANNEL 5: <Second Guild> hi"


def test_the_raids_tab_joins_and_leaves():
    g = game()
    g.slash()
    g.click("Coalition")
    assert "not joined" in g.texts()
    g.click("Join chat")
    g.fake.runTimers()
    assert g.fake.channels[CHANNEL] == 5 and "type /co" in g.texts()
    g.click("Leave chat")
    assert g.fake.channels[CHANNEL] is None and g.db.coalitionChat.answers[3] is False
    assert "not joined" in g.texts()


def test_guests_show_their_guild_and_the_spots():
    raid = {"id": 51, "title": "Open raid", "start": NOW + 4 * 86400, "size": 40, "notes": "", "shared": True, "signups": [
        {"name": "Thrallmage", "class": "mage", "role": "dps", "status": "accepted", "note": ""}]}
    g = Game(sync_lua({**API, "guilds": [{**GUILD, "raids": [raid]}]}, {}), None, before=CHAT_GAME
             + '\nGargoyleSync.guilds[1].raids[1].guest_max = 8\nGargoyleSync.guilds[1].raids[1].signups[1].guild = "Dawn |Patrol"\n')
    g.slash()
    assert "<Dawn ||Patrol>" in g.texts() and "8 coalition spots" in g.texts()
