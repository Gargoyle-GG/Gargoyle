"""Builds a Gargoyle release into dist/: the addons' zips (Gargoyle; Gargoyle Damage
Tooltips, which the app installs when it's ticked; and the Data Collector, which it installs
for Gargoyle's helpers once they've entered a helper code), the app's installer, and
versions.json (what the app reads to find updates). GitHub runs this from the public source
code for every release (.github/workflows/release.yml), so anyone can see exactly what the
downloads are made from.

    python helper/build.py --tag v1.9.0-addon1.0.3-tips1.0.3-col1.0.3-dun1.0.3-loot1.0.3-fish1.0.0-cncl1.0.0     (everything)
    python helper/build.py --addon                               (just the addon zips)

The app is packaged with PyInstaller as a folder with GargoyleApp.exe in it (a single-file
exe is slower to start and more often mistaken for malware by antivirus programs), then
turned into GargoyleSetup.exe by Inno Setup 6 (helper/installer.iss).

The Mac app is built on a Mac, on its own, and handed to the release's build:

    python helper/build.py --mac                                 (Gargoyle.app, in Gargoyle.dmg)
    python helper/build.py --tag v... --dmg mac/Gargoyle.dmg     (everything, with that one)

A release can go out without it (if building it didn't work): versions.json then has no "mac".

A release also needs each addon's manifest and signature in release/ (addon-manifest.json
and .sig, tooltips-manifest.json and .sig, collector-manifest.json and .sig), made and signed with Gargoyle's release key
before the release is tagged (helper/signing.py). The build stops unless each manifest is
exactly the addon it just built and the signature checks out against the key in
helper/version.py, so a release can't go out with an addon the key didn't sign.
"""
import argparse
import hashlib
import json
import os
import plistlib
import re
import shutil
import subprocess
import sys
import time
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
HELPER = ROOT / "helper"
sys.path.insert(0, str(HELPER))
import signing  # noqa: E402
ADDON_FOLDERS = ROOT / "addon"
ADDON = ADDON_FOLDERS / "Gargoyle"
OUT = ROOT / "dist"
WORK = ROOT / "build"
ADDON_ZIP = "Gargoyle-addon.zip"
SETUP = "GargoyleSetup.exe"
DMG = "Gargoyle.dmg"
# The addons in a release: versions.json's key for each, its folder, and its zip.
ADDONS = {"addon": ("Gargoyle", ADDON_ZIP), "tooltips": ("Gargoyle_Tooltips", "Gargoyle_Tooltips-addon.zip"),
          "collector": ("Gargoyle_Collector", "Gargoyle_Collector-addon.zip"),
          "dungeons": ("Gargoyle_Dungeons", "Gargoyle_Dungeons-addon.zip"),
          "loot": ("Gargoyle_Loot", "Gargoyle_Loot-addon.zip"),
          "fishing": ("Gargoyle_Fishing", "Gargoyle_Fishing-addon.zip"),
          "council": ("Gargoyle_Council", "Gargoyle_Council-addon.zip")}

VERSION_INFO = """VSVersionInfo(
  ffi=FixedFileInfo(filevers={nums}, prodvers={nums}),
  kids=[StringFileInfo([StringTable('040904B0', [
    StringStruct('CompanyName', 'Gargoyle'), StringStruct('FileDescription', 'Gargoyle app'),
    StringStruct('FileVersion', '{version}'), StringStruct('InternalName', 'GargoyleApp'),
    StringStruct('OriginalFilename', 'GargoyleApp.exe'), StringStruct('ProductName', 'Gargoyle'),
    StringStruct('ProductVersion', '{version}')])]),
    VarFileInfo([VarStruct('Translation', [1033, 1200])])]
)
"""


def addon_version(key="addon"):
    name = ADDONS[key][0]
    toc = (ADDON_FOLDERS / name / f"{name}.toc").read_text(encoding="utf-8")
    return re.search(r"^##\s*Version:\s*(\S+)", toc, re.M).group(1)


def app_version():
    return re.search(r'APP_VERSION = "([^"]+)"', (HELPER / "version.py").read_text(encoding="utf-8")).group(1)


def release_tag():
    # (Apps from 1.8.0 read tags of up to 100 letters; older ones only up to 60, which this is longer
    # than since Gargoyle Fishing, so those find no updates and need the app downloaded again.)
    return (f"v{app_version()}-addon{addon_version()}-tips{addon_version('tooltips')}-col{addon_version('collector')}"
            f"-dun{addon_version('dungeons')}-loot{addon_version('loot')}-fish{addon_version('fishing')}"
            f"-cncl{addon_version('council')}")


def entry(path, version):
    data = path.read_bytes()
    return {"version": version, "file": path.name, "size": len(data), "sha256": hashlib.sha256(data).hexdigest()}


def addon_files(key="addon"):
    """{"Gargoyle/...": bytes} for every file of an addon, as released (signing.normalized)."""
    folder_name = ADDONS[key][0]
    folder = ADDON_FOLDERS / folder_name
    files = {}
    for path in sorted(folder.rglob("*")):
        if path.is_file() and "__pycache__" not in path.parts:
            name = f"{folder_name}/{path.relative_to(folder).as_posix()}"
            files[name] = signing.normalized(name, path.read_bytes())
    return files


def addon_manifest(tag, key="addon"):
    """An addon's manifest for a release (what gets signed)."""
    return signing.manifest(tag, addon_version(key), addon_files(key))


def check_signed(tag):
    """The release's signed manifests, checked against the addons and the release key:
    {key: (manifest, signature)}."""
    from version import ADDON_SIGNING_KEY
    folder = ROOT / "release"
    signed = {}
    for key in ADDONS:
        manifest, signature_file = signing.MANIFESTS[key]
        try:
            # (as signed: "\n" line endings, whatever a checkout did to them)
            body = (folder / manifest).read_bytes().replace(b"\r\n", b"\n")
            signature = (folder / signature_file).read_bytes()
        except OSError:
            sys.exit(f"No signed {manifest} in release/: tag releases with tools/publish_public.py --release.")
        if body != addon_manifest(tag, key):
            sys.exit(f"release/{manifest} isn't the {ADDONS[key][0]} addon in this code at this tag.")
        try:
            signing.verify(body, signature, ADDON_SIGNING_KEY)
        except signing.SignatureError as exc:
            sys.exit(f"The {manifest} signature doesn't check out: {exc}.")
        signed[key] = (body, signature)
    return signed


def build_addon(out=OUT, key="addon"):
    """Zips an addon so it unzips as Gargoyle/... (files in a fixed order with fixed dates,
    so the same code gives the same zip)."""
    out.mkdir(parents=True, exist_ok=True)
    target = out / ADDONS[key][1]
    with zipfile.ZipFile(target, "w", zipfile.ZIP_DEFLATED) as z:
        for name, data in addon_files(key).items():
            info = zipfile.ZipInfo(name, (2026, 1, 1, 0, 0, 0))
            info.compress_type = zipfile.ZIP_DEFLATED
            z.writestr(info, data)
    print(f"{target.name}: {target.stat().st_size // 1024} KB")
    return target


def find_iscc():
    """Inno Setup's compiler (installed for everyone, per user by winget, or named in ISCC)."""
    places = [os.environ.get("ISCC", ""),
              str(Path(os.environ.get("ProgramFiles(x86)", "")) / "Inno Setup 6" / "ISCC.exe"),
              str(Path(os.environ.get("ProgramFiles", "")) / "Inno Setup 6" / "ISCC.exe"),
              str(Path(os.environ.get("LOCALAPPDATA", "")) / "Programs" / "Inno Setup 6" / "ISCC.exe")]
    return next((p for p in places if p and Path(p).is_file()), None)


def build_app(out=OUT):
    version = app_version()
    iscc = find_iscc()
    if not iscc:
        sys.exit("Inno Setup 6 isn't installed (winget install JRSoftware.InnoSetup), so the installer can't be built.")
    shutil.rmtree(WORK, ignore_errors=True)
    WORK.mkdir(parents=True)
    # The exe's Properties > Details (name, version), as Windows shows them.
    nums = tuple((list(map(int, version.split("."))) + [0, 0, 0, 0])[:4])
    (WORK / "version_info.txt").write_text(VERSION_INFO.format(nums=nums, version=version), encoding="utf-8")
    subprocess.run([sys.executable, "-m", "PyInstaller", "--noconfirm", "--clean", "--windowed", "--onedir",
                    "--name", "GargoyleApp", "--distpath", str(WORK / "dist"), "--workpath", str(WORK / "work"),
                    "--specpath", str(WORK), "--paths", str(HELPER),
                    "--icon", str(HELPER / "assets" / "gargoyle.ico"),
                    "--version-file", str(WORK / "version_info.txt"),
                    "--add-data", f"{HELPER / 'assets'};assets",
                    "--hidden-import", "pystray._win32",
                    str(HELPER / "gargoyle_app.py")], check=True)
    subprocess.run([iscc, "/Q", f"/DAppVersion={version}", f"/DSource={WORK / 'dist' / 'GargoyleApp'}",
                    f"/O{out}", str(HELPER / "installer.iss")], check=True)
    target = out / SETUP
    print(f"{target.name}: {target.stat().st_size // 1024} KB")
    return target


def build_mac(out=OUT):
    """Gargoyle.app (for Apple's own chips) in a disk image, with a link to Applications to drag it
    to. Needs a Mac. It's signed "ad hoc": enough for macOS to run it, but not by a
    registered Apple developer, so macOS asks before opening it the first time."""
    if sys.platform != "darwin":
        sys.exit("The Mac app can only be built on a Mac (GitHub's do it: .github/workflows/release.yml).")
    version = app_version()
    shutil.rmtree(WORK, ignore_errors=True)
    WORK.mkdir(parents=True)
    out.mkdir(parents=True, exist_ok=True)
    subprocess.run([sys.executable, "-m", "PyInstaller", "--noconfirm", "--clean", "--windowed", "--onedir",
                    "--name", "Gargoyle", "--distpath", str(WORK / "dist"), "--workpath", str(WORK / "work"),
                    "--specpath", str(WORK), "--paths", str(HELPER),
                    "--icon", str(HELPER / "assets" / "gargoyle.icns"),
                    "--osx-bundle-identifier", "gg.gargoyle.app",
                    "--add-data", f"{HELPER / 'assets'}:assets",
                    str(HELPER / "gargoyle_app.py")], check=True)
    app = WORK / "dist" / "Gargoyle.app"
    # Its version, as Finder shows it. (The signature covers this file, so it's signed again.)
    info = app / "Contents" / "Info.plist"
    details = plistlib.loads(info.read_bytes())
    details.update(CFBundleShortVersionString=version, CFBundleVersion=version)
    info.write_bytes(plistlib.dumps(details))
    subprocess.run(["codesign", "--force", "--deep", "--sign", "-", str(app)], check=True)
    subprocess.run(["codesign", "--verify", "--deep", "--strict", str(app)], check=True)
    # Does it open? (With an empty home folder, so nobody's own settings are touched.)
    home = WORK / "home"
    home.mkdir()
    said = subprocess.run([str(app / "Contents" / "MacOS" / "Gargoyle"), "--check"], capture_output=True, text=True,
                          timeout=120, env={**os.environ, "HOME": str(home)})
    if "Gargoyle opens" not in said.stdout:
        sys.exit(f"The Mac app was built, but doesn't open:\n{said.stdout}\n{said.stderr}")
    folder = WORK / "dmg"
    folder.mkdir()
    shutil.copytree(app, folder / "Gargoyle.app", symlinks=True)
    (folder / "Applications").symlink_to("/Applications")
    target = out / DMG
    for attempt in range(3):  # (macOS sometimes says a new image is busy)
        if subprocess.run(["hdiutil", "create", "-volname", "Gargoyle", "-srcfolder", str(folder), "-ov",
                           "-format", "UDZO", str(target)]).returncode == 0:
            break
        time.sleep(5)
    else:
        sys.exit("The disk image couldn't be made.")
    print(f"{target.name}: {target.stat().st_size // 1024} KB")
    return target


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--tag", help="the release's tag (normally made from the app's and addon's versions)")
    parser.add_argument("--addon", action="store_true", help="only zip the addon")
    parser.add_argument("--mac", action="store_true", help="only build the Mac app (on a Mac)")
    parser.add_argument("--dmg", help="the Mac app's disk image, built before, to put in the release (if it's there)")
    args = parser.parse_args()
    if args.mac:
        build_mac()
        return
    shutil.rmtree(OUT, ignore_errors=True)
    zips = {key: build_addon(key=key) for key in ADDONS}
    if args.addon:
        return
    tag = args.tag or release_tag()
    if tag != release_tag():
        sys.exit(f"The tag {tag} doesn't match the versions in the code ({release_tag()}).")
    for key, (body, signature) in check_signed(tag).items():
        manifest, signature_file = signing.MANIFESTS[key]
        (OUT / manifest).write_bytes(body)
        (OUT / signature_file).write_bytes(signature)
    setup = build_app()
    versions = {"tag": tag, **{key: entry(path, addon_version(key)) for key, path in zips.items()},
                "app": entry(setup, app_version())}
    if args.dmg and Path(args.dmg).is_file():
        versions["mac"] = entry(Path(shutil.copy2(args.dmg, OUT / DMG)), app_version())
    elif args.dmg:
        print("No Mac app: this release goes out without it.")
    (OUT / "versions.json").write_text(json.dumps(versions, indent=1), encoding="utf-8")
    print(json.dumps(versions, indent=1))


if __name__ == "__main__":
    main()
