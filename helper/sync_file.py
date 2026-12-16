"""The Gargoyle_Sync data addon the app writes, and what it reads from GargoyleDB: the
signups made in game (the outbox), the raids officers made in game (newRaids) and the
characters picked to keep up to date.

The website's answer (/api/app/sync) becomes the GargoyleSync table that the Gargoyle
addon reads at login (addon/Gargoyle/Core.lua, ns.ReadSync). Only the fields the addon
uses are copied, each checked for its type and cut to length on the way.
"""
import re

from lua_io import to_lua

VERSION = 1  # GargoyleSync.version; the addon ignores a table it doesn't know
ACTION_ID = re.compile(r"^[A-Za-z0-9:._-]{1,40}$")  # what the website accepts (app_api.py)
MAX_TALENTS, MAX_SPELLS = 60, 10  # per character's talent plan, per talent
MAX_UPGRADES = 1000  # per character: the items that are upgrades for it (the website's limit too)
MAX_WISHES = 200  # per character's wishlist (likewise)
MAX_GAME_SETS, GAME_SET_NAME = 10, 30  # the game's equipment sets per character, and their names
STATUSES = ("accepted", "tentative", "declined")
# The coalition chat's channel and password, as the website makes them (guilds.new_chat). Anything
# else is left out, so the addon never joins a channel it shouldn't.
CHAT_CHANNEL = re.compile(r"^Coalition[A-Z2-9]{8}$")
CHAT_PASSWORD = re.compile(r"^[A-Z2-9]{12}$")
MAX_GUEST_SPOTS = 40  # a raid's spots for the coalition (guilds.MAX_GUEST_SPOTS)
ROLES = ("tank", "healer", "dps")


def _text(value, limit):
    return value[:limit] if isinstance(value, str) else None


def _int(value):
    return value if isinstance(value, int) and not isinstance(value, bool) else None


def _list(value):
    return value if isinstance(value, list) else []


def _signup(s):
    if not isinstance(s, dict) or not _text(s.get("name"), 60):
        return None
    out = {"name": _text(s["name"], 60), "class": _text(s.get("class"), 20), "role": _text(s.get("role"), 10),
           "status": _text(s.get("status"), 10), "note": _text(s.get("note"), 200)}
    if _text(s.get("spec"), 40):
        out["spec"] = _text(s["spec"], 40)  # (the spec it signed up with, when it picked one)
    if _text(s.get("guild"), 60):
        out["guild"] = _text(s["guild"], 60)  # (from another guild in the coalition)
    if s.get("mine") is True:
        out.update(mine=True, character=_int(s.get("character")), changed=_int(s.get("changed")))
        if _spec(s.get("spec_slot")) is not None:
            out["spec_slot"] = s["spec_slot"]
    return out


def _spec(value):
    """One of a character's two specs (0 is Spec 1), or None."""
    return value if _int(value) is not None and value in (0, 1) else None


def _specs(value):
    """A character's two specs to sign up for raids with: [{slot, name}], main first."""
    out = [{"slot": s["slot"], "name": _text(s.get("name"), 60)} for s in _list(value)[:2]
           if isinstance(s, dict) and _spec(s.get("slot")) is not None and _text(s.get("name"), 60)]
    return out if len(out) == 2 and out[0]["slot"] != out[1]["slot"] else None


def _raid(r):
    if not isinstance(r, dict) or _int(r.get("id")) is None or _int(r.get("start")) is None:
        return None
    out = {"id": r["id"], "title": _text(r.get("title"), 80), "start": r["start"], "size": _int(r.get("size")),
           "notes": _text(r.get("notes"), 1000),
           "signups": [x for x in map(_signup, _list(r.get("signups"))) if x]}
    if r.get("shared") is True:
        out["shared"] = True  # (open to the guild's coalition)
    spots = _int(r.get("guest_max"))
    if spots is not None and 0 <= spots <= MAX_GUEST_SPOTS:
        out["guest_max"] = spots  # (its spots for the coalition)
    host = r.get("host")  # (a coalition guild's raid: whose it is)
    if isinstance(host, dict) and _int(host.get("id")) is not None and _text(host.get("name"), 60):
        out["host"] = {"id": host["id"], "name": _text(host["name"], 60)}
    return out


def _coalition_guild(s):
    if isinstance(s, dict) and _int(s.get("id")) is not None and _text(s.get("name"), 60):
        return {"id": s["id"], "name": _text(s["name"], 60)}


def _notice(n):
    """A coalition guilds' notice: who wrote it, for which guild, and when."""
    if isinstance(n, dict) and _int(n.get("id")) is not None and _text(n.get("text"), 300):
        return {"id": n["id"], "guild": _text(n.get("guild"), 60), "author": _text(n.get("author"), 60),
                "text": _text(n["text"], 300), "at": _int(n.get("at"))}


def _busy(b):
    """When a coalition guild raids (for officers): its title only if that raid is open to the coalition."""
    if isinstance(b, dict) and _int(b.get("start")) is not None and _text(b.get("guild"), 60):
        return {"guild": _text(b["guild"], 60), "start": b["start"], "size": _int(b.get("size")),
                "title": _text(b.get("title"), 80)}


def _chat(c):
    """The coalition chat (a guild in a coalition): its channel and password for the addon to join,
    and the guild's name to show with its members' lines. None unless everything is as expected."""
    if not isinstance(c, dict) or _int(c.get("id")) is None or not _text(c.get("name"), 60) or not _text(c.get("tag"), 60):
        return None
    channel, password = c.get("channel"), c.get("password")
    if not (isinstance(channel, str) and CHAT_CHANNEL.match(channel) and isinstance(password, str) and CHAT_PASSWORD.match(password)):
        return None
    return {"id": c["id"], "name": _text(c["name"], 60), "channel": channel, "password": password, "tag": _text(c["tag"], 60)}


def _guild(g):
    if not isinstance(g, dict) or _int(g.get("id")) is None or not _text(g.get("name"), 60):
        return None
    out = {"id": g["id"], "name": _text(g["name"], 60), "game": _text(g.get("game_name"), 60),
           "officer": g.get("officer") is True, "raids": [x for x in map(_raid, _list(g.get("raids"))) if x],
           "coalition": [x for x in map(_coalition_guild, _list(g.get("coalition"))[:5]) if x],
           "notices": [x for x in map(_notice, _list(g.get("notices"))[:10]) if x],
           "busy": [x for x in map(_busy, _list(g.get("busy"))[:30]) if x]}
    chat = _chat(g.get("coalition_chat"))
    if chat:
        out["coalition_chat"] = chat  # (older websites send none)
    return out


def _talent(t):
    if not isinstance(t, dict) or not _text(t.get("name"), 60):
        return None
    tree, rank = _int(t.get("tree")), _int(t.get("rank"))
    if tree is None or not 1 <= tree <= 5 or rank is None or not 1 <= rank <= 10:
        return None
    return {"tree": tree, "name": _text(t["name"], 60), "rank": rank,
            "spells": [s for s in _list(t.get("spells")) if _int(s) is not None and s > 0][:MAX_SPELLS]}


def _number(value, low, high):
    ok = isinstance(value, (int, float)) and not isinstance(value, bool) and low <= value <= high
    return value if ok else None


def _upgrades(u):
    """The drops the website's planner found are upgrades: [[item id, gain, gain %]], best first."""
    if not isinstance(u, dict):
        return None
    rows = []
    for row in _list(u.get("items"))[:MAX_UPGRADES]:
        if (isinstance(row, list) and len(row) == 3 and _int(row[0]) is not None and 0 < row[0] < 10_000_000
                and _number(row[1], 0, 100_000) is not None and _number(row[2], 0, 1000) is not None):
            rows.append([row[0], row[1], row[2]])
    level = _int(u.get("level"))
    return {"items": rows, "spec": _text(u.get("spec"), 40), "level": level if level and 1 <= level <= 60 else None,
            "stale": u.get("stale") is True, "at": _int(u.get("at"))}


def _character(c):
    if not isinstance(c, dict) or _int(c.get("id")) is None or not _text(c.get("name"), 60):
        return None
    out = {"id": c["id"], "name": _text(c["name"], 60), "class": _text(c.get("class"), 20),
           "guild": _int(c.get("guild")), "role": _text(c.get("role"), 10),
           "talents": [x for x in map(_talent, _list(c.get("talents"))) if x][:MAX_TALENTS]}
    if _text(c.get("game"), 80):
        out.update(game=_text(c["game"], 80), read=_int(c.get("read")))
    specs = _specs(c.get("specs"))
    if specs:
        out["specs"] = specs
    upgrades = _upgrades(c.get("upgrades"))
    if upgrades:
        out["upgrades"] = upgrades
    wishlist = [i for i in _list(c.get("wishlist"))[:MAX_WISHES] if _int(i) is not None and 0 < i < 10_000_000]
    if wishlist:
        out["wishlist"] = wishlist
    return out


def _strings(table, value_type):
    return {k[:80]: v for k, v in (table if isinstance(table, dict) else {}).items()
            if isinstance(k, str) and isinstance(v, value_type) and not isinstance(v, bool)}


def sync_table(api, done, imports=None, collected=None):
    """GargoyleSync from the website's /api/app/sync answer, plus the outbox ids the
    website has answered ({id: "saved" / "stale" / ...}) so the addon can let them go, and
    what the website said about each picked character ({key: "saved" / "limit" / ...}).
    can_make_raids tells the addon this app sends raids made in game, sends_talents that it
    passes on each character's talents for talent plans, sends_upgrades that it passes on
    their upgrade picks for the dungeon journal, and sends_specs that it passes the game's two
    sets of talents on to the website (characters(): talent_group, groups), and sends_gearsets
    that it passes the game's equipment sets on (characters(): game_sets) (older ones do none
    of these). `collected`:
    for helpers, the newest Data Collector entry sent from each of its saved files ({file id:
    time}), so the collector clears what was sent."""
    api = api if isinstance(api, dict) else {}
    return {
        "version": VERSION,
        "can_make_raids": True,
        "sends_talents": True,
        "sends_upgrades": True,
        "sends_specs": True,
        "sends_gearsets": True,
        "sends_loot": True,  # (loot council awards, for the guild's loot history)
        "sends_coalition": True,  # (raids open to the coalition, and coalition guilds' notices)
        "synced": _int(api.get("time")),
        "user": _text(api.get("user"), 60),
        "characters": [x for x in map(_character, _list(api.get("characters"))) if x],
        "guilds": [x for x in map(_guild, _list(api.get("guilds"))) if x],
        "done": _strings(done, str),
        "removed": _strings(api.get("removed"), int),
        "imports": _strings(imports, str),
        "collected": {k: v for k, v in _strings(collected, int).items() if re.fullmatch(r"[0-9a-f]{1,20}", k)},
    }


def sync_lua(api, done, imports=None, collected=None):
    """The whole Data.lua file."""
    return ("-- Written by the Gargoyle app from your Gargoyle account. Don't edit: it's replaced\n"
            "-- on every sync. The Gargoyle addon reads it when you log in or /reload.\n"
            "GargoyleSync = " + to_lua(sync_table(api, done, imports, collected)) + "\n")


def toc(interface):
    """Gargoyle_Sync.toc, with the same game version as the installed Gargoyle addon so
    the game never marks it out of date."""
    return (f"## Interface: {interface}\n"
            "## Title: Gargoyle Sync\n"
            "## Notes: Raid data for the Gargoyle addon, written by the Gargoyle app.\n"
            "## Author: Gargoyle\n"
            "\nData.lua\n")


def _waiting(saved, field):
    """The changes made in game in one of GargoyleDB's lists (outbox, wishes, newRaids), from a
    read GargoyleDB file (lua_io.read_saved): each table with a proper id (anything else is skipped)."""
    db = saved.get("GargoyleDB") if isinstance(saved, dict) else None
    return [e for e in (_list(db.get(field)) if isinstance(db, dict) else [])
            if isinstance(e, dict) and isinstance(e.get("id"), str) and ACTION_ID.match(e["id"])]


def outbox(saved):
    """Signups made in game and not yet confirmed, as the website's /api/app/signups wants them
    (spec: which of the character's specs, only when the addon picked one; older ones don't)."""
    out = []
    for a in _waiting(saved, "outbox"):
        action = {"id": a["id"], "raid": _int(a.get("raid")), "character": _int(a.get("character")),
                  "status": _text(a.get("status"), 10), "role": _text(a.get("role"), 10),
                  "note": _text(a.get("note"), 200) or "", "at": _int(a.get("at"))}
        if _spec(a.get("spec")) is not None:
            action["spec"] = a["spec"]
        out.append(action)
    return out


def wishes(saved):
    """Wishlist stars clicked in game and not yet confirmed (GargoyleDB.wishes), as the
    website's /api/app/wishlist wants them."""
    return [{"id": w["id"], "character": _int(w.get("character")), "item": w["item"], "on": w["on"],
             "at": _int(w.get("at"))}
            for w in _waiting(saved, "wishes") if isinstance(w.get("on"), bool) and _int(w.get("item")) is not None]


def new_raids(saved):
    """Raids officers made in game and the website hasn't confirmed yet (GargoyleDB.newRaids),
    as the website's /api/app/raids wants them."""
    out = []
    for r in _waiting(saved, "newRaids"):
        raid = {"id": r["id"], "guild": _int(r.get("guild")), "title": _text(r.get("title"), 80) or "",
                "start": _int(r.get("start")), "size": _int(r.get("size")),
                "notes": _text(r.get("notes"), 1000) or "", "at": _int(r.get("at"))}
        if r.get("shared") is True:
            raid["shared"] = True  # (open to the guild's coalition)
        out.append(raid)
    return out


def loot_awards(saved):
    """Items a loot council's host gave out in game (GargoyleDB.lootAwards, Gargoyle Council), as
    the website's /api/app/loot wants them."""
    return [{"id": a["id"], "guild": _int(a.get("guild")), "raid": _int(a.get("raid")),
             "character": _text(a.get("character"), 60) or "", "item": _int(a.get("item")),
             "item_name": _text(a.get("item_name"), 120) or "", "note": _text(a.get("note"), 200) or "",
             "at": _int(a.get("at"))}
            for a in _waiting(saved, "lootAwards") if _text(a.get("character"), 60) and _int(a.get("at")) is not None]


def new_notices(saved):
    """Notices for the coalition that officers wrote in game (GargoyleDB.newNotices), as the
    website's /api/app/notices wants them."""
    return [{"id": n["id"], "guild": _int(n.get("guild")), "text": _text(n.get("text"), 300)}
            for n in _waiting(saved, "newNotices") if _text(n.get("text"), 300)]


def _parts(value, fields, limit):
    """A list of small tables with number and text fields, as the website wants them; None
    (the addon couldn't read that part) stays None."""
    if not isinstance(value, list):
        return None
    return [{f: _text(entry.get(f), 60) if kind is str else _int(entry.get(f)) for f, kind in fields.items()}
            for entry in value[:limit] if isinstance(entry, dict)]


TALENT_FIELDS = {"tab": int, "row": int, "col": int, "rank": int, "name": str, "spell": int}
GEAR_FIELDS = {"slot": int, "item": int, "enchant": int}


def _groups(c):
    """Dual spec, from newer addons: which set of talents is active (1 or 2) and the last read of
    each set ({"group", "at", "talents", "gear"}). {} when the addon doesn't say (an older one),
    so the character goes as before."""
    group = _int(c.get("talent_group"))
    if group not in (1, 2):
        return {}
    raw = c.get("groups")
    # (A Lua table numbered 1..n reads as a list; one with only [2] as a dict.)
    pairs = enumerate(raw, 1) if isinstance(raw, list) else raw.items() if isinstance(raw, dict) else []
    found = []
    for n, g in pairs:
        if _int(n) in (1, 2) and isinstance(g, dict) and _int(g.get("at")) is not None and len(found) < 2:
            found.append({"group": n, "at": g["at"], "talents": _parts(g.get("talents"), TALENT_FIELDS, 150),
                          "gear": _parts(g.get("gear"), GEAR_FIELDS, 25)})
    return {"talent_group": group, "groups": found}


def _game_sets(c):
    """The game's equipment sets, from newer addons: {"game_sets": [{"name", "items": [{"slot", "item"}]}],
    "game_sets_read": True} when the addon read them (an empty list: the player has none), else {}
    (an older addon, or the game didn't show them), so the website keeps what it had."""
    if c.get("game_sets_read") is not True:
        return {}
    raw = c.get("game_sets")
    # (An empty Lua table reads as {}; one numbered 1..n as a list.)
    raw = raw if isinstance(raw, list) else [] if raw == {} else None
    if raw is None:
        return {}
    sets = []
    for s in raw[:MAX_GAME_SETS]:
        name = _text(s.get("name"), GAME_SET_NAME) if isinstance(s, dict) else None
        if not name:
            continue
        items, slots = [], set()
        for i in _list(s.get("items"))[:19]:
            slot, item = (_int(i.get("slot")), _int(i.get("item"))) if isinstance(i, dict) else (None, None)
            if slot is not None and 1 <= slot <= 19 and slot not in slots and item is not None and 1 < item < 10_000_000:
                slots.add(slot)
                items.append({"slot": slot, "item": item})
        if items:
            sets.append({"name": name, "items": items})
    return {"game_sets": sets, "game_sets_read": True}


def characters(saved):
    """The characters picked in game to keep up to date (GargoyleDB.characters), as the
    website's /api/app/characters wants them, from a read GargoyleDB file."""
    db = saved.get("GargoyleDB") if isinstance(saved, dict) else None
    table = db.get("characters") if isinstance(db, dict) else None
    found = []
    for key, c in (table if isinstance(table, dict) else {}).items():
        if not isinstance(key, str) or not 0 < len(key) <= 80 or not isinstance(c, dict):
            continue
        if _int(c.get("picked")) is None or _int(c.get("at")) is None or not _text(c.get("name"), 60):
            continue  # (just picked, not read yet)
        found.append({
            "key": key, "picked": c["picked"], "at": c["at"], "name": _text(c["name"], 60),
            "class": _text(c.get("class"), 20), "race": _text(c.get("race"), 30),
            "race_name": _text(c.get("race_name"), 40), "faction": _text(c.get("faction"), 20),
            "level": _int(c.get("level")),
            "talents": _parts(c.get("talents"), TALENT_FIELDS, 150),
            "gear": _parts(c.get("gear"), GEAR_FIELDS, 25),
            "skills": _parts(c.get("skills"), {"name": str, "rank": int}, 80),
            **_groups(c),
            **_game_sets(c),
        })
    return found
