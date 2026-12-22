"""The Gargoyle app on a Mac (helper/mac.py and the Mac's parts of the rest). Most of it is
checked anywhere, with macOS's own tools stood in for; what needs a real Mac runs on GitHub's
(public/.github/workflows/tests.yml)."""
import plistlib
import shutil
import subprocess
import sys
import time
from pathlib import Path

import pytest

PROJECT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(PROJECT / "helper"))
import addon_install  # noqa: E402
import mac  # noqa: E402
import self_update  # noqa: E402
import signing  # noqa: E402
import startup  # noqa: E402
import wow_paths  # noqa: E402

on_a_mac = pytest.mark.skipif(sys.platform != "darwin", reason="needs a Mac")


class Keychain:
    """Stands in for macOS's security tool."""

    def __init__(self):
        self.kept, self.locked, self.calls = None, False, []

    def __call__(self, args, text=None):
        self.calls.append(args)
        code, out = 0, ""
        if args == ["-i"]:
            assert text.startswith('add-generic-password -a "settings key" -s "Gargoyle app" -w "')
            self.kept = text.split('-w "')[1].split('"')[0]
        elif self.locked:
            code = 51
        elif self.kept is None:
            code = mac.NOT_FOUND
        else:
            out = self.kept + "\n"
        return subprocess.CompletedProcess(args, code, stdout=out, stderr="")


@pytest.fixture
def keychain(monkeypatch):
    keychain = Keychain()
    monkeypatch.setattr(mac, "_security", keychain)
    monkeypatch.setattr(mac, "_key", None)
    monkeypatch.setattr(mac, "_refused", 0)
    return keychain


def forget(monkeypatch):
    """As if the app had just started."""
    monkeypatch.setattr(mac, "_key", None)
    monkeypatch.setattr(mac, "_refused", 0)


def test_the_token_is_encrypted_with_a_key_in_the_keychain(keychain, monkeypatch):
    secret = mac.protect(b"secret-token-123")
    assert b"secret-token-123" not in secret
    key = keychain.kept
    assert not any(key in part for args in keychain.calls for part in args)  # (never on a command line)
    asked = len(keychain.calls)
    assert mac.unprotect(secret) == b"secret-token-123" and len(keychain.calls) == asked  # (asked once a start)
    forget(monkeypatch)
    assert mac.unprotect(secret) == b"secret-token-123"
    mac.protect(b"another")
    assert keychain.kept == key  # (one key, kept)


def test_a_keychain_that_says_no_never_loses_the_key(keychain, monkeypatch):
    secret = mac.protect(b"token")
    key = keychain.kept
    forget(monkeypatch)
    keychain.locked = True
    with pytest.raises(OSError):
        mac.unprotect(secret)
    asked = len(keychain.calls)
    with pytest.raises(OSError):
        mac.unprotect(secret)
    assert len(keychain.calls) == asked  # (not asked over and over: each may show a question)
    with pytest.raises(OSError):
        mac.protect(b"token")
    assert keychain.kept == key and ["-i"] not in keychain.calls[asked:]  # (and no new key over the old one)
    # Gone for good (deleted by hand): the app is just not linked.
    forget(monkeypatch)
    keychain.locked, keychain.kept = False, None
    with pytest.raises(OSError):
        mac.unprotect(secret)
    forget(monkeypatch)
    mac.protect(b"new")
    with pytest.raises(OSError, match="another key"):
        mac.unprotect(secret)


@on_a_mac
def test_the_real_keychain(monkeypatch):
    monkeypatch.setattr(mac, "SERVICE", "Gargoyle tests")
    forget(monkeypatch)
    try:
        secret = mac.protect(b"token")
        forget(monkeypatch)
        assert mac.unprotect(secret) == b"token"
    finally:
        mac._security(["delete-generic-password", "-a", mac.ACCOUNT, "-s", "Gargoyle tests"])


def test_opening_when_you_log_in(tmp_path, monkeypatch):
    monkeypatch.setattr(mac, "MAC", True)
    monkeypatch.setattr(startup.Path, "home", lambda: tmp_path)
    assert startup.available() and not startup.enabled()
    startup.refresh()  # (off: it stays off)
    assert not startup.enabled()
    startup.set_enabled(True)
    file = tmp_path / "Library" / "LaunchAgents" / "gg.gargoyle.app.plist"
    agent = plistlib.loads(file.read_bytes())
    assert agent["ProgramArguments"] == [sys.executable, str(PROJECT / "helper" / "gargoyle_app.py"), "--tray"]
    assert agent["RunAtLoad"] is True and startup.enabled()
    # The app moved: it points at the new place the next time it starts.
    app = "/Applications/Gargoyle.app/Contents/MacOS/Gargoyle"
    monkeypatch.setattr(startup.sys, "frozen", True, raising=False)
    monkeypatch.setattr(startup.sys, "executable", app)
    startup.refresh()
    assert plistlib.loads(file.read_bytes())["ProgramArguments"] == [app, "--tray"]
    # Opened from the disk image: that copy is never what's opened at login.
    monkeypatch.setattr(startup.sys, "executable", "/Volumes/Gargoyle/Gargoyle.app/Contents/MacOS/Gargoyle")
    assert not startup.available()
    startup.refresh()
    assert plistlib.loads(file.read_bytes())["ProgramArguments"] == [app, "--tray"]
    startup.set_enabled(False)
    startup.set_enabled(False)  # (already off: fine)
    assert not startup.enabled()


def test_where_the_app_can_update_itself(monkeypatch):
    app = "/Applications/Gargoyle.app/Contents/MacOS/Gargoyle"
    assert mac.bundle(app) is None  # (from the source code)
    monkeypatch.setattr(mac.sys, "frozen", True, raising=False)
    assert mac.bundle(app) == Path("/Applications/Gargoyle.app")
    for elsewhere in ("/Volumes/Gargoyle/Gargoyle.app/Contents/MacOS/Gargoyle", "/usr/bin/python3",
                      "/private/var/folders/x/T/AppTranslocation/ABC/d/Gargoyle.app/Contents/MacOS/Gargoyle"):
        assert mac.bundle(elsewhere) is None


def test_the_game_on_a_mac(tmp_path, monkeypatch):
    monkeypatch.setattr(wow_paths.sys, "platform", "darwin")
    places = wow_paths._candidates()
    assert places[0] == Path("/Applications/World of Warcraft") and not any("~" in str(p) for p in places)
    monkeypatch.setattr(wow_paths, "MAC", [str(tmp_path / "World of Warcraft")])
    (tmp_path / "World of Warcraft" / "_forever_").mkdir(parents=True)
    assert wow_paths.find_game_folders(with_addon=False) == [tmp_path / "World of Warcraft" / "_forever_"]


def offer(data, file):
    import hashlib
    return {"version": "9.1.0", "file": file, "size": len(data), "sha256": hashlib.sha256(data).hexdigest()}


def test_each_kind_of_computer_gets_its_own_installer(monkeypatch):
    versions = {"tag": "v9.1.0", "app": offer(b"exe", "GargoyleSetup.exe"), "mac": offer(b"dmg", "Gargoyle.dmg")}
    monkeypatch.setattr(addon_install, "APP", ("app", ".exe"))
    assert addon_install.app_installer(versions)["file"] == "GargoyleSetup.exe"
    monkeypatch.setattr(addon_install, "APP", ("mac", ".dmg"))
    assert addon_install.app_installer(versions)["file"] == "Gargoyle.dmg"
    assert addon_install.app_download(versions).endswith("/v9.1.0/Gargoyle.dmg")
    # A release without a Mac app isn't an update for Macs, and never offers them Windows' one.
    assert addon_install.app_update({**versions, "mac": None}, "1.0.0") is None
    assert addon_install.app_update({**versions, "mac": versions["app"]}, "1.0.0") is None
    assert signing.APP_MANIFESTS["mac"] != signing.APP_MANIFESTS["app"]


@pytest.fixture
def installed(tmp_path, monkeypatch):
    """Gargoyle.app 'installed' in a folder, and macOS's disk image tools stood in for."""
    app = tmp_path / "Applications" / "Gargoyle.app"
    (app / "Contents" / "MacOS").mkdir(parents=True)
    (app / "Contents" / "version").write_text("old")
    monkeypatch.setattr(mac.sys, "frozen", True, raising=False)
    monkeypatch.setattr(mac.sys, "executable", str(app / "Contents" / "MacOS" / "Gargoyle"))
    ran = []

    def run(args, **kw):
        ran.append(args)
        if args[0] == mac.HDIUTIL and args[1] == "attach":
            image = Path(args[args.index("-mountpoint") + 1]) / "Gargoyle.app" / "Contents"
            image.mkdir(parents=True)
            (image / "version").write_text("new")
        elif args[0] == mac.HDIUTIL:
            shutil.rmtree(Path(args[2]) / "Gargoyle.app")
        else:
            if run.broken:
                raise subprocess.CalledProcessError(1, args)
            shutil.copytree(args[1], args[2])

    run.broken, run.ran = False, ran
    return app, run


def test_update_now_on_a_mac(tmp_path, installed):
    app, run = installed
    (app.parent / ".Gargoyle-new.app").mkdir()  # (left by an update that was cut short)
    launched = []
    mac.install(tmp_path / "GargoyleSetup-9.dmg", launch=lambda args, **kw: launched.append((args, kw)), run=run)
    ((args, kw),) = launched
    new, old = app.parent / ".Gargoyle-new.app", app.parent / ".Gargoyle-old.app"
    assert args[:3] == ["/bin/sh", "-c", mac.SWAP] and args[-3:] == [str(app), str(new), str(old)]
    assert kw["start_new_session"]  # (it outlives this app)
    assert (new / "Contents" / "version").read_text() == "new"
    assert (app / "Contents" / "version").read_text() == "old"  # (still running: swapped once it has closed)
    assert run.ran[-1][:2] == [mac.HDIUTIL, "detach"]
    # Taking it out of the image didn't work: said, nothing left behind, nothing started.
    run.broken = True
    with pytest.raises(addon_install.InstallError):
        mac.install(tmp_path / "GargoyleSetup-9.dmg", launch=lambda *a, **kw: launched.append(a), run=run)
    assert len(launched) == 1 and not new.exists() and run.ran[-1][:2] == [mac.HDIUTIL, "detach"]


def test_the_downloaded_image_is_checked_and_the_app_closes_itself(tmp_path, monkeypatch):
    data = b"a disk image"
    app = offer(data, "Gargoyle.dmg")
    with pytest.raises(addon_install.InstallError):
        self_update.save(b"another image", app, tmp_path)
    path = self_update.save(data, app, tmp_path)
    assert path.name == "GargoyleSetup-9.1.0.dmg" and path.read_bytes() == data
    given = []
    monkeypatch.setattr(mac, "MAC", True)
    monkeypatch.setattr(mac, "install", lambda *a: given.append(a))
    assert self_update.run(path) is True and given == [(path, None)]
    monkeypatch.setattr(mac, "MAC", False)
    assert not self_update.run(path, launch=lambda args, **kw: None)  # (Windows' installer closes it)


SH = shutil.which("sh") or next((p for p in (r"C:\Program Files\Git\bin\sh.exe",) if Path(p).is_file()), None)


@pytest.mark.skipif(not SH, reason="needs a shell")
def test_the_swap(tmp_path):
    """The real script, with the app closed already and `open` stood in for."""
    app, new, old = (tmp_path / name for name in ("Gargoyle.app", "new.app", "old.app"))
    script = 'open() { echo "opened $1"; }\n' + mac.SWAP
    gone = "99999999"  # (no such process)

    def swap():
        return subprocess.run([SH, "-c", script, "gargoyle-update", gone, app.as_posix(), new.as_posix(), old.as_posix()],
                              capture_output=True, text=True, timeout=60).stdout.strip()

    for folder, text in ((app, "old"), (new, "new")):
        folder.mkdir()
        (folder / "version").write_text(text)
    assert swap() == f"opened {app.as_posix()}"
    assert (app / "version").read_text() == "new" and not new.exists() and not old.exists()
    # The new one isn't there: the old one goes back, and opens.
    assert swap() == f"opened {app.as_posix()}"
    assert (app / "version").read_text() == "new" and not old.exists()


@pytest.fixture
def root():
    tk = pytest.importorskip("tkinter")
    try:
        root = tk.Tk()
    except tk.TclError:
        pytest.skip("no display")
    yield root
    root.destroy()


def test_the_macs_buttons(root, monkeypatch):
    import gargoyle_app
    monkeypatch.setattr(gargoyle_app, "MAC", True)
    clicks = []
    b = gargoyle_app.button(root, "Sync now", lambda: clicks.append("a"), primary=True)
    b.pack()
    root.update()
    assert isinstance(b, gargoyle_app.MacButton)
    assert (b.cget("text"), b.cget("bg"), b.cget("fg")) == ("Sync now", gargoyle_app.GOLD, gargoyle_app.BG)

    def click(x=5):
        b.event_generate("<Button-1>", x=5, y=5)
        pressed = b.cget("bg")
        b.event_generate("<ButtonRelease-1>", x=x, y=5)
        return pressed

    assert click() == gargoyle_app.GOLD_LIGHT and clicks == ["a"] and b.cget("bg") == gargoyle_app.GOLD
    click(x=5000)  # (let go somewhere else: no click)
    assert clicks == ["a"]
    b.configure(command=lambda: clicks.append("b"))
    b.configure(state="disabled")
    assert click() == gargoyle_app.GOLD and clicks == ["a"]
    b.configure(state="normal", text="Again")
    click()
    assert clicks == ["a", "b"] and b.cget("text") == "Again"


@pytest.mark.skipif(sys.platform == "win32", reason="Windows' one-copy check is in test_helper.py")
def test_only_one_copy_runs(tmp_path, monkeypatch):
    pytest.importorskip("tkinter")
    import os
    import signal

    import gargoyle_app
    monkeypatch.setattr(gargoyle_app, "config_folder", lambda: tmp_path)
    monkeypatch.setattr(gargoyle_app, "_mutex", None)
    assert gargoyle_app.already_running(wait=0.3) is False
    assert (tmp_path / gargoyle_app.LOCK_FILE).read_text() == str(os.getpid())
    # From source a copy that doesn't answer is left be; the packaged app closes it and starts.
    assert gargoyle_app.already_running(wait=0.3) is True
    killed = []

    def kill(pid, how):
        killed.append((pid, how))
        gargoyle_app._mutex.close()  # (its mark goes with it)

    monkeypatch.setattr(gargoyle_app.os, "kill", kill)
    monkeypatch.setattr(gargoyle_app.sys, "frozen", True, raising=False)
    assert gargoyle_app.already_running(wait=0.3) is False
    assert killed == [(os.getpid(), signal.SIGKILL)]
    monkeypatch.setattr(gargoyle_app.sys, "frozen", False)
    assert gargoyle_app.only_copy() is False  # (the mark is this copy's now)
    gargoyle_app._mutex.close()


@on_a_mac
def test_closing_the_window_leaves_it_in_the_dock(tmp_path, monkeypatch):
    pytest.importorskip("tkinter")
    import tkinter as tk

    import gargoyle_app
    monkeypatch.setenv("HOME", str(tmp_path))
    said = []
    monkeypatch.setattr(mac, "notify", said.append)
    window = tk.Tk()
    app = gargoyle_app.App(window, hidden=True)
    try:
        assert app.start_hidden
        window.update()
        app.close()
        assert window.state() == "withdrawn" and "Dock" in said[0]
        window.tk.call("::tk::mac::ReopenApplication")
        assert window.state() == "normal"
        app.to_tray.set(False)
    finally:
        app.close()  # (now it quits)
    time.sleep(0.1)
    with pytest.raises(tk.TclError):
        window.state()
