# Gargoyle addon and app

The in-game addon and the desktop app for [Gargoyle](https://gargoyle.gg), the companion
site for WoW Forever. Free, like everything on Gargoyle.

- **The addon** (`addon/Gargoyle`, the core) shows your guild's upcoming raids in game (and
  marks them on the game's calendar), who's signed up, and lets you sign up (Coming / Tentative /
  Can't come) without leaving WoW. Guild officers can make new raids in game. It can also keep
  the characters you pick up to date on your Gargoyle account (or make a text of one to paste
  there, without the app: `/gargoyle copy`), and follow a talent build from
  your account: the game's talent window marks the talents it still wants (talent plans).
  You still pick every talent yourself. Item tooltips anywhere in the game say when an item is
  an upgrade for your character (the website's gear planner works those out) and when it's on
  your wishlist.
- The core also has **camera settings**: `/gargoyle camera side <number>` moves the camera
  sideways and `up <number>` frames your character lower (the game's own hidden camera settings,
  set again at login and never in combat; sliders in Gargoyle's options), and `reset` puts them back.
- **Dungeons** (`addon/Gargoyle_Dungeons`), a module addon (it needs the core), is a dungeon
  journal: every dungeon and raid's bosses, loot and abilities, and quests with the chains
  that lead to them (its data is `Data/Journal.lua`; item and spell names and text come from
  the game), with the drops that are upgrades for your character marked. Its "Show on map"
  button sets the game's own map pin, only when you click it. Its Map view shows the game's
  own maps of Kalimdor and the Eastern Kingdoms (the world map's art, from the game) with a
  pin on each dungeon and raid entrance.
- **Coalition chat** (part of the core addon): one chat for every guild in your coalition (guilds
  linked on the website). It's one of the game's own private channels: the website makes its name
  and password, and the app brings them. You're asked before it joins, and `/co hello` says
  "<Your Guild> hello" there because you typed it. Nothing is ever said for you, guild chat isn't
  copied anywhere, and it only leaves channels it joined itself.
- **Loot** (`addon/Gargoyle_Loot`), another module addon, lists every item in the game now and
  where it comes from: dungeon and raid drops, crafting, vendors and reputation, and item sets
  (its data is `Data/Loot.lua`). Search them all, filter by slot, type, what you can use and
  your level, see which are upgrades for your character, and star the ones you want for your
  wishlist, which is on your Gargoyle account too. Ctrl-click an item to try it on in the
  game's own dressing room, Shift-click to link it in your chat box, as in your bags: only
  when you click.
- **Fishing** (`addon/Gargoyle_Fishing`), another module addon, makes fishing easy: cast
  Fishing with one key (set it in Key Bindings > Gargoyle), and press it again to reel in (or
  right-click the bobber, as always). While you fish that key is the game's Interact With Target,
  with its reach set to 30 yards, put back as it was when fishing ends (the one-key option, on to
  start with). A louder splash option (also on) turns sound effects up and music and ambient
  sounds down while you fish, so you can hear the bite, and puts them back too. Every cast is your own key press, through the game's secure
  action button: it never watches for a bite or casts by itself, and does nothing in combat.
  The app installs it if you tick it.
- **Council** (`addon/Gargoyle_Council`), another module addon, is loot council for raids. The
  master looter (or the raid leader or an assistant) opens a boss's loot and starts a council
  with a button; every raider with the addon answers in one small window (main spec, off spec,
  minor upgrade or pass); the council the host picked votes; and the host gives the item, which
  is announced, kept in everyone's history and handed over by the master looter. A tie is
  settled with the players' own `/roll`. The addons talk in the game's hidden addon messages, to
  your raid or party only. Nothing is automatic: every council, answer, vote and award is
  someone's click. Awards go to your guild's loot history on the website through the app. The
  app installs it if you tick it. Raiders without the addon can whisper the host their answer
  ("ms", or "2 ms" for the second item): only the host's addon reads that, only from the
  raid and only while the item is up, and it never whispers back.
- **Damage tooltips** (`addon/Gargoyle_Tooltips`), a separate addon you can choose to install,
  add a breakdown of your spells' damage and healing to their tooltips: base numbers, your
  spell power's share, your talents, crit, and the average per cast, per second and per mana.
  Its data (`Data/<Class>.lua`) is made from the website's spell math. It's turned on or off
  in Gargoyle's options.
- **The Data Collector** (`addon/Gargoyle_Collector`), only for Gargoyle's helpers, notes what
  the game shows you about items, spells, talents and trainers, and where gear comes from (the
  creature whose loot window you open, a quest's rewards and who gives it, a vendor's wares,
  with the dungeon or zone), so gargoyle.gg's game data stays up to date. It only reads things
  you come across (it never runs through item or spell numbers), a few at a time and never in
  combat, and notes nothing about you or other players but your class (a player is never noted
  as where something came from). It's installed by the app once a helper types their helper code, and nothing
  is sent until they click **Send collected data**. It's turned on or off in Gargoyle's options.
- **The app** (`helper/`) carries things between the game and the website, because addons
  can't go online. It also installs the addons and keeps them up to date.

**Download:** [the latest release](../../releases/latest) (`GargoyleSetup.exe` for Windows,
`Gargoyle.dmg` for Macs with Apple's own chips, M1 or later), or from
[gargoyle.gg/addon](https://gargoyle.gg/addon). Every release is built by GitHub from the code
in this repository ([how](.github/workflows/release.yml)), so what you download is exactly
what you can read here.

## What the app does and doesn't do

- It reads the Gargoyle addon's own saved file (`WTF\Account\...\SavedVariables\Gargoyle.lua`)
  after you `/reload` or log out, and sends the signups, raids and wishlist stars you made in
  game and the characters you picked to your Gargoyle account.
- It writes your guild's raids into a small data addon (`Interface\AddOns\Gargoyle_Sync`), which
  the game loads the next time you log in or `/reload`.
- It installs and updates the Gargoyle addon (`Interface\AddOns\Gargoyle`), and the addons you
  tick in its Addons tab (Dungeons and Loot, ticked to start with, and Fishing, Council and Damage tooltips:
  `Interface\AddOns\Gargoyle_Dungeons`, `Gargoyle_Loot`, `Gargoyle_Fishing`, `Gargoyle_Council` and `Gargoyle_Tooltips`), from these
  releases, but only if every file matches a manifest signed with Gargoyle's release key, which
  is kept offline and never on GitHub (see [SECURITY.md](SECURITY.md)). Unticking one removes
  that addon's folder again. For helpers, it installs the Data Collector
  (`Interface\AddOns\Gargoyle_Collector`) the same way, and removes it if their helper code is
  revoked.
- For helpers, **Send collected data** reads the Data Collector's saved file
  (`SavedVariables\Gargoyle_Collector.lua`) and sends what it noted to gargoyle.gg. Only then:
  never on its own.
- When a new version of the app is out, **Update now** downloads its installer and runs it
  quietly, but only if it's the installer signed with that same release key. The installer
  closes the app, updates it and opens it again, keeping your settings.
- It looks for updates when it starts and every 6 hours (unless that's switched off in
  the Addons tab). **Check for updates** on the Game card and on the Addons tab looks straight
  away, **Update all** on the Addons tab updates every addon that's out of date, and a bar
  shows how far along an addon update is.
- It never touches the running game, its memory, or any other game files, and it never plays
  for you. The addon only shows things and records your own clicks.
- It talks to `gargoyle.gg` (your raids and signups) and to GitHub (updates), nothing else.
  The update checks can be switched off in its Addons tab. Your account link is a token stored
  encrypted with Windows' own per-user protection, or on a Mac with a key kept in your login
  Keychain.
- It runs in the tray (on a Mac, in the Dock) when you close its window, and only starts with
  Windows, or when you log in to your Mac, if you turn that on.

## Uninstalling

Windows' **Settings > Apps** (or Control Panel's Programs and Features): pick **Gargoyle** and
Uninstall. It asks whether to also remove the app's settings (`%APPDATA%\Gargoyle`). The addons
are folders in the game's `Interface\AddOns` (`Gargoyle`, `Gargoyle_Tooltips`,
`Gargoyle_Collector` and `Gargoyle_Sync`): delete them to remove them from the game.

On a Mac: turn off **Open Gargoyle when you log in** in its Settings if you turned it on, quit
it, and drag Gargoyle from Applications to the Trash. Its settings are in
`~/Library/Application Support/Gargoyle`, and the key its account link is encrypted with is
"Gargoyle app" in Keychain Access.

## Privacy

The app sends only what's described above, only to gargoyle.gg (once you link it to your
account) and to GitHub (to check for and download updates, which you can switch off in its
Settings). The installer shows this before it installs. The full privacy policy is at
[gargoyle.gg/privacy](https://gargoyle.gg/privacy); GitHub's own is
[here](https://docs.github.com/site-policy/privacy-policies/github-general-privacy-statement).
The addons themselves never go online: games don't let addons do that.

## Code signing policy

Windows releases (`GargoyleSetup.exe` and the app inside it) are to be signed through the
SignPath Foundation, once it accepts the project: free code signing provided by
[SignPath.io](https://signpath.io), certificate by [SignPath Foundation](https://signpath.org).
Until then they're unsigned (the addons and app updates are always checked with Gargoyle's own
release key, as above).

- Only releases built by this repository's [release workflow](.github/workflows/release.yml),
  from a tagged version of this code, are signed. Nothing built elsewhere is.
- Committers, reviewers and approvers: the members of the
  [Gargoyle-GG organization](https://github.com/orgs/Gargoyle-GG/people). Each release is
  approved by hand before it's signed. Code contributions aren't accepted at the moment;
  if they are later, every change from outside the team is reviewed first.
- Privacy: see [Privacy](#privacy) above.

The Mac app isn't signed by a registered Apple developer, so macOS stops it the first time it's
opened: open **System Settings > Privacy & Security** and choose **Open Anyway**. To check a
download first: `gh attestation verify Gargoyle.dmg -R Gargoyle-GG/Gargoyle`.

## Building it yourself

Needs Python 3.12 and [Inno Setup 6](https://jrsoftware.org/isinfo.php) on Windows.

```
python -m pip install -r requirements-build.txt
python -m pytest tests
python helper/build.py
```

On a Mac, with Python 3.12: `python -m pip install -r requirements-mac.txt`, then
`python helper/build.py --mac` makes `dist/Gargoyle.dmg`.

The installer, the addon zip and `versions.json` end up in `dist/`. To run the app from the
code instead: `python helper/gargoyle_app.py`.

## Questions and bugs

Open an issue here. Security problems: please report them privately (see
[SECURITY.md](SECURITY.md)). Code contributions aren't accepted at the moment.

## License

Copyright (C) 2026 Gargoyle.

Free software under the [GNU General Public License, version 3](LICENSE): you may use, study,
share and change it, and copies or changed versions you pass on must be under the same license,
with their source code. It comes with no warranty.

Only releases from this repository (or [gargoyle.gg/addon](https://gargoyle.gg/addon)) are
official. Other copies can't install updates signed with Gargoyle's release key, and the
official app won't install anything else.
