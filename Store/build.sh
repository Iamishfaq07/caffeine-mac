#!/bin/bash
# Builds the App Store edition, .build/store/Caffeine Cup.app. Needs Xcode.
#
#   bash Store/build.sh              # sandboxed test build that runs on this Mac
#   bash Store/build.sh package      # also makes the signed .pkg for App Store Connect (TEAM_ID must be set)
#   bash Store/build.sh upload       # sends it to App Store Connect instead; the app must exist there first
set -euo pipefail
cd "$(dirname "$0")/.."

name="Caffeine Cup"
id="com.iamishfaq07.caffeinecup"
out=.build/store
app="$out/$name.app"
rm -rf "$out"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"

for arch in arm64 x86_64; do
  swiftc -O -D STORE -parse-as-library -target "$arch-apple-macos12.0" Sources/*.swift -o "$out/$arch" &
  pids+=($!)
done
for pid in "${pids[@]}"; do wait "$pid"; done
lipo -create "$out/arm64" "$out/x86_64" -output "$app/Contents/MacOS/Caffeine"
cp Resources/AppIcon.icns Store/PrivacyInfo.xcprivacy "$app/Contents/Resources/"

plist="$app/Contents/Info.plist"
cp Resources/Info.plist "$plist"
set_key() { plutil -replace "$1" "-$2" "$3" "$plist"; }
set_key CFBundleName string "$name"
set_key CFBundleDisplayName string "$name"
set_key CFBundleIdentifier string "$id"
set_key LSApplicationCategoryType string public.app-category.utilities
set_key ITSAppUsesNonExemptEncryption bool NO
# What Xcode would add; App Store Connect checks which SDK an app was built with.
set_key CFBundleSupportedPlatforms json '["MacOSX"]'
set_key DTPlatformName string macosx
set_key DTPlatformVersion string "$(xcrun --sdk macosx --show-sdk-version)"
set_key DTSDKName string "macosx$(xcrun --sdk macosx --show-sdk-version)"
set_key DTSDKBuild string "$(xcrun --sdk macosx --show-sdk-build-version)"
set_key DTPlatformBuild string "$(xcrun --sdk macosx --show-sdk-build-version)"
xcode="$(dirname "$(xcode-select -p)")"
set_key DTXcode string "$(plutil -extract DTXcode raw "$xcode/Info.plist")"
set_key DTXcodeBuild string "$(plutil -extract ProductBuildVersion raw "$xcode/version.plist")"
set_key BuildMachineOSBuild string "$(sw_vers -buildVersion)"

codesign --force --sign - --entitlements Store/Caffeine.entitlements "$app"
echo "Built $app"
case "${1:-}" in
  package) destination=export ;;
  upload) destination=upload ;;
  *) exit 0 ;;
esac

: "${TEAM_ID:?Set TEAM_ID to your Apple Developer team ID}"
archive="$out/Caffeine.xcarchive"
mkdir -p "$archive/Products/Applications"
cp -R "$app" "$archive/Products/Applications/"
python3 -I - "$plist" "$archive/Info.plist" "$out/options.plist" "$name" "$TEAM_ID" "$destination" <<'PY'
import datetime, plistlib, sys
source, archive, options, name, team, destination = sys.argv[1:]
with open(source, "rb") as file:
    app = plistlib.load(file)
with open(archive, "wb") as file:
    plistlib.dump({
        "ArchiveVersion": 2, "CreationDate": datetime.datetime.now(), "Name": name, "SchemeName": name,
        "ApplicationProperties": {
            "ApplicationPath": f"Applications/{name}.app", "Architectures": ["arm64", "x86_64"],
            "SigningIdentity": "", "Team": team,
            **{key: app[key] for key in ("CFBundleIdentifier", "CFBundleShortVersionString", "CFBundleVersion")},
        },
    }, file)
with open(options, "wb") as file:
    plistlib.dump({"method": "app-store-connect", "destination": destination, "teamID": team, "signingStyle": "automatic"}, file)
PY
xcodebuild -exportArchive -archivePath "$archive" -exportOptionsPlist "$out/options.plist" -exportPath "$out/package" \
  -allowProvisioningUpdates
[ "$destination" = upload ] || ls "$out/package"
