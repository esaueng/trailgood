#!/bin/sh
# Copies the offline pack from TrailGood Data into this project, where the build picks it up.
# Usage: scripts/get-pack.sh [path to northeast-michigan.zip]
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
pack=${1:-$root/../trailgood-data/out/northeast-michigan.zip}
if [ ! -f "$pack" ]; then
    echo "No pack at $pack. Build it in trailgood-data with: .venv/bin/python -m trailgood all" >&2
    exit 1
fi
mkdir -p "$root/Pack"
cp "$pack" "$root/Pack/northeast-michigan.zip"
ls -lh "$root/Pack/northeast-michigan.zip"
