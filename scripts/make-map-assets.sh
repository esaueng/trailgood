#!/bin/sh
# Rebuilds App/Resources/MapAssets: the map style, label fonts and icons, so the map needs no
# connection. Needs Node.js and network access. Run it only to change the map's look or version.
set -eu
STYLES=5.7.2                                       # @protomaps/basemaps, BSD-3-Clause
ASSETS=028c18f713baecad011301ff7a69acc39bcc2ae7    # protomaps/basemaps-assets; fonts are OFL-1.1
root=$(cd "$(dirname "$0")/.." && pwd)
out="$root/App/Resources/MapAssets"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

cp "$root/scripts/make-style.mjs" "$work/"
(cd "$work" && npm init -y >/dev/null && npm install --silent --ignore-scripts "@protomaps/basemaps@$STYLES")
rm -rf "$out" && mkdir -p "$out/sprites"
(cd "$work" && node make-style.mjs light "$out/style-light.json" && node make-style.mjs dark "$out/style-dark.json")

base="https://raw.githubusercontent.com/protomaps/basemaps-assets/$ASSETS"
for flavor in light dark; do
    for file in "$flavor.json" "$flavor.png" "$flavor@2x.json" "$flavor@2x.png"; do
        curl -fsS -o "$out/sprites/$file" "$base/sprites/v4/$file"
    done
done
for font in "Noto Sans Regular" "Noto Sans Medium" "Noto Sans Italic"; do
    mkdir -p "$out/fonts/$font"
    # Latin letters and punctuation: enough for names in Michigan.
    for range in 0-255 256-511 512-767 768-1023 7680-7935 7936-8191 8192-8447 8448-8703; do
        curl -fsS -o "$out/fonts/$font/$range.pbf" "$base/fonts/$(echo "$font" | sed 's/ /%20/g')/$range.pbf"
    done
done
curl -fsS -o "$out/fonts/OFL.txt" "$base/fonts/OFL.txt"
