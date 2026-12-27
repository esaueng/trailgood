#!/bin/bash
# Builds TrailGood for iPhones and uploads it to App Store Connect, where it becomes a TestFlight build. After
# MadeGood's scripts/testflight. Run `tuist install && tuist generate --no-open` first.
#
# Needs in the environment, and never in this repository:
#   APPLE_TEAM_ID                  the Apple Developer team
#   APP_STORE_CONNECT_KEY_ID       an API key with the Admin role, as Apple signs with a certificate in its cloud
#   APP_STORE_CONNECT_ISSUER_ID    shown above the keys
#   APP_STORE_CONNECT_KEY_PATH     the key's .p8 file
# Optional:
#   UPLOAD=0                       only makes the .ipa, in build/testflight/export
#
# The trails and closures in the pack are as old as the pack: get a new one first (scripts/get-pack.sh).
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
for name in APPLE_TEAM_ID APP_STORE_CONNECT_KEY_ID APP_STORE_CONNECT_ISSUER_ID APP_STORE_CONNECT_KEY_PATH; do
    [ -n "${!name:-}" ] || { echo "Set $name" >&2; exit 1; }
done
[ -f "$APP_STORE_CONNECT_KEY_PATH" ] || { echo "No key at APP_STORE_CONNECT_KEY_PATH" >&2; exit 1; }
[ -f "$root/Pack/northeast-michigan.zip" ] || { echo "No pack: run scripts/get-pack.sh" >&2; exit 1; }

# A build is made of what is committed, so that a crash report can be traced to its code.
[ -z "$(git -C "$root" status --porcelain)" ] || { echo "Commit or remove your changes first" >&2; exit 1; }

# Each upload needs a higher number than the one before, so it is the time: 20261227.170512.
build=$(date -u +%Y%m%d).$((10#$(date -u +%H%M%S)))
work="$root/build/testflight"
rm -rf "$work"
mkdir -p "$work"
key=(-allowProvisioningUpdates -authenticationKeyPath "$APP_STORE_CONNECT_KEY_PATH"
    -authenticationKeyID "$APP_STORE_CONNECT_KEY_ID" -authenticationKeyIssuerID "$APP_STORE_CONNECT_ISSUER_ID")

echo "Building $build from $(git -C "$root" rev-parse --short HEAD)"
# Not signed yet: signing here would need a certificate on this Mac, or make a new one each time. The export signs.
xcodebuild archive -workspace "$root/TrailGood.xcworkspace" -scheme TrailGood -configuration Release \
    -destination 'generic/platform=iOS' -archivePath "$work/TrailGood.xcarchive" -derivedDataPath "$root/Derived/testflight" \
    CODE_SIGNING_ALLOWED=NO CURRENT_PROJECT_VERSION="$build" > "$work/archive.log" 2>&1 ||
    { grep -E 'error:|ARCHIVE' "$work/archive.log" >&2; echo "See $work/archive.log" >&2; exit 1; }

app="$work/TrailGood.xcarchive/Products/Applications/TrailGood.app"
for needed in PrivacyInfo.xcprivacy northeast-michigan.zip MapAssets; do
    [ -e "$app/$needed" ] || { echo "$needed is not in the app" >&2; exit 1; }
done

destination="upload"
[ "${UPLOAD:-1}" = 1 ] || destination="export"
cat > "$work/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key><string>app-store-connect</string>
  <key>destination</key><string>$destination</string>
  <key>teamID</key><string>$APPLE_TEAM_ID</string>
  <key>signingStyle</key><string>automatic</string>
  <key>uploadSymbols</key><true/>
  <key>manageAppVersionAndBuildNumber</key><false/>
</dict>
</plist>
PLIST
xcodebuild -exportArchive -archivePath "$work/TrailGood.xcarchive" -exportOptionsPlist "$work/ExportOptions.plist" \
    -exportPath "$work/export" "${key[@]}" > "$work/export.log" 2>&1 ||
    { grep -E 'error:|EXPORT' "$work/export.log" >&2; echo "See $work/export.log" >&2; exit 1; }
echo "$build: $destination done"
