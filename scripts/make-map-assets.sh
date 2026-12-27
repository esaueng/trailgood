#!/bin/sh
# Rebuilds App/Resources/MapAssets: the map style and its label fonts, so the map needs no connection. Needs Node.js
# and network access. Run it only to change the map's look; for the style alone, run make-style.mjs.
set -eu
ASSETS=028c18f713baecad011301ff7a69acc39bcc2ae7    # protomaps/basemaps-assets; fonts are OFL-1.1
root=$(cd "$(dirname "$0")/.." && pwd)
out="$root/App/Resources/MapAssets"

rm -rf "$out" && mkdir -p "$out"
for theme in light dark; do node "$root/scripts/make-style.mjs" "$theme" "$out/style-$theme.json"; done

base="https://raw.githubusercontent.com/protomaps/basemaps-assets/$ASSETS"
for font in "Noto Sans Medium" "Noto Sans Italic"; do
    mkdir -p "$out/fonts/$font"
    # Latin letters and punctuation: enough for names in Michigan.
    for range in 0-255 256-511 512-767 768-1023 7680-7935 7936-8191 8192-8447 8448-8703; do
        curl -fsS -o "$out/fonts/$font/$range.pbf" "$base/fonts/$(echo "$font" | sed 's/ /%20/g')/$range.pbf"
    done
done
curl -fsS -o "$out/fonts/OFL.txt" "$base/fonts/OFL.txt"
