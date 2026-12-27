#!/bin/bash
# Builds TrailGood for iPhones, with the watch app in it, and uploads it to App Store Connect, where it becomes a
# TestFlight build. After MadeGood's scripts/testflight. Run `tuist install && tuist generate --no-open` first.
#
# Needs in the environment, and never in this repository:
#   APPLE_TEAM_ID                  the Apple Developer team
#   APP_STORE_CONNECT_KEY_ID       an API key with the Admin role, as Apple signs with a certificate in its cloud
#   APP_STORE_CONNECT_ISSUER_ID    shown above the keys
#   APP_STORE_CONNECT_KEY_PATH     the key's .p8 file
# Optional:
#   UPLOAD=0                       only makes the .ipa, in build/testflight/<build>/export
#
# The trails and closures in the pack are as old as the pack: get a new one first (scripts/get-pack.sh).
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
pack="$root/Pack/northeast-michigan.zip"
for name in APPLE_TEAM_ID APP_STORE_CONNECT_KEY_ID APP_STORE_CONNECT_ISSUER_ID APP_STORE_CONNECT_KEY_PATH; do
    [ -n "${!name:-}" ] || { echo "Set $name" >&2; exit 1; }
done
[ -f "$APP_STORE_CONNECT_KEY_PATH" ] || { echo "No key at APP_STORE_CONNECT_KEY_PATH" >&2; exit 1; }
[ -f "$pack" ] || { echo "No pack: run scripts/get-pack.sh" >&2; exit 1; }

# A build is made of what is committed, so that a crash report can be traced to its code.
[ -z "$(git -C "$root" status --porcelain)" ] || { echo "Commit or remove your changes first" >&2; exit 1; }

# Each upload needs a higher number than the one before, so it is the time: 20261227.170512. Read once, as the day
# could end in between.
now=$(date -u "+%Y%m%d %H%M%S")
build="${now% *}.$((10#${now#* }))"
# A folder for each build, so that two never mix. Its archive explains the crash reports of that build.
work="$root/build/testflight/$build"
mkdir -p "$root/build/testflight"
mkdir "$work"
key=(-allowProvisioningUpdates -authenticationKeyPath "$APP_STORE_CONNECT_KEY_PATH"
    -authenticationKeyID "$APP_STORE_CONNECT_KEY_ID" -authenticationKeyIssuerID "$APP_STORE_CONNECT_ISSUER_ID")

# What went wrong, without the account: messages about signing name it.
failed() {
    grep -E "error:|$1" "$2" | sed -e "s/$APPLE_TEAM_ID/<team>/g" -e "s/$APP_STORE_CONNECT_KEY_ID/<key>/g" \
        -e "s/$APP_STORE_CONNECT_ISSUER_ID/<issuer>/g" >&2 || true
    echo "See $2, which names the account" >&2
    exit 1
}

echo "Building $build from $(git -C "$root" rev-parse --short HEAD)"
# Not signed yet: signing here would need a certificate on this Mac, or make a new one each time. The export signs.
xcodebuild archive -workspace "$root/TrailGood.xcworkspace" -scheme TrailGood -configuration Release \
    -destination 'generic/platform=iOS' -archivePath "$work/TrailGood.xcarchive" -derivedDataPath "$root/Derived/testflight" \
    CODE_SIGNING_ALLOWED=NO CURRENT_PROJECT_VERSION="$build" > "$work/archive.log" 2>&1 ||
    failed ARCHIVE "$work/archive.log"

app="$work/TrailGood.xcarchive/Products/Applications/TrailGood.app"
for needed in PrivacyInfo.xcprivacy MapAssets; do
    [ -e "$app/$needed" ] || { echo "$needed is not in the app" >&2; exit 1; }
done
cmp "$app/northeast-michigan.zip" "$pack"

# The watch app has the same trails, from the same pack, and can't use a connection.
watch="$app/Watch/TrailGoodWatch.app"
[ -e "$watch/PrivacyInfo.xcprivacy" ] || { echo "PrivacyInfo.xcprivacy is not in the watch app" >&2; exit 1; }
for file in manifest.json hikes.geojson closures.geojson ATTRIBUTION.txt; do
    unzip -p "$pack" "$file" | cmp - "$watch/Trails/$file"
done
"$root/scripts/check-watch-offline.sh" "$watch"

# The export takes what each app may do, such as saving in Health, from the signature it finds, and drops it without a
# word when there is none. So each app gets one that says so and needs no certificate. From the inside out, as signing
# the iPhone app seals the watch app too.
for signed in "$watch" "$app"; do
    entitlements="$root/Derived/Entitlements/$(basename "$signed" .app).entitlements"
    options=()
    [ ! -f "$entitlements" ] || options=(--entitlements "$entitlements")
    codesign --force --sign - --generate-entitlement-der ${options[@]+"${options[@]}"} "$signed" 2>> "$work/archive.log"
done

# Whether an app may use Health, by its signature.
can_use_health() {
    codesign -d --entitlements - --xml "$1" 2> /dev/null | plutil -extract 'com\.apple\.developer\.healthkit' raw - 2> /dev/null |
        grep -qx true
}
can_use_health "$watch" || { echo "The watch app can't use Health" >&2; exit 1; }

# First as a file, to look at what Apple would get, and only then to App Store Connect.
export_to() {
    cat > "$work/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key><string>app-store-connect</string>
  <key>destination</key><string>$1</string>
  <key>teamID</key><string>$APPLE_TEAM_ID</string>
  <key>signingStyle</key><string>automatic</string>
  <key>uploadSymbols</key><true/>
  <key>manageAppVersionAndBuildNumber</key><false/>
</dict>
</plist>
PLIST
    xcodebuild -exportArchive -archivePath "$work/TrailGood.xcarchive" -exportOptionsPlist "$work/ExportOptions.plist" \
        -exportPath "$work/$1" "${key[@]}" > "$work/$1.log" 2>&1 || failed EXPORT "$work/$1.log"
}

export_to export
unzip -q "$work/export/TrailGood.ipa" -d "$work/look"
can_use_health "$work/look/Payload/TrailGood.app/Watch/TrailGoodWatch.app" ||
    { echo "Signing took Health from the watch app" >&2; exit 1; }
rm -r "$work/look"
[ "${UPLOAD:-1}" = 1 ] || { echo "$build: export done"; exit 0; }
export_to upload
echo "$build: upload done"
