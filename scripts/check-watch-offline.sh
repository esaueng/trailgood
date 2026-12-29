#!/bin/bash
# Fails when the watch app contains anything that can open a connection. On the iPhone `NetworkBlock` stops every web
# request, but watchOS ignores such a block without a word. The watch app has no reason to ask for anything, so it
# may not even link what it would need. Every build of the watch app runs this.
#
# In a Release build it also looks for the switch with which UI tests have the app stop itself (`StepNotes`).
#
#   scripts/check-watch-offline.sh <TrailGoodWatch.app>
set -euo pipefail
app="$1"
found=0
binaries=0
# A debug build keeps its code in a library next to the app.
for binary in "$app/TrailGoodWatch" "$app/TrailGoodWatch.debug.dylib" "$app"/Frameworks/*.framework/*; do
    [ -f "$binary" ] && file -b "$binary" | grep -q "Mach-O" || continue
    binaries=$((binaries + 1))
    # Web requests, streams, sockets, and frameworks that load things by themselves.
    names=$(xcrun nm -u "$binary" | grep -E \
        'NSURL(Session|Connection|Download)|URLSession|_nw_|7Network|CFSocket|CFHTTP|CFStreamCreatePair|NSStream|_getaddrinfo|_gethostby|_socket$|_connect$|AsyncImage|AVPlayer|MKMapView|MKLocalSearch|MKDirections|_MapKit_SwiftUI|CLGeocoder|CKContainer|NSUbiquitous' || true)
    libraries=$(xcrun otool -L "$binary" | grep -E '/(CFNetwork|Network|WebKit|CloudKit|AVFoundation|AVKit|MultipeerConnectivity)\.framework/' || true)
    if [ -n "$names$libraries" ]; then
        echo "error: $(basename "$binary") can use a connection: $names $libraries" >&2
        found=1
    fi
    if [ "${CONFIGURATION:-Release}" = Release ] && grep -aq TRAILGOOD_STOP_AT "$binary"; then
        echo "error: $(basename "$binary") can be told to stop itself" >&2
        found=1
    fi
done
[ "$binaries" -gt 0 ] || { echo "error: no app at $app" >&2; exit 1; }
exit "$found"
