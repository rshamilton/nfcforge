#!/usr/bin/env python3
"""Check that the App Store version being prepared has every screenshot size Apple requires.

Run from the repo root before pressing Submit for Review (or before submitting via the API):
    python3 scripts/check-screenshots.py

The devices come from the FreeNFC target's Release TARGETED_DEVICE_FAMILY ("1" = iPhone,
"2" = iPad). NFC Forge is iPhone-only: XcodeGen gives iOS app targets "1,2" unless project.yml
sets it on the target, and an iPad-capable build makes App Store Connect refuse to submit
without 13-inch iPad screenshots. Exits 1 if the target includes iPad or a size is missing.
Uses the ~/.appstoreconnect/bin/asc helper (GET requests only).
"""
import json
import os
import re
import subprocess
import sys

BUNDLE_ID = "com.ryan.freenfc"
ASC = os.path.expanduser("~/.appstoreconnect/bin/asc")
# Apple accepts one of these per device; the first is what scripts/compose-screenshots.swift makes.
REQUIRED = {
    "1": ("iPhone 6.9\"", {"APP_IPHONE_67", "APP_IPHONE_69"}),
    "2": ("iPad 13\"", {"APP_IPAD_PRO_3GEN_129", "APP_IPAD_PRO_129"}),
}


def get(path):
    out = subprocess.check_output([ASC, "GET", path], text=True)
    return json.loads(out)


def device_families():
    settings = subprocess.check_output(
        ["xcodebuild", "-project", "FreeNFC.xcodeproj", "-target", "FreeNFC",
         "-configuration", "Release", "-showBuildSettings"], text=True, stderr=subprocess.DEVNULL)
    match = re.search(r"^\s*TARGETED_DEVICE_FAMILY = (.+)$", settings, re.M)
    return [f.strip() for f in match.group(1).split(",")] if match else ["1"]


def main():
    families = device_families()
    if "2" in families:
        sys.exit("The FreeNFC target builds for iPad (TARGETED_DEVICE_FAMILY includes 2). NFC Forge is "
                 "iPhone-only: set TARGETED_DEVICE_FAMILY: \"1\" in project.yml under the target's "
                 "settings, run xcodegen generate, and upload a new build.")
    app = get(f"/v1/apps?filter[bundleId]={BUNDLE_ID}")["data"][0]
    versions = get(f"/v1/apps/{app['id']}/appStoreVersions?filter[platform]=IOS"
                   "&filter[appStoreState]=PREPARE_FOR_SUBMISSION,DEVELOPER_REJECTED,REJECTED,METADATA_REJECTED")["data"]
    if not versions:
        sys.exit("No version waiting to be submitted.")
    version = versions[0]
    print(f"Version {version['attributes']['versionString']}, device families {','.join(families)}")

    primary_locale = app["attributes"].get("primaryLocale", "en-US")
    problems = []
    for loc in get(f"/v1/appStoreVersions/{version['id']}/appStoreVersionLocalizations")["data"]:
        locale = loc["attributes"]["locale"]
        sets = get(f"/v1/appStoreVersionLocalizations/{loc['id']}/appScreenshotSets?include=appScreenshots")["data"]
        counts = {s["attributes"]["screenshotDisplayType"]: len(s["relationships"]["appScreenshots"]["data"]) for s in sets}
        for family in families:
            if family not in REQUIRED:
                continue
            name, types = REQUIRED[family]
            have = max((counts.get(t, 0) for t in types), default=0)
            status = f"{have} screenshots" if have else "none"
            print(f"  {locale:6} {name:10} {status}")
            # Other languages fall back to the primary language's screenshots.
            if not have and locale == primary_locale:
                problems.append(f"{locale}: no {name} screenshots")
    if problems:
        print("\nMISSING (App Store Connect will refuse to submit):")
        for p in problems:
            print("  " + p)
        print("Make them with: swift scripts/compose-screenshots.swift scripts/screenshots.json Screenshots/final")
        sys.exit(1)
    print("\nAll required screenshot sizes are present.")


if __name__ == "__main__":
    main()
