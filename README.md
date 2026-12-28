# TrailGood

An open-source hiking app for iPhone that works with no connection at all. The first public version will cover all of
Michigan. This is an early prototype, with one region so far: Northeast Michigan, 53 hikes from the TrailGood Data
project, with a map of the whole area inside the app. What is missing for the rest is in the [roadmap](ROADMAP.md).

> Not a substitute for posted signs or official notices. Trails change and close.

## What it does

- Opens the offline pack: map, hills, trails and parking. Every file is checked before it is used.
- Shows the hikes on a map and in a list, the nearest first if you let it see where you are, with closures and how long
  a walk takes.
- Says whether something is closed before anything else about a hike, who said so and when. A closed hike can't be
  started.
- Follows a hike: one band of color with a sign says how it is going, readable at arm's length. Below it are the map,
  how far you have walked, for how long, and how far it is back.
- On a route of your own, and on a hike with only one way to walk it, those numbers are how far is left, about how long
  that takes at your own pace, and about when you are done. It learns that pace on the phone, from the hikes saved there
  and never from Apple Health. When you have it forget that, it keeps only the time you did. The map shows what is still
  to come. In a trail system without a set walk you get the same for the way back.
- Warns when you leave the trail and points to it. **Way back** leads you along the trail to where you started.
- Builds a route of your own: tap where you want to go, and it follows the trails there, across trail systems where they
  join, with its length and time. Go round a loop or back the same way in one tap. It never goes over a closed part. A
  list does the same without the map, for VoiceOver.
- Saves routes on the phone, and shares one as a GPX file with nothing in it but its name and its line. Opens such files
  from others too, and says when a part isn't on a trail it knows. Every route is laid on the newest trails and closures
  when it is opened and when the hike starts, so one saved before a bridge closed no longer leads over it.
- Takes breaks. Ending needs a second tap, and a hike that hardly began isn't saved.
- Draws closed sections and reroutes, warns near a closed one and again on it, and never leads you along it.
- Records the hike with the screen off, goes on after a crash or dead battery, and shares it as GPX. A drive home with
  the hike still running is not counted.
- Saves finished hikes to Apple Health if you turn that on in Settings, as hiking workouts with distance, time, breaks
  and route. It asks only to add there, never to read, and adds no calories: without a watch they would be a guess.
- Is light or dark like the iPhone, or always one of them if you pick that in Settings.

**On Apple Watch**, with the phone left in the car: the same trails and closures, one tap to start at a trailhead, one
large sign that says whether you are on the trail and which way leads back, a drawn map, and a tap on the wrist when you
leave the trail or come near a closed part. The hike is recorded on the watch, saved in Apple Health as a hiking workout
if you allow that, and goes to My hikes on the iPhone by itself. Health only puts the heart rate and distance into a
workout that the app may read, so on the watch TrailGood asks for those two. It never reads them itself.

Location stays on the phone, the watch and in their backups. Where you are before a hike is not saved at all. Apart from
files you share yourself, two things hand something on, and only if you want them: a tap on "Directions" gives the
trailhead to Apple Maps, and Apple Health keeps a copy of each finished hike, with "Save hikes to Apple Health" on or
when you allow it on the watch. Whether that is synced follows your Health and iCloud settings. The map is blocked from
using the network (`NetworkBlock.swift`), so a missing file shows up at home and not on the trail. watchOS ignores such a
block, so the build of the watch app fails if it contains anything that could open a connection
(`scripts/check-watch-offline.sh`).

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
xcodebuild test -workspace TrailGood.xcworkspace -scheme TrailGoodWatch -destination 'name=Apple Watch Series 11 (46mm)'
```

The watch tests answer what watchOS asks. Its question about the location only comes up on a watch simulator that is
paired with an iPhone. On another one, first run
`xcrun simctl privacy <watch> grant location app.trailgood.watchkitapp`. Run the iPhone tests on a simulator without a
paired watch: on one with, the tests can't take back the permission for the location.

Both apps have the HealthKit capability, so your app IDs need it too: the one of the iPhone app and the one of the watch
app, which ends in `.watchkitapp`. Xcode adds it when it signs for you.

For a TestFlight build, commit your changes and run `scripts/testflight.sh`. It says at its top which key it needs. Get a
new pack first: the app can't update its trails and closures yet, so a build shows them as they were on the day of its
pack. Until it can, TestFlight builds are only for people who know that.

## Layout

| Path | What's there |
|---|---|
| `App/` | The iPhone app (SwiftUI, MapLibre) |
| `Watch/` | The watch app (SwiftUI, HealthKit) |
| `Shared/` | What both apps use: a hike being followed, its words and warnings, colors, signs and fonts |
| `Packages/TrailKit/` | Pack, trail network, hike tracking and recording. No UI. |
| `App/Resources/MapAssets/` | Map style and its fonts, made by `scripts/make-map-assets.sh` |
| `Vendor/madegood/` | [MadeGood](https://github.com/esaueng/madegood), pinned |
| `Pack/` | The offline pack (not in git) |
| `DESIGN.md`, `Design/` | How the app looks and talks, and the signs all devices share |
| `site/` | The website, trailgood.app. How to change and deploy it is in [docs/site.md](docs/site.md) |

## What comes from MadeGood

Used as it is, from its WaterKit package: the GPS filter, distances and bearings, and the crash-safe recording format.
The Core Location handling follows its voyage recorder.

Its route following is not used. That steers a boat along straight legs between waypoints, while a hike is a network of
winding trails with no set order, so `TrailGraph` and `HikeTracker` are new. Its off-course rules (wait before warning,
warn once) are the model for the off-trail warning.

## Known limits

- Most hikes are trail systems with no set route, so the app says whether you are on a trail and how to get back. On a
  route you built it says how far it still is, but not yet which way to turn next. For some systems it knows how long a
  walk around the outside is, but it can't show that walk on the map.
- The climb of a route you build isn't known, so its time starts out for level ground. Your own pace then counts more the
  longer you walk, but a hill that is still to come isn't in it.
- What the app learns about your pace has only been tried with made-up hikers (`PaceBenchTests`), not with real ones. The
  times on a hike's page still go by the rule for everyone.
- A file that is opened during a hike shows once the hike has ended.
- The map has no height lines yet, only shaded hills.
- Nobody has walked with the screen on the trail yet, only simulated GPS. Whether it reads well in the sun is not known.
- Closures are as old as the pack. If a listed closure can't be placed on the route, the app says so and gives no way
  back to the start, as it could lead through the closed part.
- The pack is built into the app. There is no download or update yet.
- The watch app has only been tried in the simulator. How long the battery lasts, how the taps feel, and how hikes get to
  the iPhone still have to be seen on a real watch.
- When you delete a hike that the watch saved in Apple Health, the iPhone tries to remove it there too, and tells you if it
  can't. Apple doesn't say whether it may.
- The watch has no routes of your own yet, and its map only has the trails, no roads or water.
- When the iPhone and the watch both record the same hike, both are kept. My hikes shows two, and so does Apple Health if
  you let both save there.

What comes next is in the [roadmap](ROADMAP.md).

## License

Code: [Apache 2.0](LICENSE). Hike data: ODbL 1.0. Others: [NOTICE](NOTICE).
