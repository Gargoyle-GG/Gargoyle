"""Coalition guilds in game (the core's Raids tab), in the stand-in game of tests/test_addon.py: a
coalition guild's raid that's open to yours is listed and signed up for like your own, an officer
opens a new raid to the coalition and is told when one of them raids close to it, and notices
are read and posted. And the app's side of it (helper/sync_file.py)."""
import pytest

pytest.importorskip("lupa")
from test_addon import API, NOW, Game, sync_lua  # noqa: E402  (it puts the app's folder on the path)
import sync_file  # noqa: E402

GUILD = API["guilds"][0]
COALITION_API = {**API, "guilds": [{
    **GUILD, "officer": True,
    "coalition": [{"id": 9, "name": "Dawn Patrol"}],
    "notices": [{"id": 4, "guild": "Dawn Patrol", "author": "Thrall", "text": "Onyxia on Sunday: |cffff0000all|r welcome", "at": NOW - 7200},
                {"id": 3, "guild": "Knights of Forever", "author": "Jaina", "text": "Bring flasks", "at": NOW - 90000}],
    "busy": [{"guild": "Dawn Patrol", "start": NOW + 86400 + 3600, "size": 40, "title": None},
             {"guild": "Dawn Patrol", "start": NOW + 3 * 86400, "size": 20, "title": "Onyxia"}],
    "raids": GUILD["raids"] + [
        {"id": 50, "title": "Onyxia", "start": NOW + 3 * 86400, "size": 20, "notes": "", "host": {"id": 9, "name": "Dawn Patrol"},
         "signups": [{"name": "Thrallmage", "class": "mage", "role": "tank", "status": "accepted", "note": ""}]},
        {"id": 51, "title": "Our open raid", "start": NOW + 4 * 86400, "size": 40, "notes": "", "shared": True, "signups": []}],
}]}


def game(api=COALITION_API, saved=None):
    g = Game(sync_lua(api, {}), saved)
    g.slash()
    return g


def test_the_app_passes_coalition_guilds_on():
    table = sync_file.sync_table(COALITION_API, {})
    guild = table["guilds"][0]
    assert table["sends_coalition"] is True and table["sends_loot"] is True
    assert guild["coalition"] == [{"id": 9, "name": "Dawn Patrol"}] and len(guild["notices"]) == 2
    assert guild["busy"][0] == {"guild": "Dawn Patrol", "start": NOW + 86400 + 3600, "size": 40, "title": None}
    raids = {r["id"]: r for r in guild["raids"]}
    assert raids[50]["host"] == {"id": 9, "name": "Dawn Patrol"} and raids[51]["shared"] is True
    assert "host" not in raids[1] and "shared" not in raids[1]
    # Odd data is left out, not passed on.
    odd = {**COALITION_API, "guilds": [{**GUILD, "coalition": [{"id": "x", "name": "A"}, 5], "notices": [{"id": 1}], "busy": "no",
                                     "raids": [{**GUILD["raids"][0], "host": {"id": 9}}]}]}
    guild = sync_file.sync_table(odd, {})["guilds"][0]
    assert guild["coalition"] == [] and guild["notices"] == [] and guild["busy"] == [] and "host" not in guild["raids"][0]


def test_what_was_made_in_game_goes_to_the_website():
    saved = {"GargoyleDB": {
        "newRaids": [{"id": "r1-0001", "guild": 5, "title": "Open", "start": NOW + 100, "at": NOW, "shared": True},
                     {"id": "r1-0002", "guild": 5, "title": "Ours", "start": NOW + 100, "at": NOW}],
        "newNotices": [{"id": "n1-0001", "guild": 5, "text": "Hello coalition", "at": NOW}, {"id": "n1-0002", "guild": 5, "text": ""},
                       {"id": "bad id!", "guild": 5, "text": "x"}],
        "lootAwards": [{"id": "l1-0001", "guild": 5, "raid": 7, "character": "Anna Archer", "item": 872, "item_name": "Rockslicer",
                        "note": "Main spec", "at": NOW, "sid": "abc", "idx": 1},
                       {"id": "l1-0002", "guild": 5, "character": "", "item": 1, "at": NOW}],
    }}
    open_raid, ours = sync_file.new_raids(saved)
    assert open_raid["shared"] is True and "shared" not in ours
    assert sync_file.new_notices(saved) == [{"id": "n1-0001", "guild": 5, "text": "Hello coalition"}]
    assert sync_file.loot_awards(saved) == [{"id": "l1-0001", "guild": 5, "raid": 7, "character": "Anna Archer", "item": 872,
                                             "item_name": "Rockslicer", "note": "Main spec", "at": NOW}]
    assert sync_file.new_notices({}) == [] and sync_file.loot_awards({"GargoyleDB": {"lootAwards": "x"}}) == []


def test_a_coalition_guilds_open_raid_is_listed_and_signed_up_for_like_your_own():
    g = game()
    text = g.texts()
    assert "Dawn Patrol (coalition)" in text and "Onyxia" in text
    g.lua.execute("Gargoyle.modules.raids.Show(50)")
    assert "Thrallmage" in g.texts() and "Dawn Patrol (coalition)  ·  20 players" in g.texts()
    g.click("Coming")
    action = g.outbox()[0]
    assert action["raid"] == 50 and action["character"] == 11 and action["status"] == "accepted"
    # Your own raid that's open to them says so.
    g.lua.execute("Gargoyle.modules.raids.Show(51)")
    assert "open to the coalition" in g.texts()
    # With two of your guilds linked to the same coalition guild, its raid is still listed once.
    twice = {**COALITION_API, "guilds": COALITION_API["guilds"] + [{**COALITION_API["guilds"][0], "id": 6, "name": "Second"}]}
    raids = game(twice).lua.eval("Gargoyle.modules.raids.List()")
    assert [r.id for r in raids.values()].count(50) == 1


def test_an_officer_opens_a_new_raid_to_coalition_guilds_and_hears_of_clashes():
    g = game()
    raids = g.lua.eval("Gargoyle.modules.raids")
    assert raids.CanShare(5) and raids.Clash(5, NOW + 86400).guild == "Dawn Patrol"
    assert raids.Clash(5, NOW + 86400 + 5 * 3600) is None
    g.click("New raid")
    assert "Open to the coalition" in g.texts()
    # The form starts on tomorrow at 20:00 or so: move the coalition guild's raid next to whatever it shows.
    start = g.lua.eval("(function() for _, w in ipairs(fake.widgets) do if w.kind == 'FontString' and w.text:find('your time', 1, true) and w:IsVisible() then return w.text end end end)()")
    assert "Heads up" not in start
    problem, raid_id = raids.Make(5, "Shared run", NOW + 86400, 40, "", True)
    assert problem is None
    made = [dict(r.items()) for r in g.db.newRaids.values()]
    assert made[0]["shared"] is True and made[0]["title"] == "Shared run"
    _, plain_id = raids.Make(5, "Just us", NOW + 2 * 86400, 40, "", False)
    assert g.db.newRaids[2].shared is None
    # A guild without a coalition can't open one (an older app neither).
    alone = game(API | {"guilds": [{**GUILD, "officer": True}]})
    lonely = alone.lua.eval("Gargoyle.modules.raids")
    assert not lonely.CanShare(5)
    lonely.Make(5, "Shared?", NOW + 86400, 40, "", True)
    assert alone.db.newRaids[1].shared is None
    alone.click("New raid")
    assert "Open to the coalition" not in alone.texts() and "Join chat" not in alone.texts() and alone.fake.button("Coalition") is None


def test_the_form_warns_when_a_coalition_guild_raids_close_to_the_time_picked():
    g = game()
    g.click("New raid")
    g.lua.execute("""
      local raids = Gargoyle.modules.raids
      local guild = Gargoyle.sync.guilds[1]
      -- (whatever day and time the form shows: a coalition guild's raid an hour after it)
      for day = 0, 3 do for hour = 0, 23 do
        table.insert(guild.busy, { guild = "Dawn Patrol", start = time({ year = date("*t").year, month = date("*t").month,
                                   day = date("*t").day + day, hour = hour, min = 30, sec = 0 }), size = 40 })
      end end
      raids:Refresh()
    """)
    text = g.texts()
    assert "Heads up: Dawn Patrol raids" in text and "(a raid of their own)" in text


def test_notices_are_read_and_posted():
    g = game()
    assert "2 new notices from your guilds and their coalitions" in g.printed() and g.db.alerts.noticeSeen == 4
    g.click("Coalition")
    text = g.texts()
    assert "Knights of Forever|r's coalition: Dawn Patrol" in text
    assert "Thrall|r (Dawn Patrol), 2 hours ago:" in text and "||cffff0000all||r welcome" in text  # (shown, not run)
    assert text.index("Onyxia on Sunday") < text.index("Bring flasks")  # (newest first)
    g.type_in(len([w for w in g.fake.widgets.values() if w.kind == "EditBox" and w.IsVisible(w)]) - 1, "  Molten Core swaps to Thursday  ")
    g.click("Post notice")
    waiting = [dict(n.items()) for n in g.db.newNotices.values()]
    assert len(waiting) == 1 and waiting[0]["guild"] == 5 and waiting[0]["text"] == "Molten Core swaps to Thursday"
    assert "Waiting to sync:|r Molten Core swaps to Thursday" in g.texts() and "notice saved" in g.printed()
    raids = g.lua.eval("Gargoyle.modules.raids")
    assert raids.PostNotice("   ") == "Write the notice first."
    # Seen notices aren't announced again; an answered one is let go, with why if it wasn't posted.
    saved = ('GargoyleDB = { alerts = { noticeSeen = 4 }, newNotices = { { id = "n1-0001", guild = 5, text = "a", at = %d }, '
             '{ id = "n1-0002", guild = 5, text = "b", at = %d }, { id = "n1-0003", guild = 5, text = "c", at = %d } } }' % (NOW, NOW, NOW))
    again = Game(sync_lua(COALITION_API, {"n1-0001": "saved", "n1-0002": "full"}), saved)
    assert "new notice" not in again.printed() and "as many as it can for now" in again.printed()
    assert [n.id for n in again.db.newNotices.values()] == ["n1-0003"]
    # Members who aren't officers read, but don't post.
    member = game({**COALITION_API, "guilds": [{**COALITION_API["guilds"][0], "officer": False}]})
    member.click("Coalition")
    assert "Post notice" not in [w.text for w in member.fake.widgets.values() if w.kind == "Button" and w.IsVisible(w)]
    assert member.lua.eval("Gargoyle.modules.raids").PostNotice("x") == "Only officers of a guild in a coalition post notices."


def test_the_app_sends_awards_and_notices_once_and_waits_for_a_website_that_takes_them(tmp_path):
    import requests
    from config import Config
    from sync import Syncer
    from test_addon import PROJECT

    folder = tmp_path / "World of Warcraft" / "_classic_beta_"
    addon = folder / "Interface" / "AddOns" / "Gargoyle"
    addon.mkdir(parents=True)
    (addon / "Gargoyle.toc").write_text((PROJECT / "addon" / "Gargoyle" / "Gargoyle.toc").read_text())
    saved = folder / "WTF" / "Account" / "123#1" / "SavedVariables"
    saved.mkdir(parents=True)
    (saved / "Gargoyle.lua").write_text(
        'GargoyleDB = { ["lootAwards"] = { { ["id"] = "l1", ["guild"] = 5, ["character"] = "Anna Archer", ["item"] = 872, '
        '["item_name"] = "Rockslicer", ["note"] = "Main spec", ["at"] = 1800000000 } }, '
        '["newNotices"] = { { ["id"] = "n1", ["guild"] = 5, ["text"] = "Hello", ["at"] = 1800000000 } } }')
    calls, old_site = [], [True]

    class Answer:
        def __init__(self, data, status=200):
            self.data, self.status_code = data, status

        def json(self):
            return self.data

        def raise_for_status(self):
            if self.status_code >= 400:
                raise requests.HTTPError(response=self)

    class Http:
        def request(self, method, url, headers=None, timeout=None, json=None):
            name = url.rsplit("/", 1)[1]
            calls.append(name)
            if name in ("loot", "notices"):
                if old_site[0]:
                    return Answer({}, 404)
                key = "awards" if name == "loot" else "notices"
                return Answer({"results": [{"id": x["id"], "result": "saved"} for x in json[key]]})
            return Answer({"user": "A", "time": 1, "guilds": []})

    config = Config(tmp_path / "config.json")
    config.data.update(site="https://gargoyle.gg", game_folder=str(folder))
    config.token = "t"
    syncer = Syncer(config, http=Http(), log=lambda text: None)
    # A website that doesn't take them yet: the rest of the sync goes on, and they wait.
    assert syncer.run() == "0 upcoming raids" and calls == ["loot", "notices", "sync"] and syncer.table["done"] == {}
    old_site[0] = False
    calls.clear()
    assert syncer.run() == "0 upcoming raids, 1 loot award sent, 1 notice sent"
    assert syncer.table["done"] == {"l1": "saved", "n1": "saved"}  # (so the addon lets them go)
    calls.clear()
    syncer.run()
    assert calls == ["sync"]  # (not sent twice)
