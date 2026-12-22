"""Starting the Gargoyle app with Windows, or when you log in to your Mac (off unless you turn
it on in the app).

It's the usual per-user way. On Windows: a "Gargoyle" entry in HKEY_CURRENT_USER's Run list,
which Windows' Task Manager also shows under Startup. On a Mac: a small file in your own
Library/LaunchAgents, which System Settings also shows under Login Items. No admin rights,
nothing system-wide. Started that way, the app opens quietly, without its window (--tray).
"""
import os
import plistlib
import sys
from pathlib import Path

import mac

RUN_KEY = r"Software\Microsoft\Windows\CurrentVersion\Run"
ENTRY = "Gargoyle"
AGENT = "gg.gargoyle.app"  # (the Mac's name for it)

try:
    import winreg
except ImportError:  # (not Windows)
    winreg = None


def command():
    """What Windows runs at sign-in: the app, in the tray."""
    if getattr(sys, "frozen", False):  # (the packaged GargoyleApp.exe)
        return f'"{sys.executable}" --tray'
    python = Path(sys.executable)
    windowless = python.with_name("pythonw.exe")  # (no console window from source)
    script = Path(__file__).resolve().with_name("gargoyle_app.py")
    return f'"{windowless if windowless.is_file() else python}" "{script}" --tray'


def agent_file():
    return Path.home() / "Library" / "LaunchAgents" / f"{AGENT}.plist"


def agent():
    """What macOS runs at login: the app, without its window."""
    program = [sys.executable]
    if not getattr(sys, "frozen", False):
        program.append(str(Path(__file__).resolve().with_name("gargoyle_app.py")))
    # (AbandonProcessGroup: an update started by the app outlives it)
    return {"Label": AGENT, "ProgramArguments": program + ["--tray"], "RunAtLoad": True,
            "ProcessType": "Interactive", "AbandonProcessGroup": True}


def available():
    if mac.MAC:  # (not from the disk image or Downloads: that copy won't be there at the next login)
        return not getattr(sys, "frozen", False) or mac.bundle() is not None
    return winreg is not None


def enabled():
    if mac.MAC:
        return agent_file().is_file()
    if winreg is None:
        return False
    try:
        with winreg.OpenKey(winreg.HKEY_CURRENT_USER, RUN_KEY) as key:
            winreg.QueryValueEx(key, ENTRY)
        return True
    except OSError:
        return False


def set_enabled(on):
    if mac.MAC:
        _set_agent(on)
        return
    if winreg is None:
        return
    with winreg.CreateKey(winreg.HKEY_CURRENT_USER, RUN_KEY) as key:
        if on:
            winreg.SetValueEx(key, ENTRY, 0, winreg.REG_SZ, command())
        else:
            try:
                winreg.DeleteValue(key, ENTRY)
            except FileNotFoundError:
                pass


def _set_agent(on):
    path = agent_file()
    if not on:
        path.unlink(missing_ok=True)
        return
    wanted = plistlib.dumps(agent())
    try:
        if path.read_bytes() == wanted:  # (macOS tells you about a login item each time it's written)
            return
    except OSError:
        pass
    path.parent.mkdir(parents=True, exist_ok=True)
    temp = path.with_suffix(".tmp")
    temp.write_bytes(wanted)
    os.replace(temp, path)


def refresh():
    """If it's on, point it at this copy of the app (in case the app was moved or updated)."""
    if available() and enabled():
        try:
            set_enabled(True)
        except OSError:
            if not mac.MAC:
                raise
