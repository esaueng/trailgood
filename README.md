# TrailGood

An open-source hiking app for iPhone that needs no connection on the trail. It has the trails and closures of all of
Michigan, over 3,400 of them, from the [TrailGood Data](https://github.com/esaueng/trailgood-data) project, and the
detailed map of each region in one tap. This is an early prototype. What is missing for the first public version is in
the [roadmap](ROADMAP.md).

> Not a substitute for posted signs or official notices. Trails change and close.

## What it does

- Has all trails and closures of Michigan from the first start, and a coarse map of the state. Finds a trail anywhere in
  it, with nothing to choose first.
- Gets the detailed map of a region, with hills, paths, roads and water, in one tap next to a trail: over Wi-Fi unless
  you say otherwise, also with the app closed, and on from where it stopped after a bad signal. It waits during a hike.
  **Settings, Maps on this iPhone** shows every region on a map and in a list with its size, to get, update or delete.
  Several come one after the other, and newer ones by themselves unless you turn that off. Find offers the map of a
  region once you look closer than the coarse map goes.
- Has two kinds of map, one tap on the map away: the plain one, and **Mountain** with height lines every 20 ft or 10 m,
  stronger hills and colors by height. The lines come with the map of a region. For a map from before there were any, only
  they are fetched.
- Gets newer trails and closures by itself when you open it, never during a hike. Every file has to be signed by the data
  project and is checked before it is used. When something goes wrong, the last good ones stay.
- Says when the closures were read, and warns when that is more than 7 days ago.
- Shows the trails on one map, and in a list of what is on that map or of what you search for, with closures and how long
  a walk takes. Filters show only short ones, loops, hilly or flat ones. A star makes a trail a favorite, which comes first in Plan. Only you see that.
- Says the weather for the hours of a hike, with official alerts in their own words, and whether you would be back before
  dark. A rain map shows what the radar saw last and the next hours. All of it is on the phone for the whole state, so it
  works without a signal, says how old it is, and nobody learns which trail you look at.
- Offers to start right away when it finds you at the start of a trail.
- Starts a hike without a trail too, wherever you are, from **Hikes**. It saves where you walk and leads you back the way
  you came, without the loops in it. It finds the trails around you by itself, and warns you near what is closed on them.
- Says whether something is closed before anything else about a hike, who said so and when. A closed hike can't be
  started.
- Follows a hike on the same map: a small sign while all is well, and a large band of color when it matters, readable at
  arm's length. The sheet under it says how far you have walked, for how long, and how far it is back. The map goes along
  with you, with the way you walk up, or north if you tap the compass.
- On a route of your own, and on a hike with only one way to walk it, those numbers are how far is left, about when you
  are done, and your pace. Pulled up, the sheet has the elevation with where you are on it, how long it still takes and
  how sure that is, and what is ahead: rain, sunset, the end. It learns that pace on the phone, from the hikes saved there
  and never from Apple Health. When you have it forget that, it keeps only the time you did. The map shows what is still
  to come. In a trail system without a set walk you get the same for the way back.
- On such a walk it says where to turn next, "Left in 240 ft", with the name of the trail that comes when it has one, and
  tells you once in time, also with the screen off. It goes by the way you really walk: either way round a loop, or there
  and back. Where that isn't clear it says "Look at the map", or nothing. It can be turned off.
- Warns when you leave the trail and points to it. Also tells, while there is time to turn around, that it gets dark, that
  rain or a storm comes by the last forecast on the phone, or that the battery gets low. Each of these can be turned off,
  but not the warning for a closed part. **Way back** leads you along the trail to where you started.
- Draws a route of your own: tap where you want to go, and it follows the trails there, across trail systems where they
  join, with its time, length and climb. Go round a loop or back the same way in one tap. It never goes over a closed part. A
  list does the same without the map, for VoiceOver.
- Saves routes on the phone, and shares one as a GPX file with nothing in it but its name and its line. Opens such files
  from others too, and says when a part isn't on a trail it knows. Every route is laid on the newest trails and closures
  when it is opened and when the hike starts, so one saved before a bridge closed no longer leads over it.
- Makes a route of a hike you did, to hike it again, also where there is no trail. It stays on your own devices. Where you were on a
  trail it follows that trail and its closures. Where you weren't it follows the way you walked, with dots, and says that
  nobody knows whose land that is or if it's closed.
- Takes breaks. Ending needs a second tap, and a hike that hardly began isn't saved.
- Shows a hike when it is over, and later from Hikes: where you walked, how far, how long and how much up, the pace mile
  by mile, and what it has learned from that.
- Puts your own photos on the map of a finished hike, where you took them, by the time they were taken. You pick them in the
  system's picker, so the app needs no permission and sees no others. It keeps a smaller copy of each on the phone with
  nothing hidden in it, and sends them nowhere.
- Draws closed sections and reroutes, warns near a closed one and again on it, and never leads you along it.
- Records the hike with the screen off, goes on after a crash or dead battery, and shares it as GPX. A drive home with
  the hike still running is not counted.
- Saves finished hikes to Apple Health if you turn that on in Settings, as hiking workouts with distance, time, breaks
  and route. For that it asks only to add, and it adds no calories: without a watch they would be a guess.
- Shows your heart rate during a finished hike, if you ask for it on its page or in Settings: the average, the highest and
  a chart. It reads that from Apple Health each time, asks for nothing else there, and keeps none of it. It is from one
  device, the one with the most of the hike, and without what was typed in. During a hike that
  your watch measures, the pulled-up sheet has the heart rate right now.
- Is light or dark like the iPhone, or always one of them if you pick that in Settings. Also there: miles or kilometers,
  pace as minutes or speed, °F or °C, which warnings you want, and your pace, learned or set by hand.
- Says in **Your data** what is on the phone, what leaves it and who sees that. Saves all hikes as GPX files, or deletes
  all of them, from there.

**On both at once.** Start a hike on the iPhone or on the watch, and the other one shows it by itself, with the same
trail, the same numbers and the same warnings. Pause it, turn back or end it on either. One of them uses GPS and tells
the other. When they lose contact, the one still with you goes on alone, and afterwards it is one hike again. It goes
straight from one device to the other, and is saved once.

**On Apple Watch**, also with the phone left in the car: the trails and closures of all Michigan, one tap to start at a
trailhead or anywhere without a trail, and a tap on the wrist when you leave the trail or come near a closed part, with
the warning over the whole screen. You pick what a hike looks like, on the watch the first time it opens or in Settings
on the iPhone: the walk as a ring around the screen with a map in it, the map alone, or one big number. The crown turns
to the climb and to your numbers. On a walk to follow, an arrow and a distance next to the clock say where to turn, and a tap of its
own comes in time. The hike is recorded on the watch, saved in Apple Health as a hiking workout if you
allow that, and goes to Hikes on the iPhone by itself. Health only puts the heart rate and distance into a workout that
the app may read, so on the watch TrailGood asks for those two. The numbers show your heart rate, once there is one. It is
in no saved hike and no file, and only goes straight to your own iPhone while you look at the hike there. "Start a hike" and
the map are on top of the list. Below them are your favorites, then the nearest trails, and all others by region and park or
county, with a small map in every row. Newer trails and
closures come from the iPhone, only the files that the watch doesn't have, once the watch app was opened for the first
time. The watch checks their signature itself, and never uses them in the middle of a hike. Should something from the
iPhone ever make the app close, it leaves that aside the next time it opens and goes on with what it had before. Where
it speaks of closures it then says that newer ones couldn't be opened.

A map of all Michigan is in the watch app, drawn from far away. The detailed ones, with the small roads and paths, come by
themselves: the iPhone gets those of all 13 regions, about 104 MB, one after the other and only on Wi-Fi, and hands them
over. Nobody has to pick an area. Trails, closures and your routes always go first, and nothing of it goes on while the
iPhone knows of a hike. The watch only uses a map that the signed list of its trails names, and keeps 1 GB free.
Settings > Apple Watch says how it stands, and turns it off.

Your saved routes and your favorites come from the iPhone by themselves too, straight and over no server. So you can open a
route on the watch and start it there. The watch lays it on its own newest trails and closures, by the same rules as the
iPhone, each time it is opened or started. One that can't be walked any more stays in the list and says why. Routes are
only made and changed on the iPhone.

Location stays on the phone, the watch and in their backups, unless you send a hike. Where you are before a hike is not
saved at all. Apart from that and files you share yourself, two things hand something on, and only if you want them: a tap on "Directions" gives the
trailhead to Apple Maps, and Apple Health keeps a copy of each finished hike, with "Save hikes to Apple Health" on or
when you allow it on the watch. Your heart rate stays in Apple Health: TrailGood shows it and keeps none. Whether that is synced follows your Health and iCloud settings.

**Helping the map** is up to you, for each finished hike. After a tap on "Send" its line goes to `share.trailgood.app`,
without both ends, a time, a name, an account or anything about the phone (`HikeCut.swift`). The app shows it first on the
map, and can take it back. A person looks at each line, and only a trail drawn with its help is published. The service is in
[`share/`](share/README.md).

**Publishing a route** for other hikers is up to you too. After a tap on "Publish" its name, its length and its line go to
`share.trailgood.app`, and a person looks at it before anybody else gets it. Only for that you sign in with Apple, without your name
and your email address. Every iPhone gets the whole list of these routes from there, at most once a day, so nobody learns who looks at which.

**Photos from other hikers** are being built and switched off (`HikerPhotos.swift`). Once they are on, the iPhone gets their list from
`share.trailgood.app` at most once a day, and over Wi-Fi the newest 200 pictures of each region whose map it has, always in the order of the
list. So the service can tell the regions, and not which trail or photo somebody looks at.

**Showing photos to other hikers** is built and switched off (`HikerPhotos.isLive`), so for now your photos go nowhere. Once it is on,
only the photos go that you pick, after you have seen each as others get it: a smaller picture with nothing hidden in it
(`ReadyPhoto.swift`), a spot on the trail and the month. Faces and number plates are blurred on the phone before that.

Apart from these, the iPhone app connects only to `data.trailgood.app`, to get trails, closures, maps and weather, and sends
nothing about you with that. It is our own storage at Cloudflare, which trailgood-data keeps up to date, so no other server has to be up:
not GitHub's, not OpenStreetMap's and not an agency's. The map
on the screen is blocked from using the network (`NetworkBlock.swift`), so a missing file shows up at home and not on the
trail. The watch app connects to nothing. watchOS ignores such a block, so its build fails if it contains anything that
could open a connection (`scripts/check-watch-offline.sh`).

## Build it

Needs Xcode 27, [mise](https://mise.jdx.dev), and a checkout of trailgood-data next to this one, whose code gets the
published trails and checks their signature.

```sh
git submodule update --init      # MadeGood, for its GPS code
mise install                     # Tuist
scripts/get-pack.sh --maps       # the published trails, 18 MB, 9 MB for the watch, two maps for the UI tests, 110 MB
tuist install && tuist generate
```

The watch app gets the map of all Michigan that the published trails name. While they name none, the one from the last time
stays, and `scripts/get-pack.sh --watch-map <watch-michigan.pmtiles>` puts one into the app by hand. Without any the watch has
its trails on plain land.

To run it on your iPhone, copy `Config/Local.xcconfig.example` to `Config/Local.xcconfig`, set your team, and generate
again.

```sh
swift test --package-path Packages/TrailKit        # GPS, trails and downloads, in under a minute
xcodebuild test -workspace TrailGood.xcworkspace -scheme TrailGood -destination 'name=iPhone 18 Pro'
xcodebuild test -workspace TrailGood.xcworkspace -scheme TrailGoodWatch -destination 'name=Apple Watch Series 11 (46mm)'
```

Add `-only-testing:TrailGoodTests` to the second for only what the app says and works out, in seconds.

No test needs a connection. The UI tests make their own edition of the trails, with closures they choose and a key that
only a debug build accepts (`UITests/TestEdition.swift`), and their own weather with the same key
(`UITests/TestWeather.swift`): `edition.set(TestWeather())` before the app starts.
Photos of other hikers come from the folder in `PHOTOS_TO`, which also turns them on: `list.json` is the list, `<id>.jpg` a picture, and
`asked.txt` gets what the app asks for. Files named `offline` and `full` say what goes wrong.

The detailed maps of the watch come from the iPhone. A debug build takes them from the folder in `MAPS_FROM` instead, and
tests from `TEST_RUNNER_MAPS_FROM=<folder> xcodebuild test …`. Then `MapMeasureTests` also prints how much
memory and time the map takes.

Simulators can't lose contact on time, so tests of a hike on both devices have a stand-in for the other one
(`Shared/Sources/OtherDevice.swift`, only in debug builds). A debug build also takes it by hand:
`-otherDevice begins -otherTrail cedar-run-nature-trail -otherLeaves 60` is a hike that starts there, with contact lost
after a minute.

The watch tests answer what watchOS asks. Its question about the location only comes up on a watch simulator that is
paired with an iPhone. On another one, first run
`xcrun simctl privacy <watch> grant location app.trailgood.watchkitapp`. Run the iPhone tests on a simulator without a
paired watch: on one with, the tests can't take back the permission for the location. And run the watch tests
on a watch that isn't paired with a running iPhone, or with one that has TrailGood: else watchOS takes the watch app off
again in the middle of them.

Both apps have the HealthKit capability, so your app IDs need it too: the one of the iPhone app and the one of the watch
app, which ends in `.watchkitapp`. Xcode adds it when it signs for you.

For a TestFlight build, commit your changes and run `scripts/testflight.sh`. It says at its top which key it needs. Run
`scripts/get-pack.sh` first, so that the app starts out with the newest trails and closures.

## Layout

| Path | What's there |
|---|---|
| `App/` | The iPhone app (SwiftUI, MapLibre) |
| `App/Sources/Frame/` | What every screen of the iPhone app is on: the one map, the sheet over it and the bar. `MapModel.swift` says how a screen tells what it wants to show, and `MapParts.swift` how something new gets on the map. |
| `AppTests/` | Tests of what the iPhone app says and works out, without its screens. `OneHikeTests.swift` runs on the watch too. |
| `Watch/` | The watch app (SwiftUI, HealthKit) |
| `Shared/` | What both apps use: a hike being followed, also on both at once (`HikeCompanion.swift`), its words and warnings, colors, signs and fonts |
| `Packages/TrailKit/Sources/TrailKit/Pair/` | The rules for one hike on two devices: what they tell each other, who records, and which way counts when they were apart |
| `Packages/TrailKit/` | Trails, closures and maps and how both devices get newer ones, trail network, hike tracking and recording, weather and daylight. No UI. |
| `App/Resources/MapAssets/` | Map style and its fonts, made by `scripts/make-map-assets.sh`, and the map around Michigan, made by `scripts/make-surroundings.py` |
| `Vendor/madegood/` | [MadeGood](https://github.com/esaueng/madegood), pinned |
| `Pack/` | The trails that come with both apps, and maps for the tests (not in git) |
| `DESIGN.md`, `Design/` | How the app looks and talks, and the signs all devices share |
| `share/` | The service that takes the hikes people send, share.trailgood.app. It also has the page for looking at them on your own computer, and the service for published routes. What it stores, and how to look at a hike and deploy, is in [its README](share/README.md). |
| `admin/` | The owner's private site, admin.trailgood.app, where only one person gets in: what waits, lines that hikers sent, drawing trails, and how the trail data, the servers and the app are. Not live yet. How it is locked is in [its README](admin/README.md). |
| `site/` | The website, trailgood.app. How to change and deploy it is in [docs/site.md](docs/site.md) |

## What comes from MadeGood

Used as it is, from its WaterKit package: the GPS filter, distances and bearings, and the crash-safe recording format.
The Core Location handling follows its voyage recorder.

Its route following is not used. That steers a boat along straight legs between waypoints, while a hike is a network of
winding trails with no set order, so `TrailGraph` and `HikeTracker` are new. Its off-course rules (wait before warning,
warn once) are the model for the off-trail warning.

## Known limits

- On a hike without a trail the way back is the way you came, by GPS. Where the signal was gone for more than about 200
  m, where you went by car, or where you were on a closed trail, the app shows no way back, only where you walked and how
  far off the start is. After a drive there is none for the rest of the hike. Within 10 m of a closed trail GPS is too
  rough to tell which side of it you were on, so there the way back follows the open trails on the map next to where you
  walked, and there is none where they don't lead on. A closure that nobody can place on the map isn't told there either.
  Where you came within 10 m of an earlier place, the way back leaves out the loop. It can't know what is in between, such
  as a creek.
- Most hikes are trail systems with no set route, so the app says whether you are on a trail and how to get back. On a
  route you drew it says how far it still is and where to turn next. For some systems it knows how long a walk around the
  outside is, but it can't show that walk on the map.
- Where to turn has only been tried with made-up GPS on the real trails (`TurnsBenchTests`) and in the simulator, not on a
  trail. It only knows the junctions of trails in the data, so it never says that there is no other one. About every
  fourth time the lines don't make clear which way is meant, and it says "Look at the map". With GPS less exact than 20 m,
  such as under wet leaves or in a gorge, it says nothing about turns.
- Where the heights of a trail aren't known, the time of a route on it is for level ground. Your own pace then counts more
  the longer you walk, but a hill that is still to come isn't in it.
- What the app learns about your pace has only been tried with made-up hikers (`PaceBenchTests`), not with real ones. The
  times on a hike's page still go by the rule for everyone.
- A route made of a hike is as good as GPS was. Where you walked beside a trail, closer than about 25 m, it is on that trail.
  It has no climb or elevation where it leaves the trails, though the hike has heights from GPS. A part without GPS is
  bridged along an open trail or for up to 100 m, and one after a break for up to 25 m. Else only the longest part becomes
  the route. Tried with simulated walks on real trails, and by nobody on the ground.
- A photo whose camera writes no time zone, and no time from GPS, is taken to have the one this iPhone has for that day. With a
  camera that is set to another one, or whose clock is off, the photo can be at the wrong place of the hike, unless it has a
  location of its own that is more than 500 m from there. Photos have only been tried with drawn pictures in the simulator. They can't
  be zoomed yet.
- The blurs on a photo for others come from Apple's Vision, which has no search for number plates: the app looks for text that
  could be one, and for some of it only on a vehicle. Both can miss some. That has only been tried with drawn faces and plates.
- A file that is opened during a hike shows once the hike has ended.
- The height lines come from a model of the ground with a point about every 15 yards, made smoother to keep the files
  small. A small cliff or a sharp dune can be missing or lie a little off.
- Nobody has walked with the screen on the trail yet, only simulated GPS. Whether it reads well in the sun is not known.
- Closures are as new as the last time the app was opened with a connection. If a listed closure can't be placed on the route, the app says so and gives no way
  back to the start, as it could lead through the closed part.
- Trails and closures are not renewed while the app is closed, only the maps you asked for go on downloading. The watch gets
  newer ones only from the iPhone, so they are never newer than those. After 7 days it says that its closures are old.
- A trail that goes on in the next region is listed once for each region, with its part there. A route can go over both.
- The watch app has only been tried in the simulator. How long the battery lasts, how the taps feel, and how hikes, routes,
  new closures and detailed maps get from one device to the other still have to be seen on a real watch.
- When you delete a hike that the watch saved in Apple Health, the iPhone tries to remove it there too, and tells you if it
  can't. Apple doesn't say whether it may.
- The warnings for the dark, the weather and the battery have only been tried in tests and the simulator, which has no
  battery and doesn't vibrate. The watch has no weather, so it doesn't tell of rain or storms.
- The watch has no search yet, and can't make or change a route.
- Until all of the detailed maps are on the watch, its map from close up has fewer roads and no small paths where one is
  missing. How long it takes until all 13 have come over has to be seen on real devices.
- A new route or star is on the watch once watchOS has handed it over. How soon that is has to be seen on a real one. During a
  hike on the watch it waits until that is over.
- A hike on both devices has only been tried in tests and on paired simulators. How fast one follows the other, what it
  takes from the battery, and whether the iPhone can open the watch app without Apple Health have to be seen on real ones.
- The heart rate has only been tried with what the simulator of a watch makes up, and with made-up numbers on the iPhone. How
  soon it is there, and how long Apple Health takes to have that of a finished hike on the iPhone, has to be seen on real ones.
- After losing the watch, the iPhone can only go on by itself in the background if the hike was open on it before. iOS
  lets no app begin with GPS there. Otherwise it tells you that the watch is gone, and goes on once you open it.
- When both went on apart, one of the two ways is kept as a whole: the one that walked further. The other isn't added.
- An older version on one of the two knows nothing of this. Then each records by itself, as before.

What comes next is in the [roadmap](ROADMAP.md).

## License

Code: [Apache 2.0](LICENSE). Hike data: ODbL 1.0. Others: [NOTICE](NOTICE). The name TrailGood and its logo are not part of
the license: [how you can use them](TRADEMARK.md).

Apple, Apple Watch, iPhone and watchOS are trademarks of Apple Inc., registered in the U.S. and other countries and regions.
Apple Health is a trademark and App Store a service mark of Apple Inc. OpenStreetMap is a trademark of the OpenStreetMap
Foundation. TrailGood is independent: neither they nor the agencies whose data it uses run or endorse it.
