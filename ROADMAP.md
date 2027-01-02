# Roadmap

**Goal:** the easiest way to find, plan and track a hike, on iPhone and Apple Watch and later Android. First all of
Michigan, then the whole US. Open source, free, paid for by donations, and it works with no signal.

**The first public version covers all of Michigan.** Nothing public comes before that, neither on the App Store nor as
an open TestFlight. Until then only invited people test it.

Two projects make it. **App** is this repository. **Data** is
[trailgood-data](https://github.com/esaueng/trailgood-data), the open trail data any app may use.

## What sets it apart

Other open source apps already do most of what is on this list. [OpenHikes](https://github.com/ZsomborRajki/OpenHikes)
has offline maps, planning, recording, weather and photos on the map, on iPhone and Apple Watch.
[OpenHiker](https://github.com/hherb/OpenHiker) adds an early Android app. [Organic Maps](https://organicmaps.app) and
CoMaps are good general offline maps. One more list of features would not matter. Three things do:

1. **The easiest to use.** A person can use it without being shown how.
2. **The best on the wrist.** Leave the phone in the car. One glance at the watch is enough.
3. **It knows what the trail is like today.** Closures, reports from hikers with a photo and a place, the weather for
   the hours you are out, and hunting season.

Everything else on this list is there because hikers expect it, and is kept simple.

### Easy to use

It answers one question at each moment, at a glance:

| Moment | Question |
|---|---|
| At home | Where can I go near me, how long does it take, and is any of it closed? |
| At the trailhead | Where do I park, and where does it start? |
| On the trail | Am I on it, which way now, and how far back? |
| Afterwards | Where did I go, and is it saved? |

**Rules for every screen**

1. One main action, named in words and not only with an icon.
2. Everyday words. "About 2½ hours", not "Around the outside 6.0 mi".
3. A closure comes before anything else about a hike.
4. On the trail, readable at arm's length in the sun: solid backgrounds, big numbers, contrast of at least 7 to 1.
5. On the trail, the main buttons are at the bottom and at least 60 points high, for a gloved thumb.
6. Nothing to set up. No account to use the app, no map settings, and a permission is asked for only when it is
   needed, with the reason.
7. Works with VoiceOver, the largest text size and dark mode.
8. A feature that makes one of the five tasks below slower does not go in.

**How we know it is better: the five-task test.** Five hikers who know none of the apps do the same tasks in TrailGood,
OpenHikes and Organic Maps, in a different order each. We note the time and every mistake.

1. Find a trail near you that takes under two hours.
2. Say whether any of it is closed.
3. Get directions to the parking.
4. Start the hike, then say which way leads back.
5. End it, and find it again later.

"Better" means that nobody needs help, no task is slower than in the others, and most are faster. The test is repeated
before every large release.

Design can only show what the data knows. Only 2 of our first 38 hikes are named hiking routes in OpenStreetMap, and in
December 2026 we found no trail closures in the code of OpenHikes. So named hikes and closures matter as much as the
screens.

### AI on the phone

Apple's own model runs on the phone. It is free, private and works with no signal. It needs an iPhone with Apple
Intelligence, and it does not run on the watch or on Android. So it is a shortcut, and never the only way to do
something.

| Use it for | Why |
|---|---|
| Finding a hike in your own words: "easy loop under two hours near Alpena" | It only sets the filters, and shows them so you can correct them. The hikes come from our data. |
| Reading a sign or trail map from a photo | Nothing leaves the phone until you send it. Reading the text works on every iPhone the app supports. |
| **Never** for what is closed, which way to go, or whether it is safe | It makes mistakes that sound right. |

Tried on a Mac on December 26, 2026, with the same model framework: 6 of 8 searches came out right, and it was wrong
about what was closed in 2 of 4 real DNR notices. Reading photos of signs has not been tried yet.

### Private by default

Hikers trust the app with where they are. Every feature follows these rules, and one that can't does not go in.

1. The app sends nothing about you or your hikes until you tap **Send**, and it shows you first what will go. Both ends of
   a hike and all times never go.
2. Ask for as little as possible. What isn't needed is not asked for, not sent and not kept.
3. Everything works without an account. You need one only to share something with other hikers. Sending a hike to help the
   map needs none: nobody else sees it, and a key that only the phone has takes it back.
4. You can delete your account and everything you sent, in the app and without asking anyone. Only trail facts that a
   person already approved stay, with nothing that points to you.
5. No ads, no tracking, and no data sold.
6. Before a feature is built, we write down what it sends, who can see it and how long it is kept.

## Where it stands (December 2026)

The data covers all of Michigan, and so does the app.

| Counted on December 30, 2026 | In the app | In the data |
|---|---|---|
| Counties | all 83 | all 83, in 13 regions |
| Hikes | 3,420 | 3,420 |
| Miles of trail | about 13,700 | about 13,700 |
| Two sources agree, or a person checked it | 700 | 700 |
| Checked by a person | 100 | 100 |
| Need review, as something disagrees | 43 | 43 |
| No source of ours reports closures | 2,797 | 2,797 |
| Maps | the state 9 MB, regions when asked for | about 1.4 GB, from 14 to 219 MB a region |

- The app shows hikes on a map and in a list, follows one offline and records it. All package and UI tests pass. It has not been tested on a
  real iPhone in airplane mode.
- Closures are read twice a day by the data project. The app gets them when it is opened with a connection.
- Adding hikes no longer needs a list written by hand. Checking them still needs a person, and that does not scale to
  3,420.
- The data is public, and signed files for the app are published twice a day, for all 13 regions.

## Order

1. [Trust the tracker](#1-trust-the-tracker)
2. [Make it the easiest](#2-make-it-the-easiest)
3. [Fresh data in the app](#3-fresh-data-in-the-app), for every region, then the first invited testers from all over
   Michigan
4. [Apple Watch](#4-apple-watch)
5. [All of Michigan](#5-all-of-michigan), at the same time as 4
6. [Find, plan and remember](#6-find-plan-and-remember)
7. [App Store](#7-app-store), iPhone and Apple Watch together, with all of Michigan
8. [Hikers add data](#8-hikers-add-data)
9. [Android](#9-android) and [the whole US](#10-the-whole-us), in either order

Safety comes first because people will follow this in the woods. Design comes next, while there are four screens to
change and not twenty. Fresh data and the choice of a region are one step, because every added hike is one more closure
that can go stale. That step puts the whole state in the app, so nothing else decides more about when it can go public.
Real hikers try it as soon as those three are done. The watch comes before the App Store, because it is one of the
reasons to choose this app. That makes version 1.0 later, so the test group gets every step as it is finished.
Contributions open to everyone after launch, because they need hikers. Their parts are built before that, and the test
group tries them.

### What comes next

Wishes from using the app, sorted on December 28, 2026:

1. **One hike on phone and watch** ([step 4](#4-apple-watch)). Done, but not tried on a real iPhone and watch yet. It
   came first, as it changed how a hike is recorded, and the rest builds on that.
2. **Share a trail or a route in one tap, and favorites** ([step 6](#6-find-plan-and-remember)). Done, but not tried
   between two iPhones yet.
3. **Your own routes on the watch** ([step 4](#4-apple-watch)), favorites first. Done, but not tried on a real iPhone
   and watch yet.
4. **The watch app opens, whatever comes from the iPhone** ([step 4](#4-apple-watch)). Done, but the closing was only made
   up in the simulator.
5. **One trail file on the watch that is searched by place** ([step 4](#4-apple-watch)), before
   [the whole US](#10-the-whole-us).
6. **The detailed map of all Michigan on the watch** ([step 4](#4-apple-watch)). Nobody picks an area: the iPhone gets the
   maps of all regions on Wi-Fi and hands them over. Built, and the maps are published since December 31, but it was not
   tried on a real iPhone and watch.
7. **Send a hike**, then **publish a route** ([step 8](#8-hikers-add-data)). They share a server and a review. Both are switched
   on. Publishing still has to be tried on two real iPhones.
8. **Photos, checked before anyone sees them** ([step 8](#8-hikers-add-data)). Being built, all of it switched off.

The server part of 8 can be built at the same time as the others. It stays switched off until the privacy policy says what is
sent, and the owner has agreed to it.

## 1. Trust the tracker

Found in the December 2026 review. ✔ means reproduced, in the app or against its real code. The rest comes from
reading. The app side of every row is now fixed, with a test for each one that changes how the tracker, the recording or
the trail network works.

Still to do for these rows:

- [ ] Phone: a crash with the screen locked, on a real iPhone. A simulator can't show whether iOS restarts the app.
- [ ] Phone: distance on real hikes. It is now limited by the speed the phone measures, and has only been checked with
      simulated GPS.
- [ ] Data: join a trail to its own side (the last row), so both trails are listed as lollipops.

| | Problem | Where |
|---|---|---|
| ✔ | Off the trail, the app points to the nearest trail even when that part is closed. Beside the closed High Country bridge it says "The trail is 220 ft west", which is the closed part. | `HikeTracker.nearest`, `FollowText.status` |
| ✔ | A hike never ended starts again whenever the app is next opened, even a week later. It shows 168 hours and records wherever you are, which then goes into the shared GPX. | `AppModel.resumeUnfinished`, `HikeSession.end` |
| ✔ | A GPS fix from before the start is accepted. One from 5 minutes earlier added 700 m and moved the start. MadeGood drops these. | `HikeSession.receive` |
| | After a crash in a pocket, recording starts again only when a screen opens, not when iOS restarts the app. MadeGood restarts at launch. | `RootView`, `AppModel.open` |
| ✔ | Standing still can add distance: 600–700 m in a simulated 10 minutes with GPS accuracy moving around the 40 m limit. | `HikeTracker.measure` |
| ✔ | Driving off with a hike still running counts as hiking, below 20 m/s. | `HikeTracker.measure` |
| ✔ | The only closure warning comes 50 m before it. Stepping onto the closed part changes the screen but sends no alert. | `HikeTracker.Event` |
| | The location prompt says "Your location stays on this iPhone", but hikes are included in iCloud backups. | `AppModel.store`, `Project.swift` |
| | "The agency and OpenStreetMap show the same route" is stronger than the data, which means at least 90% of it. | `Text.swift` |
| ✔ | A trail whose end meets its own side is not joined there. Jewell Lake and Horseshoe Lake are lollipops, but are listed as one way and nearly a loop. At Jewell Lake's far end, "back to start" is about 1,000 m instead of 250 m. | Data `geometry.py`, App `TrailGraph` |

Smaller, also fixed: deleting a hike couldn't be undone, and now asks first. Shared GPX included very rough fixes. A new
warning replaced an unread closure warning. If the map couldn't open, saved hikes couldn't be reached either.

Also in this step:

- [ ] App: tests on every pull request, with a small test pack so the closure tests are never skipped.
- [ ] App: a set of recorded hikes with their expected results. Watch and Android must match them later.
- [ ] A test build on a real iPhone: airplane mode, locked screen, a full day's battery.
- [ ] A short Apple Watch trial: record for four hours without the phone and measure the battery. If that can't work, we
      need to know now and not after launch.

**Done when** every row has a fix and a test, and three real hikes of at least two hours record in airplane mode within
5% of their known length.

## 2. Make it the easiest

From using today's app on a simulator on December 26, 2026. Large text and dark mode already work, and the "On the
trail" line is the right idea. The rest was built to prove the tracker, not to be easy. ✔ means the app does it now.

| | That day | Instead |
|---|---|---|
| ✔ | Opens on parks from A to Z. No map, and no distance from you. | Opens on trails near you, on a map and in a list. Closed ones say so. |
| | "6.4 mi of trails" and "Around the outside 6.0 mi". No time. | One suggested walk with length, time and climb. The rest of the trail system comes second. |
| ✔ | "No closure listed" is at the bottom, below the surface and the parking. | One line right under the name: closed, partly closed, rerouted, no closure listed, or "closures unknown" when no source of ours reports them (4 of 5 hikes in the data). With the date it was read, when there is one. |
| ✔ | "Parking on the map: 1" | A **Directions** button to the trailhead. |
| ✔ | "Dirt Natural", "Sources disagree" | "Dirt path", "The maps we checked don't agree here" |
| ✔ | Starting asks for location and then notifications, one after the other. The app doesn't say why it wants to notify. | One sentence first: we warn you when you leave the trail or come near a closed part. |
| ✔ | A hike can start 36 miles away from its trail. | "You're 36 miles away", with directions. |
| ✔ | On the trail, the button that stands out is **End Hike**. There is no pause. | The way back is the main action. Pause is easy, and ending takes a second step. |
| | The forest is one flat green, with no trail names, junction numbers or height lines. *Height lines are done.* | Trail names, junction numbers where we have them, and height lines. |
| ✔ | Ending returns to the hike's page with no sign that it was saved. A false start is kept as "0.0 mi in 0:00". | A summary with map, distance and time, and the word "Saved". False starts are not kept. |

- [ ] Use OpenHikes, Organic Maps and AllTrails on a real phone and do the five tasks. AllTrails isn't open source, but
      it is what hikers will compare us with. So far we have only seen their App Store pictures.
- [ ] Draw the five main screens (find, hike, on the trail, summary, my hikes) and the watch screen as a clickable
      prototype. Try it with three hikers before writing code.
- [x] A short [design guide](DESIGN.md): colors, words, icons and map style. iPhone, Watch and Android all follow it.
- [x] App: a map style of our own, in light and dark. Whether it reads well in the sun is still to be tried outside.
- [x] Data and app: height lines, from the elevation we already use for the hills. A file for each region.
- [ ] Data: a suggested walk for each trail system, and climb for every hike. Today 1,509 of 3,420 have a climb.
- [ ] App: **never suggest or guide through a closed part.** This holds from the first suggested walk, on the phone and
      the watch. A walk is shown only if the newest closures on the device leave all of it clear. If a closure can't be
      placed on the map, say so, and give no suggested walk and no directions. Tests cover a closed part, a trail system
      closed from end to end, and a closure that can't be placed. One exception stays as it is today: someone already out
      on a trail that is closed from end to end still sees the way back, with the warning.
- [x] App: build the screens before and after a hike, with VoiceOver, large text and contrast checked by tests.
- [x] App: build the screen on the trail and the summary, checked the same way. Still to be tried on a real iPhone.

**Done when** TrailGood passes the five-task test with the region it has now, and the closure tests pass.

## 3. Fresh data in the app

This is what stands between the app and all of Michigan.

- [x] Data: split the pack. Trails and closures are small and change daily: 0.3 MB compressed for Northeast Michigan,
      2.3 MB for Southeast Michigan, which has the most hikes. Map and terrain are large and change slowly.
- [x] Data: one index file with every region, its version, size and hash. Sign it, as a changed closure is a safety
      problem.
- [x] Data: make the project public, so that every phone can get the files without an account.
- [x] App: make the project public too, after checking its history for anything private. The website and the About screen
      lead to the code. Pull requests come from the owner and collaborators only.
- [x] App: get trails and closures by itself whenever it is opened with a connection.
- [ ] App: try that in the background too. iOS decides whether it runs, so never count on it. Not for now: opening the
      app is enough.
- [x] App: always show how old the closures are, and warn when they are more than 7 days old.
- [x] App: choose, download, update and delete regions in one place, with the size shown before the download. It goes on
      after a bad signal.
- [x] App: find a trail anywhere in Michigan before downloading a map. The trails and closures of the whole state are
      about 9 MB compressed, so every phone has all of them. A trail whose map isn't on the phone yet says so,
      and gets it in one tap.
- [x] App: the first time it opens, there is nothing to choose. All trails are there, and a region only matters for its
      map.
- [ ] App: a trail that goes on in the next region goes on in the app. The North Country Trail has a part in 8 regions. A
      route can already go over the border, and then asks for both maps. The hikes are still listed as one for each
      region.
- [ ] Data: join a trail that is listed once for each region into one, in trailgood-data. The app then lists it once.
- [ ] App: the list, the map and the search stay quick with all 3,420 hikes, on the oldest iPhone the app supports. They
      do in the simulator, and a real iPhone is still to be tried.
- [x] App: a failed update keeps the last good data. An update during a hike never changes how that hike is replayed. A
      test cuts off an update in the middle of a hike and checks both.
- [x] App: keep the rule that nothing on the trail needs a connection. The map itself stays blocked from the network.

**Done when** every region of Michigan can be downloaded and hiked in airplane mode, a closure published in the morning
shows in the app the next time it is opened with a connection, and an interrupted update loses nothing.

**Then:** a TestFlight for 10 to 20 invited hikers from different parts of Michigan. What they say may change the order
of everything below.

## 4. Apple Watch

The goal is a hike with the phone left in the car, and a wrist that says enough at one glance. The first version is
there, and has only been tried in the simulator, with simulated walks. What only a real watch can show stays open below.
MapLibre has no watchOS version, so the watch draws its own simple map. WorkOutDoors, a paid app, is the one reviews
recommend most for the watch alone, and the one to beat.

**Start**

- [x] The trails near you, their closures and their lines are already on the watch. There is nothing to send by hand. They
      are those of all Michigan, and the list leads to the ones far away by region and park or county.
- [ ] Newer trails and closures come from the iPhone by themselves, never during a hike. The watch checks their signature,
      and says when they are old. Built and tested, except for Apple's part in between, which only works on real devices.
- [x] At a trailhead it offers that hike. One tap starts it.
- [x] Start a hike without a trail, or open the map, from the top of the same list. On the page of a trail or a route "Start hike"
      is in sight too, without scrolling.
- [ ] Start with the Action button on an Apple Watch Ultra, which opens the way back during a hike. Built and tested, except
      for the button itself: only a real watch has that.
- [ ] Start from the watch face.

**One hike on both**

- [x] Start on the phone, and the watch shows the same hike by itself, with its taps and its workout. Start on the
      watch, and see the hike live on the phone. Nothing is asked twice.
- [x] Pause, go on, turn back or end it on either one. The other follows within seconds while the two are near each
      other.
- [x] One of them looks where you are and tells the other, so a hike doesn't use the GPS of both. Both show the same, as
      both work it out from the same places with the same tracker.
- [x] When they lose contact, such as with the phone left in the car, the one with you goes on by itself. Once they are
      near each other again it is still one hike, with nothing missing and nothing counted twice.
- [x] It is saved once, on the phone and in Apple Health, with the heart rate of the watch. Until now, two are kept when
      both record.
- [x] All of it goes straight from one of your devices to the other, and never over a server.
- [ ] Try it on a real iPhone and a real watch. A simulator can't show how quick it is, or what it takes from the
      battery.

**On the trail**

- [x] One screen: on the trail or off it, how far back, and which way that is.
- [x] Three hike screens to pick from: the walk as a ring around the screen, the map, or one big number. The crown turns to
      the climb and the numbers, and the buttons are one swipe away.
- [x] A warning fills the screen, whichever of them is open, and then makes room for the map.
- [x] The first opening: you swipe through the three hike screens and tap one, and then find the trails near you.
- [x] The start and the list of trails in the same look: the map of the trail you stand at, and a small map in every row.
- [x] The iPhone's Settings can pick the hike screen too.
- [ ] The watch face in the same look.
- [ ] See on a real watch that it can be read on the always-on display and in the sun.
- [ ] Taps that feel different for "off the trail" and "closed part ahead". You know which without looking. They are
      built, but nobody has felt them yet, nor with the wrist down. The next turn gets its own tap once plans exist
      (step 6).
- [x] A drawn map: the trail, closures, your path, the way back and you.
- [ ] A full map of all Michigan that needs no signal: move it with a finger, come closer with the crown, tap a trail to
      see what it is and open it. During a hike too, to look at another area. It is built and only tried in the
      simulator.
- [ ] That map from close up, of the whole state: the iPhone gets the detailed maps of all 13 regions by itself, about
      104 MB, and hands them to the watch one by one, after trails, closures and routes and not while it knows of a hike.
      Built and tested with made-up editions, and the maps are published. A real iPhone and watch still have to show how long
      it takes. Where a map is missing, the view is drawn from farther out, with fewer roads.
- [x] Your own routes, from the phone: favorites first, and those made of a hike too. The closure rules are the same as
      on the phone.
- [ ] See on real devices how soon a new route or star is on the watch. How it gets there is Apple's part.
- [ ] **Turn around by 4:40** to be back before dark, from your own pace and the sunset. It needs no signal.
- [ ] Mark a spot with a tap, such as a fallen tree. Add the photo later on the phone.
- [ ] The main action also works with the double tap gesture, for gloves or a hand on a pole. Built, but the simulator
      has no such gesture.

**Record**

- [x] A hike on the watch alone, as a hiking workout with its route in Apple Health. After a crash it goes on by itself.
- [x] The heart rate right now, with the numbers on the watch and on the phone while it shows the hike. It is never saved
      or sent anywhere else.
- [ ] See on a real watch that the workout has the heart rate, that both show it, and what a hike takes from the battery.
- [ ] Climb from the barometer. It needs one more permission.
- [ ] Each device keeps its own recording through an empty battery. The other one has everything up to the moment they
      last had contact, and the app says so. With the phone in the car, the watch has the only copy until you are back.
- [x] The watch follows the same closure rules as the phone, and can't use a connection: its build fails if it could.
- [ ] Finished hikes go back to the phone by themselves, and stay on the watch until the phone has all of them. One that
      fails is sent again without opening the app. Built and tested, except for Apple's part in between, which only works
      on real devices.
- [ ] A hike is in Apple Health once, whichever of the two saves it. Built and tested with a stand-in for Apple Health.
      Whether the phone can remove what the watch saved there has to be seen on real devices, as Apple doesn't say.

**On every watch**

- [x] The app opens, whatever came from the iPhone. If it ever closes while it takes in or first shows newer trails, your
      routes or a word from the iPhone, it leaves that aside the next time, goes on with what it had, and says so where it
      speaks of closures. A newer version of either is tried again.
- [ ] One trail file that is searched by place, so that the memory it takes depends on what is near and not on how many
      states there are. That comes before the whole US. In a first measurement on a Mac all 3,286 trails of Michigan took
      13 MB, and about 360 trails within 20 miles were found in under a millisecond.
- [ ] Every new build is opened on a real watch with 32-bit numbers (Series 6 to 8, SE 2, Ultra 1) before others get it.
      No simulator shows what stops the app there.

**Done when** a four-hour hike with the phone left in the car records fully, with at least 30% battery left, a hike
started on either device shows on the other within ten seconds and is saved once, and five hikers can say which way
leads back after one look at the watch.

## 5. All of Michigan

Every trail that the state and the Forest Service list for people on foot is now a hike in the data, or is skipped with
a reason. What is left is to make it good enough for the launch.

- [x] Data: suggest hikes from the official names, places and connections instead of writing the list by hand. A person
      corrects the suggestions.
- [x] Data: split Michigan into regions of a sensible size. There are 13.
- [ ] Data: look at the largest regions on a phone. Saginaw Bay and the Thumb is 219 MB and Southeast Michigan 199 MB.
      Less detail makes them smaller, if it still reads well.
- [ ] Data: settle the 43 hikes that need review. Until then the app says that the maps don't agree there.
- [ ] Data: closures from more places than the state, starting with the national forests and national parks. For 2,797
      of 3,420 hikes no source of ours reports them. The app says so, and has to keep saying so where that stays true.
- [ ] Data: keep surface, width and access for each part of a trail, not one value for all of it. Of the 15 trail names
      with an accessible part, 10 also have parts that are not.
- [ ] Data: say "unknown" when a source leaves something out, and never guess. A part where walking is not allowed is
      never used in a walk or a route.
- [ ] Data: say what each permit is for. The Recreation Passport is for driving into the park, and the snowmobile and
      ORV permits are not for hikers.
- [x] Data: add national parks and lakeshores, then county, city and land conservancy trails from OpenStreetMap. Most of
      them have no second source, and say so.
- [x] Data: handle trails that cross regions. Each region has its own part of the trail, with the closures on that part.
- [ ] Data: say when and where hunting is allowed, with the source. In Michigan the main firearm deer season is November
      15 to 30, and the DNR recommends orange for everyone on the trails.
- [ ] Data: a review page that shows both sources side by side, most-used hikes first, with approval in one step.
- [ ] Data: publish what is covered and what is missing, for each county and source.

**Done when** no hike is left in review without a reason, the national, county and city trails still missing are listed
openly, and 100 hikes chosen beforehand, some from every region, are checked by a person.

## 6. Find, plan and remember

**Find**

- [ ] Ask in your own words, and see and correct the filters it understood (see [AI on the phone](#ai-on-the-phone)).
- [x] Filters for a walk under 2 hours, loops, hilly and flat. Favorites are under Plan.
- [ ] More of them: surface, permit. "Accessible" only when the whole walk is, and "not known" when a part is missing.
      Dogs only where a source says so.
- [x] A height profile, where the heights are known. A finger on it shows the place on the map.
- [ ] A photo where we may use one.
- [x] **Mountain**, a map with height lines, stronger hills and colors by height, for everyone. It comes with the map of a
      region, from our own server, and works with no signal.
- [ ] **Satellite** pictures as an extra download, in the same way.
- [ ] "Something is wrong here", which writes an email. It needs no server, and shows what hikers want to report. Say
      first that we will see your address. A report in the app [replaces it in step 8](#8-hikers-add-data).

**Know before you go**

- [x] The weather for the hours of your hike, not for the week, and whether you would be back before dark. With a rain map.
- [x] Official weather warnings for the trail, in their own words. The National Weather Service gives both away, for the US
      only, and they work on Android too. No real warning has been seen in the app yet, only made-up ones.
- [x] Never send where the hiker is, nor which trail it is about. The app gets the weather of the whole state.
- [x] The forecast is saved before you lose signal, and always says how old it is. The hike never needs it.
- [ ] Hunting season, with what to wear.

**Plan**

- [x] Draw a route by tapping where to go, on all trails that join, with length and estimated time. Also from a list,
      without the map.
- [x] Phone: the climb of such a route, from the heights of the trails.
- [ ] A check of those heights against another source. The climb we list for the hikes was worked out from the same
      terrain, so that it fits proves nothing.
- [x] **The closure rules from step 2 hold for every plan**, whether new, saved, imported or sent to the watch. It is
      checked against the newest closures on the device when it is opened and when the hike starts.
- [x] Save a route, change it, rename it and delete it. Share it as a GPX file, and open one from someone else.
- [x] **Favorites**: one star for routes and trails. They come first in Plan. The star replaces "Keep for later" on
      trails, so there is one list and not two, and what was kept is a favorite. Only you see it.
- [x] Favorites first on the watch, together with your own routes there.
- [x] **Share in one tap**, from the page of any trail, route or finished hike: AirDrop, Messages or whatever else is on
      the phone.
  - A route or a hike goes as a file, so no server is involved. Say so when it shows where a hike began.
  - A trail goes as a link. It opens the app, or the website for someone without it. Which trail it is stays in the part
    of a link that a browser never sends to a server.
  - The phone that opens it checks the newest closures it has, like for every plan.
- [ ] Try that between two iPhones: after an AirDrop the other one should open it right in TrailGood.
- [x] Phone: get the maps a plan needs, and see when it gets dark today. All of it works offline afterwards.
- [ ] Plan for another day, with its sunset.
- [ ] Send the plan and expected return time to someone.
- [x] Phone: see how far along a plan you are, how far is left, and about when you are done, at your own pace. The same
      on the hikes with only one way to walk them.
- [x] Phone and watch: start a hike without a trail or a route. It saves where you walk, leads back the way you came and
      warns near what is closed around you. Tried with simulated walks only.
- [x] Phone: make a route of a hike you did and hike it again, on trails or off them. It stays on the phone. Tried with
      simulated walks only.
- [ ] Its climb where it leaves the trails, from the hike's own heights. And the same from a hike of the watch, on the watch.
- [x] Phone and watch: say where to turn next, on your own routes and on the hikes with only one way to walk them. Told once
      in time, and "Look at the map" where the lines don't make it clear. Measured with made-up GPS over all of those hikes and
      a few hundred routes, and tried in the simulator only.
- [ ] Try that on a real trail with a phone and a watch: whether it comes in time, and whether its tap can be told from a warning.

**Remember**

- [x] Photos on the map where you took them. The app places them by the time they were taken along your path, so even a
      photo without a location finds its spot. The app sees only the photos you pick, not your whole library. They stay
      on your phone. Sharing one [comes later](#8-hikers-add-data). Tried with drawn pictures in the simulator only.
- [ ] Try that on an iPhone with real photos of a real hike: from its own camera, from another one, and from iCloud without a
      connection.
- [ ] A summary worth keeping: map, photos, distance, climb and time, to share as a picture. Say so when the map in it
      shows where you started.
- [x] Phone: climb, time without the breaks, the pace mile by mile, and totals for each year.
- [x] Phone: learn the hiker's own pace from the saved hikes, on the phone, or let them set it. Tried with made-up hikers
      only.
- [ ] A height chart of a hike that is over.
- [x] Phone: save hikes to Apple Health, if you turn that on. That only adds, and reads nothing.
- [x] Phone: the heart rate of a finished hike, if you ask for it: average, highest and a chart. Read from Apple Health each
      time, and kept nowhere.

**Done when** someone who has never used it finds a hike nearby, plans a loop and starts it in two minutes without help,
and tests without a connection, on the phone and the watch, show that a loop saved before a bridge closed no longer
leads over it, and that a closure that can't be placed gives no directions.

## 7. App Store

- [x] App icon.
- [ ] Screenshots for the App Store.
- [x] Support page and privacy policy, on the [website](docs/site.md). The app's Settings lead to both.
- [ ] VoiceOver, large text and contrast checked by people who need them.
- [ ] Safety wording: not a substitute for posted signs, and it can't call for help.
- [ ] Ask Apple for the hiker's age range where a state's law wants that from apps, as California's does since January 1, 2027.
      Apple gives only the range, and it has to stay on the phone. Look the laws up again right before the launch.
- [ ] A public TestFlight with all of Michigan in it and hikers from all over the state, through at least a month of
      real hiking.
- [ ] Donations (see [Money](#money)).

**Done when** version 1.0 for iPhone and Apple Watch is on the App Store with all of Michigan, and still passes the
five-task test.

## 8. Hikers add data

It has to be as easy as the rest: finish a hike or take a photo, look at what will be sent, tap **Send**. It works with
no signal and goes out later.

Every contribution is a **suggestion**. It is compared with what is known, and a person approves it before it is
published. That is already the rule in the data project, and it is what makes the data worth trusting.

**Sign in, only to share**

An account lets you delete what you sent, and lets us block someone who misuses it. It is for nothing else. What other
hikers will see needs one: photos, reports and published routes. Sending a hike needs none, as only the people who
review it see it, and the phone keeps a key to take it back. It is built for routes.

- [ ] One button: **Sign in with Apple**. No form and no password. It comes up the first time you share something with
      others, never when the app opens. With no signal, what you want to send waits and the app asks later.
- [ ] Ask Apple for **no email and no name**, and say so above the button: "We don't get your name or your email." Keep
      only what the sign-in needs, and what you sent.
- [ ] Show in the app what happened to each thing you sent: waiting, published, or not used and why. We have no address
      to write to, so nothing depends on an email.
- [ ] Delete the account in the app. Everything you sent goes with it, and the link to your Apple sign-in is ended.
      Apple requires this, and only pausing an account is not enough.

**Share your photos**

- [ ] After a hike, pick your photos, see each one at its place on the trail, and tap **Send**.
- [ ] The place comes from the photo's own location, or from the time it was taken along your path. The app moves it
      onto the trail, and you can correct it. A photo that wasn't taken near a trail can't be shared.
- [ ] Send only the spot on the trail and the month. Your exact position, the time, your path and everything else hidden
      in the photo stay on the phone.
- [ ] Photos go out only after the hike has ended, so nobody can see where you are now.
- [ ] Blur faces and number plates on the phone, and show the result before sending.
- [ ] Every photo is checked before others see it, as below. It then shows on the map at its spot, and a few good ones
      go on the hike's page. There is never a name with it.
- [ ] Delete a photo whenever you want. It leaves the server, and other phones at their next update. So photos never go
      into the open data, which anyone may copy and nobody can take back. You keep the rights to your photo.
- [ ] Looking at photos needs no account, and we keep no record of who looked at which hike.
- [ ] Apple requires a filter, a way to report a photo, a way to block someone, and a contact address.

**Check every photo**

Nothing private and nothing indecent may get through, and nobody should have to look at the worst of it.

- [ ] An AI model that understands pictures looks at each photo on our server, before anyone else can see it. It looks
      for:
  - what is private: a person or a number plate the blur has missed, a home, papers, a screen;
  - what is not fit to show: nudity, violence, hate;
  - what doesn't belong here: advertising, and anything that isn't about a trail.
- [ ] It picks its answer from a fixed list. Words in a photo are part of the photo, and never an order to the model.
- [ ] Clearly not fine: the photo isn't used, and the app says why. Everything else waits until a person has said yes, also
      what the model finds fine. No setting changes that. It may only end after a test with 1,000 photos shows how much the
      model misses, and after the owner has decided it.
- [ ] How careful the model has to be is a private setting, so nobody can read here how near to a limit a photo may come.
- [ ] If the model can't be reached, the photo waits. It is never shown unchecked.
- [ ] The model gets the photo small and already blurred, with no place, time or account. It runs at Cloudflare, where the
      photos are stored anyway, so no other company gets them. Say so in the app and ask before the first photo goes
      there. Apple requires that.
- [ ] A reported photo is hidden until a person has looked at it.
- [ ] Before the first photo is taken in: know what the law asks of us if someone sends a picture of child abuse, and be
      ready to do it.

**Report what you see**

- [ ] Take a photo and pick one: tree down, bridge out, flooded, sign missing, closed. The place is filled in for you.
- [ ] Once a person has checked it, everyone sees it on the map with its photo and date.
- [ ] After two weeks without a new report it is marked as old. It goes away when a hiker or the agency says it is
      fixed. It never replaces an official closure, and always looks different from one.
- [ ] Before sending, remove everything hidden in the photo except place and time, and blur faces and number plates on
      the phone. A report needs both, because others have to know where the tree is and whether it is still there.
- [ ] "Something is wrong here" becomes a report in the app and **replaces the email** from step 6. Pick what is wrong,
      such as the parking, the length or the name, add a photo if it helps, and tap **Send**. We see no address, and you
      can follow it and delete it like everything else you send.
- [ ] Then take the email out of the app, and delete the old emails once each one is dealt with.

**Send a hike**

It needs no account: a random key that only the phone has takes a hike back, so not even we can tell whose it is. Its
[service](share/README.md) stores the line and nothing else.

- [x] Off unless you choose it, for each hike. Show exactly what will be sent.
- [x] Remove the start and end near a home, and all times, on the phone, before sending.
- [x] Use only the app's own GPS recording. Nothing that came from Apple Health is ever sent.
- [x] The path itself stays private evidence, for a year at most. Only the trail line that a person approved is published.
- [ ] Compare with known trails: confirm one, correct one, or suggest a new one. A new trail needs several hikers. The [review
      page](share/README.md#looking-at-hikes-that-wait) compares and lets a person draw. Still open: a first trail from real
      lines. Several lines can be from one person, so it asks for more than one line, not for several hikers.

**Publish a route**

Switched on since January 1, 2027, for the testers. What is left is in [the service's
README](share/README.md#going-live-with-routes).

- [x] On the page of a route you made, tap **Publish**. See first exactly what others will get: its name, its line and
      its length. Never when you walked it, and not who you are.
- [x] At first only routes that stay on trails we know, on parts where walking is allowed. Your own way beside them can
      lead over private land or into danger, so that is sent as a hike instead, and can become a trail once it is
      checked.
- [x] A person approves each route and reads its name. No AI looks at it for now. Each approved one is signed, and the app
      takes none without that.
- [x] Others find it on the pages of its trails and in Find. It always says that it is from a hiker, and never looks
      official. The closure rules hold each time it is opened.
- [x] Every phone gets the whole list, at most once a day. So it works with no signal, and nobody can tell
      who looked at which route.
- [x] Take it back whenever you want. It leaves the server, and other phones at their next update. So routes don't go
      into the open data either. Someone who has saved it as their own keeps that copy, and the app says so before you
      publish.
- [x] Report a route, and block someone who misuses this.
- [x] Switch it on.
- [ ] Try all of it with Apple's real sign-in on two iPhones.
- [ ] A page for it in the admin site. Until then, a route is looked at, approved and signed on the command line.

**Photograph a sign or trail map**

- [ ] First a trial with 50 real photos: the phone reads the text, and its AI sorts it into facts. Compare that with a
      large model before choosing. Phones without Apple Intelligence show the text and let the hiker pick.
- [ ] AI reads facts: trail names, posted lengths, junction numbers, permits, closures and dates. Each keeps its photo
      as private evidence.
- [ ] Match them to lines we already have. The photo's place and direction help.
- [ ] **Do not draw trail lines from a photographed map**, unless its owner allows it or it is a US federal work, and
      its accuracy can be shown:
  - Most printed maps are under copyright. OpenStreetMap forbids copying them, and this data includes OpenStreetMap.
  - Trailhead maps are often sketches. The app warns from about 25 m off the trail, so a line has to be better.
  - Lines come from hikers' GPS and from agencies. A photo shows that a trail is missing, and whom to ask for its data.
- [ ] Ask first before a photo goes to an outside AI service. Apple requires it. Remove faces and number plates.

**Behind it**

- [x] A small upload service and a private review page. Published data stays plain files, so the app never depends on
      it. The page runs on the owner's computer, and has been tried with invented lines so far.
- [x] A [private site](admin/README.md) for the owner, with the same page for the phone, what waits, and the state of the data, the servers
      and the app. Live since January 1, 2027. Reviewing routes and photos comes there too.
- [ ] Accounts and photos are kept apart from the open trail data, and only the people who review can see what is
      waiting. Say how long things stay in backups after they are deleted.
- [ ] Update the privacy policy and the privacy details in the App Store before the first hiker can sign in.
- [ ] Terms that let trail facts be published under the data's license (ODbL). Photos get their own terms: TrailGood may
      show them until you delete them, and nothing more.
- [ ] A new kind of source, "field report", so contributed facts never look like official ones.
- [ ] The 50 photos become a test set with known answers. Before opening it to everyone, 95% of the facts must be right
      and no closure may be made up.

**Done when** ten hikers who don't know the project have each had a correction published and shared a photo that shows
at the right spot, without asking how, and a test shows that deleting an account leaves nothing personal on the server.

## 9. Android

- [ ] Before starting: a short trial of sharing `TrailKit` through the official Swift SDK for Android (Swift 6.3 or
      later). Only two imports in it are Apple's own (`CryptoKit`, `Compression`), and MadeGood's part already runs on
      Linux. If the trial is painful, write it again in Kotlin and prove it with the recorded hikes from step 1.
- [ ] A native Android interface with MapLibre, using the same packs and the same design guide. It should feel like an
      Android app, not a copy of the iPhone one.
- [ ] A way to sign in for sharing without an Apple account, just as quick and just as private.
- [ ] Google Play and F-Droid. Wear OS later, if people ask.

**Done when** the same recorded hikes give the same results on both, an Android phone passes the airplane mode test, and
the app passes the five-task test there too.

## 10. The whole US

- [ ] One reader for each kind of source, not for each state. The USGS trails dataset is public domain and covers four
      federal agencies and 36 states, 277,254 miles when last counted in 2022. It has gaps, and is refreshed every one
      to five years.
- [ ] Go state by state. A state opens when it has a closure source, or clearly says that it has none.
- [ ] A volunteer who looks after each state. No single person can review the whole US.
- [ ] Start with Wisconsin, Minnesota, Ohio and Indiana, which share trails and hikers with Michigan.
- [ ] A public map of what is covered, so "the whole US" is never claimed too early.

**First goal:** a new state takes configuration and review, not new code. **Done when** every state is open, with its
gaps listed.

## Money

**Free, with nothing locked and no ads. Donations pay for it.**

- **How:** a donation page on the website, for example GitHub Sponsors, which takes no fee on gifts from personal
  accounts. In the app, a "tip" through Apple's in-app purchase, of which Apple keeps 15% from small developers. Apps in
  the US App Store may also link to a page outside the app.
- **What to call it:** a tip or support for the app. Only approved nonprofits may collect for a charity inside an app,
  and a gift is not tax-deductible unless there is a nonprofit behind it.
- **When to ask:** once, on the summary of the third finished hike. Never on the trail, and never a second time. After
  that it is a quiet line in the settings.
- **Show it:** publish what came in and what it paid for.
- **If donations don't cover it:** reading photos with a large model pauses first. Everything else has to run for almost
  nothing.

| Cost | About |
|---|---|
| Apple developer account | $99 a year |
| Google Play account | $25 once |
| Trails, maps and weather for the app | About nothing: 1.3 GB at `data.trailgood.app` (Cloudflare R2), where 10 GB are free and downloads always are. Also free from GitHub Releases, for everyone else |
| Other storage, if needed | Cloudflare R2: $0.0185 per GB a month from 2027, no charge for downloads. 500 GB is about $9.25 a month. |
| Weather | Free from the National Weather Service |
| Reading a photo on the phone | Free |
| Reading a photo with a large model, if the phone is not good enough | An estimated 10–20 cents each, half that when it can wait. Not measured yet. Set a monthly limit. |
| Checking a photo with a model | About 0.05 cents each, measured in January 2027. The service has a limit of $5 a month. Once it is reached, photos wait. |
| Storing photos | Small at first: 10,000 photos of 1 MB are 10 GB |

Google has its own rules for donations. Read them before the Android app asks for any.

The large cost is people's time to review, not servers. Spend effort there.

## Only the owner can do these

- Hike with it: a real phone, real trees, real cold.
- Find five hikers for the five-task test, and watch them without helping.
- Approve hikes, and later the routes and photos of others, until there are other trusted reviewers.
- Ask the Michigan DNR and larger parks for permission and data files. One yes is worth more than many photos.

## Ideas to try later

Not promised, and only if hikers ask: a storm warning from the watch's barometer when there is no signal, "how far
back?" by voice, ski and snowshoe trails in winter, and a map of trails you have not walked yet.

## Not planned

An account just to use the app, public profiles, subscriptions, ads, selling location data, a social feed, star ratings,
and trail facts made up by AI.
