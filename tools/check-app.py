"""Fails when a built Just Maple.app lacks something App Store Connect or App Review needs."""

import plistlib
import sys
from pathlib import Path

app = Path(sys.argv[1])
mac = (app / "Contents").is_dir()
resources = app / "Contents/Resources" if mac else app
info = plistlib.loads((app / ("Contents/Info.plist" if mac else "Info.plist")).read_bytes())
problems = []

manifest = resources / "PrivacyInfo.xcprivacy"
if not manifest.is_file():
    problems.append("no privacy manifest (PrivacyInfo.xcprivacy)")
else:
    used = {entry["NSPrivacyAccessedAPIType"] for entry in plistlib.loads(manifest.read_bytes())["NSPrivacyAccessedAPITypes"]}
    for name in ("UserDefaults", "FileTimestamp"):
        if f"NSPrivacyAccessedAPICategory{name}" not in used:
            problems.append(f"the privacy manifest does not declare {name}")
for key in ("CFBundleShortVersionString", "NSMicrophoneUsageDescription", "NSUbiquitousContainers"):
    if not info.get(key):
        problems.append(f"Info.plist has no {key}")
# iPhone builds name the icon inside CFBundleIcons, Mac builds at the top.
icon = info if mac else info.get("CFBundleIcons", {}).get("CFBundlePrimaryIcon", {})
if not icon.get("CFBundleIconName"):
    problems.append("Info.plist names no app icon")
if info.get("CFBundleIdentifier") != "app.justmaple.JustMaple":
    problems.append(f"the bundle ID is {info.get('CFBundleIdentifier')}")
if not list(resources.rglob("NotebookEditor/editor.js")):
    problems.append("the page editor is missing")

if problems:
    sys.exit("error: " + "; ".join(problems))
print(f"{app.name} {info['CFBundleShortVersionString']}: ready for App Store Connect")
