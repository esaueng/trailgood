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
# HealthKit has to be on for both app IDs, app.trailgood and app.trailgood.watchkitapp (developer.apple.com, Identifiers),
# and Associated Domains for the first, or Apple gives no profile for them.
#
# Get new trails and closures first (scripts/get-pack.sh). The app gets newer ones by itself, but someone who installs it
# without a connection has only these.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
pack="$root/Pack/Trails"
for name in APPLE_TEAM_ID APP_STORE_CONNECT_KEY_ID APP_STORE_CONNECT_ISSUER_ID APP_STORE_CONNECT_KEY_PATH; do
    [ -n "${!name:-}" ] || { echo "Set $name" >&2; exit 1; }
done
[ -f "$APP_STORE_CONNECT_KEY_PATH" ] || { echo "No key at APP_STORE_CONNECT_KEY_PATH" >&2; exit 1; }
[ -f "$pack/index-1.json" ] || { echo "No trails: run scripts/get-pack.sh" >&2; exit 1; }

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
diff -r "$app/Trails" "$pack"
# The maps of the regions are downloaded, and a test edition must never get to people.
[ -z "$(find "$app" -name 'basemap-*' -o -name 'terrain-*')" ] || { echo "A regional map is in the app" >&2; exit 1; }

# The watch app has the same edition, without the coarse map.
watch="$app/Watch/TrailGoodWatch.app"
[ -e "$watch/PrivacyInfo.xcprivacy" ] || { echo "PrivacyInfo.xcprivacy is not in the watch app" >&2; exit 1; }
diff -r --exclude='overview-*' "$watch/Trails" "$pack"
[ -z "$(find "$watch" -name 'overview-*')" ] || { echo "The coarse map is in the watch app, which has no use for it" >&2; exit 1; }

# The export gives each app the rights it finds in its signature, so without one it would lose Apple Health. These
# signatures name nobody and only carry them. Xcode can't make them itself without a profile. From the inside out, as
# the signature of the iPhone app seals the watch app too.
rights="$root/Derived/Entitlements"
for framework in "$app"/Frameworks/*; do codesign --force --sign - "$framework"; done
codesign --force --sign - --generate-entitlement-der --entitlements "$rights/TrailGoodWatch.entitlements" "$watch"
codesign --force --sign - --generate-entitlement-der --entitlements "$rights/TrailGood.entitlements" "$app"

# info <app> <key>: a list has its values one after the other.
info() { plutil -extract "$2" json -o - "$1/Info.plist" 2> /dev/null || plutil -extract "$2" raw "$1/Info.plist"; }

# check_rights <iPhone app> <what to look at when it fails>
# Whether both apps may use Apple Health, links to a trail open the iPhone app, it may ask for a sign-in with Apple, and the watch app is the one that belongs
# to the iPhone app, goes on during a workout, and can't use a connection.
check_rights() {
    local watch="$1/Watch/TrailGoodWatch.app" signed id
    for signed in "$1" "$watch"; do
        [ "$(codesign -d --entitlements - --xml "$signed" 2> /dev/null |
            plutil -extract 'com\.apple\.developer\.healthkit' raw - 2> /dev/null)" = true ] ||
            { echo "$(basename "$signed") has no right to use Apple Health. $2" >&2; exit 1; }
    done
    [[ "$(codesign -d --entitlements - --xml "$1" 2> /dev/null |
        plutil -extract 'com\.apple\.developer\.associated-domains' json -o - - 2> /dev/null)" == *'"applinks:trailgood.app"'* ]] ||
        { echo "The links to a trail wouldn't open the app. $2" >&2; exit 1; }
    [ "$(codesign -d --entitlements - --xml "$1" 2> /dev/null |
        plutil -extract 'com\.apple\.developer\.applesignin.0' raw - 2> /dev/null)" = Default ] ||
        { echo "The app has no right to ask for a sign-in with Apple. $2" >&2; exit 1; }
    id=$(info "$1" CFBundleIdentifier)
    [ "$(info "$watch" CFBundleIdentifier)" = "$id.watchkitapp" ] &&
        [ "$(info "$watch" WKCompanionAppBundleIdentifier)" = "$id" ] ||
        { echo "The app ID of the watch app isn't $id.watchkitapp" >&2; exit 1; }
    [[ "$(info "$watch" WKBackgroundModes)" == *'"workout-processing"'* ]] ||
        { echo "The watch app would stop during a workout with the screen off" >&2; exit 1; }
    "$root/scripts/check-watch-offline.sh" "$watch"
}
check_rights "$app" "See $rights."

# export_app <export or upload>
export_app() {
    cat > "$work/$1.plist" <<PLIST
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
    xcodebuild -exportArchive -archivePath "$work/TrailGood.xcarchive" -exportOptionsPlist "$work/$1.plist" \
        -exportPath "$work/$1" "${key[@]}" > "$work/$1.log" 2>&1 ||
        failed EXPORT "$work/$1.log"
}

# First a copy to look at: an upload leaves none. Both are signed the same way.
export_app export
mkdir "$work/look"
unzip -q "$work"/export/*.ipa -d "$work/look"
check_rights "$work/look/Payload/TrailGood.app" "Are HealthKit and Associated Domains on for its app ID?"
rm -r "$work/look"
[ "${UPLOAD:-1}" = 1 ] || { echo "$build: export done"; exit 0; }
export_app upload
echo "$build: upload done"
