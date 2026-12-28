#!/bin/bash
# Gets what comes with the app: the trails and closures of all Michigan and the coarse map of the state, as they were
# published last. The TrailGood Data project checks that its key has signed them and that every file is whole. The watch
# app gets the same in a folder of its own, without the coarse map: it draws its maps itself.
#
# Usage: scripts/get-pack.sh [--maps] [folder of trailgood-data]
#   --maps   also gets two regional maps, about 110 MB, for the UI tests. They never go into the app.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
maps=""
if [ "${1:-}" = --maps ]; then maps=1; shift; fi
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
mkdir -p "$new/Watch"
# On this Mac a copy takes no space.
cp -Rc "$new/Trails" "$new/Watch/Trails"
rm "$new"/Watch/Trails/overview-*
rm -rf "$root/Pack/Trails" "$root/Pack/Watch"
mv "$new/Trails" "$root/Pack/Trails"
mv "$new/Watch" "$root/Pack/Watch"
du -sh "$root/Pack"/*
