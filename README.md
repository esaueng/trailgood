# TrailGood

An open-source hiking app for iPhone that works with no connection at all. This is an early prototype. It covers
Northeast Michigan: 38 hikes from the TrailGood Data project, with a map of the whole area inside the app.

> Not a substitute for posted signs or official notices. Trails change and close.

## What it does

- Opens the offline pack: map, hills, trails and parking. Every file is checked before it is used.
- Shows the hikes on a map and in a list, the nearest first if you let it see where you are, with closures and how long
  a walk takes.
- Says whether something is closed before anything else about a hike, who said so and when. A closed hike can't be
  started.
- Follows a hike: where you are, how far you have walked, how far back along the trail, and a warning when you leave it.
- Draws closed sections and reroutes, warns near a closed one and again on it, and never leads you along it.
- Records the hike with the screen off, goes on after a crash or dead battery, and shares it as GPX. A drive home with
  the hike still running is not counted.
- Is light or dark like the iPhone, or always one of them if you pick that in Settings.

Location stays on the phone and in its backups. Where you are before a hike is not saved at all. Only a tap on
"Directions" hands something on: the trailhead, to Apple Maps. The map is blocked from using the network
(`NetworkBlock.swift`), so a missing file shows up at home and not on the trail.

## Build it

Needs Xcode 27, [mise](https://mise.jdx.dev) and the offline pack.

```sh
git submodule update --init      # MadeGood, for its GPS code
mise install                     # Tuist
scripts/get-pack.sh              # copies ../trailgood-data/out/northeast-michigan.zip
tuist install && tuist generate
```

To run it on your iPhone, copy `Config/Local.xcconfig.example` to `Config/Local.xcconfig`, set your team, and generate
again.

```sh
swift test --package-path Packages/TrailKit        # GPS, trail and pack code, in seconds
xcodebuild test -workspace TrailGood.xcworkspace -scheme TrailGood -destination 'name=iPhone 18 Pro'
```

## Layout

| Path | What's there |
|---|---|
| `App/` | The iPhone app (SwiftUI, MapLibre) |
| `Packages/TrailKit/` | Pack, trail network, hike tracking and recording. No UI, so a watch app can use it too. |
| `App/Resources/MapAssets/` | Map style and its fonts, made by `scripts/make-map-assets.sh` |
| `Vendor/madegood/` | [MadeGood](https://github.com/esaueng/madegood), pinned |
| `Pack/` | The offline pack (not in git) |
| `DESIGN.md`, `Design/` | How the app looks and talks, and the signs all devices share |

## What comes from MadeGood

Used as it is, from its WaterKit package: the GPS filter, distances and bearings, and the crash-safe recording format.
The Core Location handling follows its voyage recorder.

Its route following is not used. That steers a boat along straight legs between waypoints, while a hike is a network of
winding trails with no set order, so `TrailGraph` and `HikeTracker` are new. Its off-course rules (wait before warning,
warn once) are the model for the off-trail warning.

## Known limits

- Most hikes are trail systems with no set route, so the app says whether you are on a trail, not which way to turn. For
  some it knows how long a walk around the outside is, but it can't show that walk on the map.
- The map has no height lines yet, only shaded hills.
- The screens before and after a hike follow [the design guide](DESIGN.md). The one on the trail is still the old one.
- Closures are as old as the pack. If a listed closure can't be placed on the route, the app says so and gives no way
  back to the start, as it could lead through the closed part.
- The pack is built into the app. There is no download or update yet.
- No Apple Watch app yet.

What comes next is in the [roadmap](ROADMAP.md).

## License

Code: [Apache 2.0](LICENSE). Hike data: ODbL 1.0. Others: [NOTICE](NOTICE).
