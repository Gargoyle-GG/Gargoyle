"""What the Gargoyle app does differently on a Mac (the rest of the app is the same code).

- The account token is encrypted with a key kept in your login Keychain (config.py).
- There's no tray: closing the window leaves the app in the Dock, still syncing, and
  clicking its Dock icon opens the window again.
- Notifications go through macOS's own osascript.
- "Update now" swaps Gargoyle.app for the one in the signed disk image (self_update.py).

Only macOS's own command line tools are used, each by its full path.
"""
import os
import shutil
import subprocess
import sys
import tempfile
import threading
import time
from pathlib import Path

from cryptography.fernet import Fernet, InvalidToken

MAC = sys.platform == "darwin"
SECURITY = "/usr/bin/security"
HDIUTIL = "/usr/bin/hdiutil"
DITTO = "/usr/bin/ditto"
OSASCRIPT = "/usr/bin/osascript"
APP = "Gargoyle.app"

# ---- The token's key, in the login Keychain ----

SERVICE, ACCOUNT = "Gargoyle app", "settings key"
NOT_FOUND = 44  # (security's answer when there's no such item)
ASK_AGAIN = 60  # seconds before a Keychain that said no is asked again (it may show a question each time)

_key = None
_refused = 0
_lock = threading.Lock()


def _security(args, text=None):
    return subprocess.run([SECURITY, *args], input=text, capture_output=True, text=True, timeout=60)


def _find():
    """The key in the Keychain, or None if there isn't one. OSError if the Keychain won't say."""
    answer = _security(["find-generic-password", "-a", ACCOUNT, "-s", SERVICE, "-w"])
    if answer.returncode == NOT_FOUND:
        return None
    if answer.returncode != 0 or not answer.stdout.strip():
        raise OSError("the Keychain didn't give the app its key")
    return answer.stdout.strip()


def keychain_key(create=False):
    """The key the token is encrypted with. With `create`, made if there isn't one yet (never
    over one the Keychain merely wouldn't show)."""
    global _key, _refused
    with _lock:
        if _key:
            return _key
        if not create and time.time() - _refused < ASK_AGAIN:
            raise OSError("the Keychain didn't give the app its key")
        try:
            key = _find()
            if key is None and create:
                key = Fernet.generate_key().decode()
                # (on its input, not its command line, which other programs could see)
                _security(["-i"], f'add-generic-password -a "{ACCOUNT}" -s "{SERVICE}" -w "{key}"\n')
                if _find() != key:  # (security -i doesn't say whether it worked)
                    raise OSError("the Keychain didn't keep the app's key")
            if key is None:
                raise OSError("the app's key isn't in the Keychain")
        except (OSError, subprocess.SubprocessError) as exc:
            _refused = time.time()
            raise OSError(str(exc)) from None
        _key = key
        return key


def protect(data):
    return Fernet(keychain_key(create=True)).encrypt(data)


def unprotect(data):
    try:
        return Fernet(keychain_key()).decrypt(data)
    except InvalidToken:
        raise OSError("the token was encrypted with another key") from None


# ---- Notifications ----

def notify(text):
    """A macOS notification (the text is handed over as data, never as part of the script)."""
    script = ["-e", "on run argv", "-e", 'display notification (item 1 of argv) with title "Gargoyle"', "-e", "end run"]

    def show():
        try:
            subprocess.run([OSASCRIPT, *script, text], capture_output=True, timeout=30)
        except (OSError, subprocess.SubprocessError):
            pass
    threading.Thread(target=show, daemon=True).start()


# ---- Updating ----

def bundle(executable=None):
    """The installed Gargoyle.app this is running from, or None: run from the source code, from
    the disk image, or from where macOS runs a downloaded app that was never moved to
    Applications (a read-only copy that's gone afterwards)."""
    if not getattr(sys, "frozen", False):
        return None
    path = Path(executable or sys.executable)
    if len(path.parents) < 3 or path.parents[2].suffix != ".app":  # (….app/Contents/MacOS/Gargoyle)
        return None
    if "AppTranslocation" in path.parts or path.as_posix().startswith("/Volumes/Gargoyle"):
        return None
    return path.parents[2]


# Waits for this app ($1) to close, puts the new one ($3) in its place ($2) and opens it. If
# that can't be done, the old one ($4, while it's moved aside) goes back.
SWAP = """n=0
while kill -0 "$1" 2>/dev/null; do
  n=$((n+1))
  [ "$n" -gt 150 ] && exit 1
  sleep 0.2
done
if mv "$2" "$4"; then
  if mv "$3" "$2"; then rm -rf "$4"; else mv "$4" "$2"; fi
fi
rm -rf "$3"
open "$2"
"""


def install(image, launch=None, run=subprocess.run):
    """Takes the new Gargoyle.app out of the (already checked) disk image, next to this one, and
    starts the swap, which waits for this app to close."""
    from addon_install import InstallError
    app = bundle()
    if app is None:
        raise InstallError("Gargoyle has to be in your Applications folder to update itself")
    new, old = app.with_name(".Gargoyle-new.app"), app.with_name(".Gargoyle-old.app")
    mount = Path(tempfile.mkdtemp(prefix="gargoyle-"))
    try:
        for leftover in (new, old):  # (from an update that was cut short)
            if leftover.exists():
                shutil.rmtree(leftover)
        run([HDIUTIL, "attach", str(image), "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", str(mount)],
            check=True, capture_output=True, timeout=120)
        try:
            run([DITTO, str(mount / APP), str(new)], check=True, capture_output=True, timeout=120)
        finally:
            run([HDIUTIL, "detach", str(mount), "-force"], capture_output=True, timeout=60)
    except (OSError, subprocess.SubprocessError) as exc:
        shutil.rmtree(new, ignore_errors=True)
        raise InstallError(f"the new version couldn't be put next to this one ({exc.__class__.__name__})") from None
    finally:
        try:
            mount.rmdir()
        except OSError:
            pass
    (launch or subprocess.Popen)(["/bin/sh", "-c", SWAP, "gargoyle-update", str(os.getpid()), str(app), str(new), str(old)],
                                 close_fds=True, start_new_session=True, stdin=subprocess.DEVNULL,
                                 stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
