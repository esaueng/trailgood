#!/bin/bash
# Gets what comes with the app: the trails and closures of all Michigan and the coarse map of the state, as they were
# published last. The TrailGood Data project checks that its key has signed them and that every file is whole. The watch
# app gets the same in a folder of its own, without the coarse map: it draws its maps itself.
#
# Usage: scripts/get-pack.sh [--maps] [--watch-map file] [folder of trailgood-data]
#   --maps        also gets two regional maps, about 110 MB, for the UI tests. They never go into the app.
#   --watch-map   the map of all Michigan from far away for the watch, watch-michigan.pmtiles, instead of the published one.
#                 Without this it is the one that the published trails name. When they name none, the one from the last time
#                 stays, and without any the watch app has its trails on plain land.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
maps=""
lastmap="$root/Pack/Watch/Map/watch-michigan.pmtiles"
watchmap=""
while true; do
    case "${1:-}" in
    --maps) maps=1; shift ;;
    --watch-map)
        watchmap=${2:?--watch-map needs a file}
        [ -f "$watchmap" ] || { echo "No map at $watchmap" >&2; exit 1; }
        shift 2 ;;
    *) break ;;
    esac
done
data=${1:-$root/../trailgood-data}
python="$data/.venv/bin/python"
if [ ! -x "$python" ]; then
    echo "No TrailGood Data at $data. Clone esaueng/trailgood-data next to this folder and set it up as its README says." >&2
    exit 1
fi
mkdir -p "$root/Pack"
new=$(mktemp -d "$root/Pack/new.XXXXXX")
trap 'rm -rf "$new"' EXIT
(cd "$data" && "$python" -m trailgood.appfiles bundle "$new/Trails")
if [ -n "$maps" ]; then
    # The names of the files of this very edition: the release keeps older ones for a while.
    names=$("$python" -I - "$new/Trails/index-1.json" <<'PY'
import base64, json, sys
body = json.loads(base64.b64decode(json.load(open(sys.argv[1]))["payload"]))
for region in body["regions"]:
    if region["id"] in ("northeast-michigan", "straits"):
        # Editions from before there were height lines don't name any.
        for part in ("basemap", "terrain", "contours"):
            if part in region:
                print(region[part]["name"])
PY
    )
    mkdir -p "$new/Maps"
    for name in $names; do
        if [ -f "$root/Pack/Maps/$name" ]; then
            cp "$root/Pack/Maps/$name" "$new/Maps/"
        else
            gh release download app-files --repo esaueng/trailgood-data --dir "$new/Maps" --pattern "$name"
        fi
    done
    rm -rf "$root/Pack/Maps"
    mv "$new/Maps" "$root/Pack/Maps"
fi
if [ -z "$watchmap" ]; then
    # Only a map with the very hash of the index is taken, wherever it comes from.
    named=$("$python" -I - "$new/Trails/index-1.json" <<'PY'
import base64, json, re, sys
body = json.loads(base64.b64decode(json.load(open(sys.argv[1]))["payload"]))
watch = body.get("watch")
name, hash = (str(watch.get(key)) for key in ("name", "sha256")) if isinstance(watch, dict) else ("", "")
# As in the app: only under its own name, so no other file is ever taken for it.
if re.fullmatch("[0-9a-f]{64}", hash) and name == f"watch-{hash[:16]}.pmtiles":
    print(name, hash)
PY
    )
    if [ -n "$named" ]; then
        read -r name hash <<<"$named"
        is_named() { [ -f "$1" ] && [ "$(shasum -a 256 "$1" | cut -d ' ' -f 1)" = "$hash" ]; }
        if is_named "$lastmap"; then
            watchmap=$lastmap
        else
            watchmap="$new/Download/$name"
            # It can have come with the trails.
            [ -f "$new/Trails/$name" ] || gh release download app-files --repo esaueng/trailgood-data --dir "$new/Download" --pattern "$name"
            [ ! -f "$new/Trails/$name" ] || { mkdir -p "$new/Download"; mv "$new/Trails/$name" "$watchmap"; }
            is_named "$watchmap" || { echo "The map for the watch isn't the one that the trails name: $name" >&2; exit 1; }
        fi
    elif [ -f "$lastmap" ]; then
        watchmap=$lastmap
        echo "The published trails name no map for the watch that can be used. The one from the last time stays." >&2
    fi
fi
# The app on the iPhone has no use for them.
rm -f "$new"/Trails/watch-*
mkdir -p "$new/Watch"
# On this Mac a copy takes no space.
cp -Rc "$new/Trails" "$new/Watch/Trails"
rm "$new"/Watch/Trails/overview-*
# Always there, as the app is built with whatever is in it.
mkdir -p "$new/Watch/Map"
if [ -n "$watchmap" ]; then
    cp -c "$watchmap" "$new/Watch/Map/watch-michigan.pmtiles"
else
    echo "The watch app gets no map of the land. See --watch-map." >&2
fi
rm -rf "$root/Pack/Trails" "$root/Pack/Watch"
mv "$new/Trails" "$root/Pack/Trails"
mv "$new/Watch" "$root/Pack/Watch"
du -sh "$root/Pack"/*
