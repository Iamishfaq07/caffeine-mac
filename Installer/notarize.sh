#!/bin/bash
# Makes the Caffeine.dmg that goes into a release: signed with a Developer ID and notarized by Apple.
#
#   SIGN_IDENTITY="Developer ID Application: Name (TEAMID)" bash Installer/notarize.sh
#
# Needs Xcode, signed in to the team's Apple account (Xcode > Settings > Accounts). No password is stored here.
set -euo pipefail
cd "$(dirname "$0")/.."
: "${SIGN_IDENTITY:?Set SIGN_IDENTITY. List yours with: security find-identity -v -p codesigning}"
export SIGN_IDENTITY

UNIVERSAL=1 bash build.sh

# Xcode only uploads archives, so wrap the app in one.
work=.build/notarize
archive="$work/Caffeine.xcarchive"
mkdir -p "$archive/Products/Applications"
cp -R Caffeine.app "$archive/Products/Applications/"
python3 -I - "$archive/Info.plist" "$work/options.plist" <<'PY'
import datetime, os, plistlib, re, sys
with open("Resources/Info.plist", "rb") as file:
    app = plistlib.load(file)
identity = os.environ["SIGN_IDENTITY"]
team = re.search(r"\((\w+)\)$", identity)
assert team, "SIGN_IDENTITY should end with the team ID in brackets"
with open(sys.argv[1], "wb") as file:
    plistlib.dump({
        "ArchiveVersion": 2, "CreationDate": datetime.datetime.now(), "Name": "Caffeine", "SchemeName": "Caffeine",
        "ApplicationProperties": {
            "ApplicationPath": "Applications/Caffeine.app", "Architectures": ["arm64", "x86_64"],
            "SigningIdentity": identity, "Team": team[1],
            **{key: app[key] for key in ("CFBundleIdentifier", "CFBundleShortVersionString", "CFBundleVersion")},
        },
    }, file)
with open(sys.argv[2], "wb") as file:
    plistlib.dump({"method": "developer-id", "destination": "upload", "teamID": team[1],
                   "signingStyle": "manual", "signingCertificate": "Developer ID Application"}, file)
PY
xcodebuild -exportArchive -archivePath "$archive" -exportOptionsPlist "$work/options.plist" \
  -exportPath "$work/upload" > "$work/upload.log" 2>&1 || { tail -20 "$work/upload.log"; exit 1; }

echo "Uploaded. Waiting for Apple, usually a few minutes..."
for _ in $(seq 60); do
  xcodebuild -exportNotarizedApp -archivePath "$archive" -exportPath "$work/done" > "$work/status.log" 2>&1 && break
  sleep 20
done
[ -d "$work/done/Caffeine.app" ] || { echo "Not notarized:"; tail -20 "$work/status.log"; exit 1; }

rm -rf Caffeine.app
cp -R "$work/done/Caffeine.app" .
xcrun stapler validate Caffeine.app
spctl --assess --verbose=2 Caffeine.app
bash Installer/make-dmg.sh
