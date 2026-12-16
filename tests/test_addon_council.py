"""Gargoyle Council (addon/Gargoyle_Council), in the stand-in game of tests/test_addon.py: a raid of
several players, each with their own game, whose addons talk through the game's hidden addon
messages (carried here by `Raid`). The host starts a council for a boss's loot, raiders answer,
the council votes, the host gives the item (announced, handed over, kept in everyone's history and
saved for the website), ties are settled with the players' own /roll, late joiners catch up, and
nobody is believed beyond what they may do."""
import pytest

pytest.importorskip("lupa")
from test_addon import ITEMS, JOURNAL_API, NOW, PROJECT, Game, sync_lua  # noqa: E402

FOLDER = PROJECT / "addon" / "Gargoyle_Council"

# The raid: (first name, surname, class, rank (2 leader, 1 assistant, 0), master looter).
PLAYERS = [("Zed", "Zombie", "WARLOCK", 2, True), ("Camel", "Hump", "SHAMAN", 1, False),
           ("Anna", "Archer", "HUNTER", 0, False), ("Bob", "Builder", "WARRIOR", 0, False)]

# What Gargoyle Council uses of the game, as WoW Forever's UI code has it (Gethe/wow-ui-source,
# branch forever): the raid roster, the loot method and loot window, addon messages, raid chat.
COUNCIL_GAME = r"""
fake.raid, fake.me, fake.sent, fake.chat, fake.given = {}, 1, {}, {}, {}
fake.loot, fake.closeBy = {}, {}
local function member(unit)
  if unit == "player" then return fake.raid[fake.me] end
  local i = tonumber((unit or ""):match("^raid(%d+)$"))
  return i and fake.raid[i]
end
UnitName = function(unit) local m = member(unit); if m then return m[1], m[2] end end
UnitClass = function(unit) local m = member(unit); if m then return m[3], m[3], 1 end end
UnitExists = function(unit) return member(unit) ~= nil end
UnitIsUnit = function(a, b) return member(a) ~= nil and member(a) == member(b) end
UnitIsGroupLeader = function(unit) local m = member(unit); return m ~= nil and m[4] == 2 end
IsInRaid = function() return #fake.raid > 1 end
IsInGroup = function() return #fake.raid > 1 end
GetNumGroupMembers = function() return #fake.raid end
GetRaidRosterInfo = function(i)
  local m = fake.raid[i]
  if m then return m[1] .. "-" .. m[2], m[4], 1, 60, m[3], m[3], "Molten Core", true, false, "NONE", m[5] end
end
Enum.LootMethod = { Masterlooter = 2 }
Enum.SendAddonMessageResult = { Success = 0, AddonMessageThrottle = 3 }
C_PartyInfo = { GetLootMethod = function() return 2, nil, 1 end }
fake.throttle = 0
C_ChatInfo = {
  RegisterAddonMessagePrefix = function(prefix) fake.prefix = prefix; return true end,
  SendAddonMessage = function(prefix, text, where, to)
    assert(#prefix + #text <= 255, "an addon message is at most 255 bytes")
    if fake.throttle > 0 then fake.throttle = fake.throttle - 1; return fake.throttleCode or 3 end
    table.insert(fake.sent, { prefix = prefix, text = text, where = where, to = to })
    return 0
  end,
}
SendChatMessage = function(text, where) table.insert(fake.chat, where .. ": " .. text) end
-- The loot window: fake.loot = { { item id, quality } }.
GetNumLootItems = function() return #fake.loot end
GetLootSlotLink = function(slot) local l = fake.loot[slot]; return l and ("|cffa335ee|Hitem:" .. l[1] .. "::::::::60:::::|h[x]|h|r") end
GetLootSlotInfo = function(slot) local l = fake.loot[slot]; if l then return 1, "x", 1, nil, l[2], false end end
GetLootThreshold = function() return 2 end
GetMasterLootCandidate = function(slot, i) local m = fake.raid[i]; if m and fake.closeBy[i] ~= false then return m[1] .. " " .. m[2] end end
GiveMasterLoot = function(slot, i) table.insert(fake.given, { slot = slot, to = fake.raid[i][1] }) end
function fake.openLoot(...) fake.loot = { ... }; fake.fire("LOOT_OPENED", false) end
-- What kind of item it is (C_Item.GetItemInfoInstant's class and subclass ids): Rockslicer is a
-- two-handed axe, the Blackened Defias Armor leather, the Belt of Arugal plate.
fake.kinds = { [872] = { 2, 1 }, [10399] = { 4, 2 }, [6392] = { 4, 4 } }
C_Item.GetItemInfoInstant = function(id)
  local k = fake.kinds[id] or {}
  return id, "Armor", "Cloth", (fake.items[id] or {}).equip or "INVTYPE_CHEST", 1, k[1], k[2]
end
-- Raid chat closed to addons (a boss fight in this client): fake.chatLocked.
C_ChatInfo.InChatMessagingLockdown = function() return fake.chatLocked == true end
function fake.whisper(text, from) fake.fire("CHAT_MSG_WHISPER", text, from, "", "", from, "", 0, 0, "", 0, 1, "guid", 0) end
"""


def lua_list(rows):
    return "{" + ",".join("{" + ",".join(f'"{v}"' if isinstance(v, str) else str(v).lower() for v in row) + "}"
                          for row in rows) + "}"


def player(index, players=PLAYERS, api=JOURNAL_API, saved=None, before=""):
    """The game of the raid's index-th player (1: the first)."""
    setup = f"{COUNCIL_GAME}\n{ITEMS}\nfake.raid = {lua_list(players)}\nfake.me = {index}\n{before}"
    game = Game(sync_lua(api, {}) if api else None, saved, before=setup, dungeons=False,
                extra=[(FOLDER, "Gargoyle_Council", {})])
    game.council = game.lua.globals().Gargoyle.Council
    return game


def key(name):
    return name.lower().replace(" ", "").replace("-", "")


class Raid:
    """Several players' games, and the game's addon messages between them."""

    def __init__(self, count=4, players=PLAYERS, **kwargs):
        self.players = players[:count]
        self.games = [player(i + 1, self.players, **kwargs) for i in range(count)]
        self.log = []
        self.carry()

    def carry(self):
        """Delivers every message sent (and those that waited their turn) until all is quiet."""
        for _ in range(200):
            moved = False
            for i, game in enumerate(self.games):
                sent = list(game.fake.sent.values())
                game.lua.execute("fake.sent = {}")
                name = "-".join(self.players[i][:2])
                for m in sent:
                    moved = True
                    self.log.append((self.players[i][0], m.where, m.text))
                    for j, other in enumerate(self.games):
                        to_them = m.where == "RAID" or (m.where == "WHISPER" and key(m.to) == key("".join(self.players[j][:2])))
                        if j != i and to_them:
                            other.fake.fire("CHAT_MSG_ADDON", m.prefix, m.text, m.where, name, "", 0, 0)
                if len(game.fake.timers):
                    moved = True
                    game.fake.runTimers()
            if not moved:
                return
        raise AssertionError("the addons never stopped talking")

    def __getitem__(self, i):
        return self.games[i]


def candidates(game, idx=1):
    return [dict(c.items()) for c in game.council.Candidates(idx).values()]


def started(count=4, items=((872, 4), (10399, 4)), **kwargs):
    """A raid whose leader (Zed, the master looter) has started a council for a boss's loot."""
    raid = Raid(count, **kwargs)
    host = raid[0]
    host.council.AddMember("Camel Hump")
    host.lua.execute("fake.openLoot(%s)" % ",".join("{%d,%d}" % i for i in items))
    assert host.council.Start() is None
    raid.carry()
    return raid


def test_the_host_starts_a_council_for_the_loot_and_everyone_is_asked():
    raid = Raid()
    host, camel, anna = raid[0], raid[1], raid[2]
    assert host.fake.prefix == "GargCouncil"
    assert host.council.Start() == "Open a boss's loot first, or add an item: /gargoyle council add, then Shift-click the item."
    # The loot: the epic and the rare are for the council, the green isn't. Nothing starts by itself.
    host.lua.execute("fake.openLoot({872, 4}, {5187, 2}, {10399, 3})")
    assert "2 items for the council" in host.printed() and host.council.Session() is None
    assert list(host.council.Pending().values()) == [872, 10399]
    assert anna.council.Start() == "Only the master looter, the raid leader or an assistant can start a council."
    host.council.AddMember("Camel Hump")
    assert host.council.Start() is None
    raid.carry()
    for game in raid.games:
        s = game.council.Session()
        assert s.hostName == "Zed Zombie" and [s["items"][1].id, s["items"][2].id] == [872, 10399]
        assert game.council.OnCouncil() == (game in (host, camel))
    # Raiders are told, and get the Answers window (the host opens it with a button).
    assert "Zed Zombie started a loot council" in anna.printed()
    assert "Loot council (Zed Zombie): what would you like?" in anna.texts() and "Rockslicer" in anna.texts()
    assert "what would you like?" not in host.texts()
    assert host.council.Start() == "End the council that's running first."
    assert camel.council.Start() == "A council is already running."


def test_answers_carry_what_you_wear_and_your_upgrade_and_the_latest_counts():
    raid = started(before='fake.char.gear = { [5] = "|Hitem:2041::|h[Tunic of Westfall]|h" }')
    host, camel, anna, bob = raid.games
    assert anna.council.Reply(1, "m", "my last piece; really") is None
    assert bob.council.Reply(1, "p", "") is None
    assert bob.council.Reply(2, "o", "") is None
    assert anna.council.Reply(1, "x", "") == "Pick an answer."
    raid.carry()
    for game in (host, camel):
        got = candidates(game)
        assert [(c["name"], c["code"]) for c in got] == [("Anna Archer", "m"), ("Bob Builder", "p")]
        assert got[0]["gain"] == 3.1 and got[0]["note"] == "my last piece  really" and got[0]["class"] == "HUNTER"
        assert list(got[0]["eq"].values()) == [2041]  # (the chest she wears)
    # A changed mind: the latest answer counts.
    anna.council.Reply(1, "u", "")
    raid.carry()
    assert [(c["name"], c["code"]) for c in candidates(host)] == [("Anna Archer", "u"), ("Bob Builder", "p")]
    assert anna.council.MyReply(1).code == "u" and "your answer: Minor upgrade" in anna.texts()
    # Who hasn't answered: the host sees who has the addon.
    assert sorted(w.name for w in host.council.Unanswered(1).values()) == ["Camel Hump", "Zed Zombie"]
    assert all(w.addon for w in host.council.Unanswered(1).values())


def test_only_the_council_sees_the_answers_unless_the_host_opens_it():
    raid = started()
    host, camel, anna, bob = raid.games
    bob.council.Reply(1, "m", "secret wish")
    raid.carry()
    assert camel.council.CanWatch() and not anna.council.CanWatch()
    anna.slash("council")
    text = anna.texts()
    assert "Only the council sees the answers and votes." in text and "Bob Builder" not in text and "secret wish" not in text
    camel.slash("council")
    assert "Bob Builder" in camel.texts() and "You're on the council: pick a player and vote." in camel.texts()
    host.council.SetOpen(True)
    raid.carry()
    assert anna.council.CanWatch()
    anna.council.Refresh(anna.council)
    assert "Bob Builder" in anna.texts() and "Everyone may watch." in anna.texts()


def test_the_council_votes_and_only_the_council():
    raid = started()
    host, camel, anna, bob = raid.games
    anna.council.Reply(1, "m", "")
    bob.council.Reply(1, "m", "")
    raid.carry()
    assert anna.council.Vote(1, "Anna Archer") == "Only the council votes."
    assert camel.council.Vote(1, "Anna Archer") is None and host.council.Vote(1, "Bob Builder") is None
    raid.carry()
    assert {c["name"]: c["votes"] for c in candidates(host)} == {"Anna Archer": 1, "Bob Builder": 1}
    # One vote each: it moves, and can be taken back.
    camel.council.Vote(1, "Bob Builder")
    raid.carry()
    assert {c["name"]: c["votes"] for c in candidates(camel)} == {"Anna Archer": 0, "Bob Builder": 2}
    assert [c["mine"] for c in candidates(camel)] == [False, True]
    camel.council.Vote(1, None)
    raid.carry()
    assert {c["name"]: c["votes"] for c in candidates(host)} == {"Anna Archer": 0, "Bob Builder": 1}
    # A raider's addon made to send a vote anyway isn't counted.
    anna.fake.fire  # (her own addon refuses; this is what a changed one would send)
    sid = host.council.Session().id
    for game in (host, camel):
        game.fake.fire("CHAT_MSG_ADDON", "GargCouncil", f"1V;{sid};1;Anna Archer", "RAID", "Anna-Archer", "", 0, 0)
    assert {c["name"]: c["votes"] for c in candidates(host)} == {"Anna Archer": 0, "Bob Builder": 1}


def test_the_host_gives_the_item_and_it_is_announced_handed_over_and_remembered():
    raid = started()
    host, camel, anna, bob = raid.games
    anna.council.Reply(1, "o", "")
    raid.carry()
    assert camel.council.Award(1, "Anna Archer") == "Only the council's host gives items."
    assert host.council.Award(1, "Nobody Here") == "That player isn't here."
    assert host.council.Award(1, "Anna Archer") is None
    raid.carry()
    # In raid chat, in the master looter's hands, and in every raider's history.
    assert list(host.fake.chat.values())[-1] == "RAID: link goes to Anna Archer (Off spec)."
    assert [(g.slot, g.to) for g in host.fake.given.values()] == [(1, "Anna")]
    assert "handed to Anna Archer" in host.printed()
    for game in raid.games:
        award = game.council.Session()["items"][1].award
        assert (award.name, award.why) == ("Anna Archer", "o")
        assert [(h.item, h.name, h.why) for h in game.council.History().values()] == [(872, "Anna Archer", "o")]
        assert game.council.Won(key("Anna Archer")) == 1
    assert host.council.Award(1, "Anna Archer") == "That item was given already. Take it back first."
    assert anna.council.Reply(1, "m", "") == "That item was given already."
    # For the website: the host's awards wait for the app (the guild the host is an officer of).
    assert len(camel.db.lootAwards) == 0 and len(host.db.lootAwards) == 0  # (not an officer of any guild)
    # Taken back: gone from everyone's history, and it can be given again.
    host.council.TakeBack(1)
    raid.carry()
    assert all(game.council.Session()["items"][1].award is None and len(game.council.History()) == 0 for game in raid.games)
    # Disenchanting has no winner, and doesn't count as an item won.
    assert host.council.Award(2, None, "d") is None
    raid.carry()
    assert anna.council.Session()["items"][2].award.why == "d" and "RAID: link: Disenchant." in list(host.fake.chat.values())


OFFICER_API = {**JOURNAL_API, "guilds": [{**JOURNAL_API["guilds"][0], "officer": True, "raids": [
    {"id": 7, "title": "Molten Core", "start": NOW - 3600, "size": 40, "notes": "", "signups": []}]}]}


def test_awards_wait_for_the_app_and_leave_once_the_website_has_them():
    raid = started(api=OFFICER_API)
    host, anna = raid[0], raid[2]
    anna.council.Reply(1, "m", "")
    raid.carry()
    host.lua.execute("fake.closeBy[3] = false")  # (Anna is too far from the corpse)
    assert host.council.Award(1, "Anna Archer") is None
    raid.carry()
    assert len(host.fake.given) == 0 and "hand it over from the loot window, or trade it" in host.printed()
    waiting = [dict(a.items()) for a in host.db.lootAwards.values()]
    assert len(waiting) == 1 and len(anna.db.lootAwards) == 0
    a = waiting[0]
    assert (a["guild"], a["raid"], a["character"], a["item"], a["item_name"], a["note"]) == (5, 7, "Anna Archer", 872, "Rockslicer", "Main spec")
    # (the app's reader takes it as it is)
    from sync_file import loot_awards
    saved = {"GargoyleDB": {"lootAwards": [a]}}
    assert loot_awards(saved) == [{"id": a["id"], "guild": 5, "raid": 7, "character": "Anna Archer", "item": 872,
                                   "item_name": "Rockslicer", "note": "Main spec", "at": NOW}]
    # Taken back before it was sent: nothing to send.
    host.council.TakeBack(1)
    assert len(host.db.lootAwards) == 0
    # After a sync that saved it, it's let go.
    done = player(1, api=OFFICER_API, saved='GargoyleDB = { lootAwards = { { id = "l1-0001", guild = 5, character = "Anna Archer", '
                  'item = 872, item_name = "Rockslicer", at = 1 }, { id = "l1-0002", guild = 5, character = "Bob", item = 1, at = 1 } } }',
                  before='GargoyleSync.done = { ["l1-0001"] = "saved" }')
    assert [a.id for a in done.db.lootAwards.values()] == ["l1-0002"]


def test_a_tie_is_settled_with_the_players_own_rolls():
    raid = started()
    host, camel, anna, bob = raid.games
    anna.council.Reply(1, "m", "")
    bob.council.Reply(1, "m", "")
    raid.carry()
    for game in raid.games:  # (a roll before the host asks is nobody's business)
        game.fake.fire("CHAT_MSG_SYSTEM", "Anna Archer rolls 99 (1-100)")
    host.council.AskRolls(1)
    raid.carry()
    assert "RAID: Roll for link (type /roll) if you were asked to." in list(host.fake.chat.values())
    for game in raid.games:
        game.fake.fire("CHAT_MSG_SYSTEM", "Anna Archer rolls 57 (1-100)")
        game.fake.fire("CHAT_MSG_SYSTEM", "Anna Archer rolls 100 (1-100)")  # (a second try doesn't count)
        game.fake.fire("CHAT_MSG_SYSTEM", "Bob Builder rolls 1000 (1-1000)")  # (nor a roll that isn't 1-100)
        game.fake.fire("CHAT_MSG_SYSTEM", "Camel Hump rolls 88 (1-100)")  # (nor one from someone who didn't ask for it)
    assert {c["name"]: c.get("roll") for c in candidates(camel)} == {"Anna Archer": 57, "Bob Builder": None}


def test_the_host_answers_for_a_raider_without_the_addon():
    raid = started(3)  # (Bob isn't running the addon: he's in the raid, his game isn't here)
    for game in raid.games:
        game.lua.execute("fake.raid = %s" % lua_list(PLAYERS))
    host, camel = raid[0], raid[1]
    waiting = {w.name: w.addon for w in host.council.Unanswered(1).values()}
    assert waiting["Bob Builder"] is False and waiting["Anna Archer"] is True
    host.council.ReplyFor(1, "Bob Builder", "m")
    raid.carry()
    got = candidates(camel)
    assert [(c["name"], c["code"], c["manual"]) for c in got] == [("Bob Builder", "m", True)]
    host.council.ReplyFor(1, "Bob Builder", None)
    raid.carry()
    assert candidates(camel) == []


def test_someone_who_joins_late_or_reloads_catches_up():
    raid = started(3)
    host, camel, anna = raid.games
    anna.council.Reply(1, "m", "please")
    camel.council.Vote(1, "Anna Archer")
    raid.carry()
    host.council.Award(2, None, "b")
    raid.carry()
    # Bob logs in: his addon asks, and the host tells him everything, in whispers.
    for game in raid.games:
        game.lua.execute("fake.raid = %s" % lua_list(PLAYERS))
    bob = player(4)
    raid.games.append(bob)
    raid.players = PLAYERS
    raid.carry()
    s = bob.council.Session()
    assert s is not None and s.hostName == "Zed Zombie" and s["items"][2].award.why == "b" and s.council[key("Camel Hump")]
    assert any(where == "WHISPER" for _, where, _ in raid.log)
    host.council.SetOpen(True)
    raid.carry()
    got = candidates(bob)
    assert [(c["name"], c["code"], c["note"], c["votes"]) for c in got] == [("Anna Archer", "m", "please", 1)]
    # The host reloads: the council is still theirs.
    saved = host.lua.eval("GargoyleDB.council.session.id")
    assert saved == s.id


def test_a_council_survives_the_hosts_reload_and_ends_for_everyone():
    raid = started()
    host, anna = raid[0], raid[2]
    sid = host.council.Session().id
    again = player(1, saved='GargoyleDB = { council = { members = { "Camel Hump" }, session = { id = "%s", host = "zedzombie", '
                   'hostName = "Zed Zombie", started = %d, council = { camelhump = "Camel Hump" }, '
                   'items = { { idx = 1, id = 872 }, { idx = 2, id = 10399 } } } } }' % (sid, NOW - 60))
    assert again.council.IsHost() and again.council.Session()["items"][2].id == 10399
    raid.games[0] = again
    anna.council.Reply(2, "m", "")
    raid.carry()
    assert [c["name"] for c in candidates(again, 2)] == ["Anna Archer"]
    again.council.End()
    raid.carry()
    assert all(game.council.Session() is None for game in raid.games)
    # An old one isn't brought back.
    old = player(1, saved='GargoyleDB = { council = { session = { id = "a", host = "zedzombie", hostName = "Zed Zombie", '
                 'started = %d, council = {}, items = {} } } }' % (NOW - 5 * 3600))
    assert old.council.Session() is None


def test_nobody_is_believed_beyond_what_they_may_do():
    raid = started()
    host, camel, anna, bob = raid.games
    sid = host.council.Session().id

    def forged(text, sender="Anna-Archer", where="RAID"):
        for game in raid.games:
            if key(sender) != key("".join(PLAYERS[raid.games.index(game)][:2])):
                game.fake.fire("CHAT_MSG_ADDON", "GargCouncil", text, where, sender, "", 0, 0)

    bob.council.Reply(1, "m", "")
    raid.carry()
    forged(f"1A;{sid};1;Anna Archer;m;{NOW}")  # a raider "gives" herself the item
    forged(f"1E;{sid}")  # ... ends the council
    forged(f"1P;{sid};1;Bob Builder;p;;;;0;1;")  # ... changes Bob's answer
    forged(f"1C;{sid};1;Anna Archer")  # ... puts herself on the council
    forged("1S;ffff;1;")  # ... starts her own (she may not)
    forged("1S;eeee;1;", sender="Camel-Hump")  # an assistant's, while this one runs: one at a time
    forged(f"1R;{sid};1;m;;;;0;hi", sender="Stranger-Danger")  # someone who isn't in the raid
    forged(f"1R;{sid};1;m;;;;0;hi", where="GUILD")  # the wrong place
    forged(f"2R;{sid};1;m;;;;0;hi")  # another version's message
    forged(f"1R;{sid};99;m;;;;0;hi")  # no such item
    forged(f"1R;{sid};1;z;;;;0;hi")  # no such answer
    for game in (host, camel, bob):
        s = game.council.Session()
        assert s is not None and s.id == sid and s["items"][1].award is None and not game.council.OnCouncil(key("Anna Archer"))
        assert [(c["name"], c["code"]) for c in candidates(game)] == [("Bob Builder", "m")]
    # Other players' text is shown, never run: colour and link codes come out plain.
    forged(f"1R;{sid};1;m;;;;0;|cffff0000red|r |Hitem:1|h[x]|h")
    host.slash("council")
    host.lua.execute("for _, w in ipairs(fake.widgets) do if w.kind == 'Button' and w.cand and w.cand.name == 'Anna Archer' and w:IsVisible() then w:Click() end end")
    assert "||cffff0000red||r" in host.texts()
    # A flood from one player is dropped after a while (the rest of the raid still gets through).
    for i in range(61):
        forged(f"1R;{sid};1;{'mo'[i % 2]};;;;0;")
    assert {c["name"]: c["code"] for c in candidates(host)}["Anna Archer"] == "o"  # (the last one, an "m", never arrived)
    bob.council.Reply(1, "p", "")
    raid.carry()
    assert {c["name"]: c["code"] for c in candidates(host)}["Bob Builder"] == "p"


def test_messages_wait_their_turn_when_the_game_says_slow_down():
    raid = Raid(2)
    host = raid[0]
    host.lua.execute("fake.openLoot(%s)" % ",".join("{%d,4}" % (1000 + i) for i in range(14)))
    host.lua.execute("fake.throttle = 2")
    assert host.council.Start() is None
    assert len(host.fake.timers) == 1  # (it tries again in a second)
    raid.carry()
    assert len([i for i in raid[1].council.Session()["items"].values()]) == 14


def test_the_tab_shows_the_hosts_buttons_and_gives_on_the_second_press():
    raid = started()
    host, camel, anna, bob = raid.games
    anna.council.Reply(1, "m", "bis")
    raid.carry()
    host.slash("council")
    text = host.texts()
    assert "You're running this council. 2 of 2 items still to give." in text and "Council: you, Camel Hump" in text
    assert "Rockslicer" in text and "1 wants it" in text and "Anna Archer" in text and "+3.1%" in text
    assert "Waiting for 3 answers." in text
    host.lua.execute("for _, w in ipairs(fake.widgets) do if w.kind == 'Button' and w.cand and w:IsVisible() then w:Click() end end")
    assert 'Anna Archer: "bis"' in host.texts()
    host.click("Give item")
    assert host.council.Session()["items"][1].award is None  # (the first press asks)
    host.click("Really give it?")
    raid.carry()
    assert host.council.Session()["items"][1].award.name == "Anna Archer" and "Given to Anna Archer (Main spec)." in host.texts()
    host.click("Take it back")
    raid.carry()
    assert host.council.Session()["items"][1].award is None
    # A raider's Answers window: one row per item, an answer by button.
    anna.lua.execute("""for _, w in ipairs(fake.widgets) do
      if w.kind == 'Button' and w.text == 'Pass' and w:IsVisible() and w.parent.idx == 2 then w:Click() end end""")
    raid.carry()
    assert anna.council.MyReply(2).code == "p" and [c["code"] for c in candidates(host, 2)] == ["p"]


def test_the_answers_window_waits_for_combat_to_end():
    raid = Raid(3)
    host, anna = raid[0], raid[2]
    anna.lua.execute("fake.combat = true")
    host.lua.execute("fake.openLoot({872, 4})")
    host.council.Start()
    raid.carry()
    assert "what would you like?" not in anna.texts()
    anna.lua.execute("fake.combat = false")
    anna.fake.fire("PLAYER_REGEN_ENABLED")
    assert "what would you like?" in anna.texts()


def test_alone_you_can_try_a_council_out():
    game = player(1, players=PLAYERS[:1])
    game.slash("council add |Hitem:872::|h[Rockslicer]|h")
    assert "1 item waiting for the council." in game.printed()
    assert game.council.Start() is None and game.council.IsHost()
    assert game.council.Reply(1, "m", "") is None
    assert [c["name"] for c in candidates(game)] == ["Zed Zombie"] and len(game.fake.sent) == 0


def test_turned_off_it_hears_nothing():
    raid = started()
    anna = raid[2]
    anna.ns.SetEnabled("council", False)
    assert anna.council.Session() is None
    raid[0].council.End()
    raid[0].lua.execute("fake.openLoot({872, 4})")
    raid[0].council.Start()
    raid.carry()
    assert anna.council.Session() is None and raid[1].council.Session() is not None


# ---- Answers whispered to the host, "can't use", raid chat in this client ----

def without_bob():
    """A started council for two items; Bob is in the raid without the addon (his game isn't here)."""
    raid = started(3)
    for game in raid.games:
        game.lua.execute("fake.raid = %s" % lua_list(PLAYERS))
    return raid


def answers(game, idx=1):
    return {c["name"]: (c["code"], c["note"], c.get("whisper")) for c in candidates(game, idx)}


def test_the_start_is_announced_with_the_items_numbers_and_how_to_whisper():
    raid = started()
    chat = list(raid[0].fake.chat.values())
    assert chat == ["RAID: Loot council for 2 items. No Gargoyle Council? Whisper me the item's number and ms, os, minor or pass, like: 2 ms",
                    "RAID: 1: link  2: link"]
    one = started(items=((872, 4),))
    assert list(one[0].fake.chat.values()) == [
        "RAID: Loot council for link. No Gargoyle Council? Whisper me ms, os, minor or pass (and a short note if you like)."]
    # Announcing off: nothing in raid chat (whispers are still read).
    quiet = Raid()
    quiet[0].council.SetAnnounce(False)
    quiet[0].lua.execute("fake.openLoot({872, 4})")
    assert quiet[0].council.Start() is None and len(quiet[0].fake.chat) == 0


def test_raiders_without_the_addon_whisper_the_host_their_answers():
    raid = without_bob()
    host, camel, anna = raid.games
    host.fake.whisper("!2 ms my last piece", "Bob-Builder")
    raid.carry()
    for game in (host, camel):  # (it counts like any answer, for the whole council)
        assert answers(game, 2) == {"Bob Builder": ("m", "my last piece", True)}
    assert [w.name for w in host.council.Unanswered(2).values()].count("Bob Builder") == 0
    host.fake.whisper("2: off spec, if nobody needs it", "Bob Builder")
    host.fake.whisper("1 MINOR upgrade", "Bob")  # (first name only: one Bob in the raid)
    raid.carry()
    assert answers(camel, 2)["Bob Builder"] == ("o", "if nobody needs it", True)
    assert answers(camel, 1)["Bob Builder"] == ("u", "", True)
    # The panel says how it came.
    host.slash("council")
    assert "by whisper" in host.texts() and "1. Rockslicer" in host.texts()
    # The latest answer counts, whichever way it came.
    anna.council.Reply(1, "m", "")
    raid.carry()
    host.fake.whisper("1 pass", "Anna-Archer")
    raid.carry()
    assert answers(camel, 1)["Anna Archer"] == ("p", "", True)
    anna.council.Reply(1, "o", "")
    raid.carry()
    assert answers(camel, 1)["Anna Archer"] == ("o", "", False)


def test_whispers_that_are_not_answers_are_left_alone():
    raid = without_bob()
    host, camel = raid[0], raid[1]
    before = host.printed()
    for text, sender in [("hey, msg me later", "Bob-Builder"), ("passed the flask?", "Bob-Builder"), ("2", "Bob-Builder"),
                         ("", "Bob-Builder"), ("1 ms", "Stranger-Danger"), ("1 ms", "Zed-Zombie")]:
        host.fake.whisper(text, sender)
    camel.fake.whisper("1 ms", "Bob-Builder")  # (only the host's addon reads them)
    raid.carry()
    assert candidates(host) == [] and candidates(camel) == [] and host.printed() == before
    # Looks like an answer, but which item? The host is told (nothing is whispered back).
    host.fake.whisper("ms", "Bob-Builder")
    host.fake.whisper("7 ms", "Bob-Builder")
    host.fake.whisper("0 os", "Bob-Builder")
    assert "several items are up: they need to whisper the item's number too (like: 2 ms)" in host.printed()
    assert "answer for item 7, but there's no such item" in host.printed()
    assert "answer for item 0" in host.printed()
    assert len(host.fake.sent) == 0 and len(host.fake.chat) == 2  # (only the start's lines)
    # One item left: the number may be left out.
    host.council.Award(1, None, "d")
    raid.carry()
    host.fake.whisper("ms", "Bob-Builder")
    host.fake.whisper("1 ms", "Bob-Builder")
    raid.carry()
    assert answers(camel, 2) == {"Bob Builder": ("m", "", True)} and candidates(camel, 1) == []
    assert "answer for item 1, but it was given already" in host.printed()
    # After the council: nothing.
    host.council.End()
    raid.carry()
    host.fake.whisper("2 pass", "Bob-Builder")
    assert host.council.Session() is None and len(host.fake.sent) == 0


def test_a_flood_of_whispers_sends_little():
    raid = without_bob()
    host = raid[0]
    for _ in range(5):
        host.fake.whisper("1 ms", "Bob-Builder")  # (the same again: nothing new to send)
    raid.carry()
    passed_on = [t for who, _, t in raid.log if who == "Zed" and t.startswith("1P;")]
    assert len(passed_on) == 1
    for i in range(20):
        host.fake.whisper("1 " + ("os" if i % 2 else "pass"), "Bob-Builder")
    raid.carry()
    passed_on = [t for who, _, t in raid.log if who == "Zed" and t.startswith("1P;")]
    assert len(passed_on) == 6  # (ten whispers in half a minute are read; the rest are just whispers)
    # Half a minute later they're read again.
    host.lua.execute("fake.now = fake.now + 31")
    host.fake.whisper("1 ms", "Bob-Builder")
    raid.carry()
    assert len([t for who, _, t in raid.log if who == "Zed" and t.startswith("1P;")]) == 7


def test_whispers_hidden_by_the_game_in_a_boss_fight_are_skipped_and_the_host_told_once():
    raid = without_bob()
    host, camel = raid[0], raid[1]
    # (a secret value: anything done with it but passing it on is an error)
    host.lua.execute("""
      local boom = function() fake.touched = true; error("touched a secret value") end
      fake.secret = setmetatable({}, { __index = boom, __len = boom, __concat = boom, __eq = boom, __lt = boom, __le = boom, __call = boom })
      issecretvalue = function(v) return v == fake.secret end
    """)
    host.lua.execute('fake.fire("CHAT_MSG_WHISPER", fake.secret, fake.secret)')
    host.lua.execute('fake.fire("CHAT_MSG_WHISPER", "1 ms", fake.secret)')
    host.lua.execute('fake.fire("CHAT_MSG_WHISPER", fake.secret, "Bob-Builder")')
    assert host.printed().count("can't be read during a boss fight") == 1 and host.fake.touched is None
    raid.carry()
    assert candidates(camel) == []
    # Afterwards they're read again.
    host.lua.execute("issecretvalue = function() return false end")
    host.fake.whisper("1 ms", "Bob-Builder")
    raid.carry()
    assert answers(camel) == {"Bob Builder": ("m", "", True)}


def test_answers_from_classes_that_cannot_use_the_item_are_marked_not_moved():
    can = Raid(1)[0].council.CanUse
    assert can(872, "WARLOCK") is False and can(872, "SHAMAN") is True and can(872, "HUNTER") is True
    assert can(10399, "MAGE") is False and can(10399, "DRUID") is True and can(6392, "HUNTER") is False
    assert can(5187, "WARLOCK") is None and can(872, "DEATHKNIGHT") is None and can(872, None) is None  # (not known: no mark)
    raid = without_bob()
    host, camel, anna = raid.games
    host.council.Reply(1, "m", "")  # (Zed, a warlock, and Rockslicer, a two-handed axe)
    anna.council.Reply(1, "o", "")
    host.fake.whisper("1 pass", "Bob-Builder")
    raid.carry()
    got = candidates(camel)
    assert [(c["name"], c["cantUse"]) for c in got] == [("Zed Zombie", True), ("Anna Archer", False), ("Bob Builder", False)]
    camel.slash("council")
    assert "Main |cff999999can't use|r" in camel.texts()
    # The item's kind isn't known (or the game won't say): nobody is marked.
    camel.lua.execute("C_Item.GetItemInfoInstant = function() error('not now') end")
    assert not any(c["cantUse"] for c in candidates(camel))


def test_the_answers_window_says_when_your_class_cannot_use_an_item():
    mage = [PLAYERS[0], PLAYERS[1], ("Anna", "Archer", "MAGE", 0, False)]
    raid = started(3, players=mage)
    anna = raid[2]
    text = anna.texts()
    assert text.count("(you can't use it)") == 2  # (an axe and leather)
    # ... and every button still works.
    anna.lua.execute("""for _, w in ipairs(fake.widgets) do
      if w.kind == 'Button' and w.text == 'Main' and w:IsVisible() and w.parent.idx == 1 then w:Click() end end""")
    raid.carry()
    assert anna.council.MyReply(1).code == "m"


def test_raid_chat_goes_through_c_chatinfo_and_waits_out_a_boss_fight():
    modern = 'SendChatMessage = nil; C_ChatInfo.SendChatMessage = function(text, where) table.insert(fake.chat, "C " .. where .. ": " .. text) end'
    raid = started(before=modern)
    host, anna = raid[0], raid[2]
    assert list(host.fake.chat.values())[0].startswith("C RAID: Loot council for 2 items.")
    anna.council.Reply(1, "m", "")
    raid.carry()
    host.lua.execute("fake.chatLocked = true")
    host.council.AskRolls(1)
    assert host.council.Award(2, None, "b") is None
    raid.carry()
    assert len(host.fake.chat) == 2  # (nothing more in raid chat)
    assert host.printed().count("raid chat is closed to addons during a boss fight") == 1
    assert anna.council.Session()["items"][2].award.why == "b"  # (the council itself goes on)
    # Neither way to send: nothing breaks.
    host.lua.execute("fake.chatLocked = false; C_ChatInfo.SendChatMessage = nil")
    host.council.TakeBack(2)
    assert host.council.Award(2, None, "d") is None


def test_messages_also_wait_when_the_channel_is_busy_or_closed_for_a_boss_fight():
    for code in (8, 11):
        raid = Raid(2)
        host = raid[0]
        host.lua.execute("fake.throttleCode = %d; fake.throttle = 3" % code)
        host.lua.execute("fake.openLoot({872, 4}, {10399, 4})")
        assert host.council.Start() is None
        raid.carry()
        assert len(raid[1].council.Session()["items"]) == 2


def test_a_new_council_after_a_host_left_without_ending_theirs_is_a_fresh_start():
    raid = started()
    host, camel, anna, bob = raid.games
    anna.type_in(0, "for my alt")
    # Zed leaves the raid with his council still running; Camel, an assistant, starts the next one.
    for game in (camel, anna, bob):
        game.lua.execute("table.remove(fake.raid, 1); fake.me = fake.me - 1")
    raid.games, raid.players = raid.games[1:], PLAYERS[1:]
    camel.lua.execute("fake.openLoot({6392, 4})")
    assert camel.council.Start() is None
    raid.carry()
    assert anna.council.Session().hostName == "Camel Hump"
    assert "Camel Hump started a loot council" in anna.printed()
    assert [w.text for w in anna.fake.widgets.values() if w.kind == "EditBox"] == [""]  # (the old note isn't sent again)
