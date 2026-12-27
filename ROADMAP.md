# Roadmap

**Goal:** the easiest way to find, plan and follow a hike, on iPhone and Apple Watch and later Android. First all of
Michigan, then the whole US. Open source, no subscription, works with no signal.

Two projects make it. **App** is this repository. **Data** is
[trailgood-data](https://github.com/esaueng/trailgood-data), the open trail data any app may use.

## What makes it worth using

Free offline maps with hiking trails exist already (Organic Maps, CoMaps). TrailGood should not become another general
map. Its own job is:

- Real hikes, with a start, a length and a shape, not only lines on a map.
- Closures and reroutes, and how far each fact can be trusted.
- Offline always, not as a paid extra.
- Data that hikers can correct, and that everyone may use.

## Where it stands (December 2026)

| | Today | All of Michigan |
|---|---|---|
| Counties | 4 | 83 |
| Trail names used from the state's hiking layer | 35 | 516 |
| Miles | 381, from all sources | about 4,200 in the state layer alone |
| Hikes checked by a person | 0 of 38 (14 need review) | |
| Map and terrain at today's detail | 46 MB | about 1.7 GB for a box around the state |

- The app lists hikes, follows one offline and records it. All package and UI tests pass. It has not been tested on a
  real iPhone in airplane mode.
- Closures are read twice a day by the data project, but the app only gets them when a new version is built.
- The hike list is written by hand. That does not scale to 516 names, and human review scales even less.

## Order

1. [Trust the tracker](#1-trust-the-tracker)
2. [Fresh data in the app](#2-fresh-data-in-the-app)
3. [All of Michigan](#3-all-of-michigan), at the same time as 2
4. [Find and plan](#4-find-and-plan)
5. [App Store](#5-app-store)
6. [Apple Watch](#6-apple-watch)
7. [Hikers add data](#7-hikers-add-data)
8. [Android](#8-android) and [the whole US](#9-the-whole-us), in either order

Safety comes first because people will follow this in the woods. Fresh data comes before more data, because every added
hike is one more closure that can go stale. Contributions come after launch, because they need hikers.

## 1. Trust the tracker

Found in the December 2026 review. ✔ means reproduced, in the app or against its real code. The rest comes from
reading.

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

Smaller: deleting a hike can't be undone. Shared GPX includes very rough fixes. A new warning replaces an unread closure
warning. If the map can't open, saved hikes can't be reached either.

Also in this step:

- [ ] App: tests on every pull request, with a small test pack so the closure tests are never skipped.
- [ ] App: a set of recorded hikes with their expected results. Watch and Android must match them later.
- [ ] A test build on a real iPhone: airplane mode, locked screen, a full day's battery.

**Done when** every row has a fix and a test, and three real hikes of at least two hours record correctly in airplane
mode.

## 2. Fresh data in the app

- [ ] Data: split the pack. Trails and closures are small (270 KB compressed for today's region) and change daily. Map
      and terrain are large and change slowly.
- [ ] Data: one index file with every region, its version, size and hash. Sign it, as a changed closure is a safety
      problem.
- [ ] Data: make the project public. Until then its downloads answer "not found" to everyone else.
- [ ] App: choose, download, update and delete regions. Downloads continue in the background and survive a bad signal.
- [ ] App: update trails and closures when there is a connection, and say how old they are. Warn when they are too old.
- [ ] App: keep the rule that nothing on the trail needs a connection. The map itself stays blocked from the network.

**Done when** a closure published in the morning is on a phone that was online that day, and the app still does
everything in airplane mode.

## 3. All of Michigan

- [ ] Data: suggest hikes from the official names, places and connections instead of writing the list by hand. A person
      corrects the suggestions.
- [ ] Data: split Michigan into regions of a sensible size. With less detail (map to zoom 13, terrain to zoom 11) a box
      around the whole state is about 410 MB. Decide after looking at both on a phone.
- [ ] Data: add what the state layer already has: accessible trails, width, surface, and which permit is needed.
- [ ] Data: add national parks and lakeshores, then county, city and land conservancy trails from OpenStreetMap.
- [ ] Data: handle trails that cross regions. The North Country Trail alone is over 1,000 miles in 25 counties here.
- [ ] Data: a review page that shows both sources side by side, most-used hikes first, with approval in one step.

**Done when** every name in the state layer is a hike or is skipped with a reason, and the 100 best-known hikes are
checked by a person.

## 4. Find and plan

**Find**

- [ ] A map of all hikes, and hikes near me.
- [ ] Filters: length, shape, climb, surface, accessible, permit. Dogs only where a source says so.
- [ ] A hike page with a height profile, trailheads, driving directions in Maps, and the date closures were read.
- [ ] "Something is wrong here", which writes an email. It needs no server, and shows what hikers want to report.

**Plan**

- [ ] Choose a route through a trail system by tapping its junctions, with length, climb and estimated time.
- [ ] Save a plan, download what it needs, and see sunset for that day. All of it works offline afterwards.
- [ ] Send the plan and expected return time to someone.
- [ ] Follow a plan, with the next turn. Today the app can only say whether you are on a trail.
- [ ] Import a GPX route.

**Track**

- [ ] Climb, moving time and a height chart for finished hikes, and totals over time.
- [ ] Optional: save hikes to Apple Health.

**Done when** someone who has never used it finds a hike nearby, plans a loop and starts it in two minutes, without
help.

## 5. App Store

- [ ] App icon (there is none), screenshots, support page and privacy policy.
- [ ] VoiceOver, large text and contrast checked on every screen.
- [ ] Safety wording: not a substitute for posted signs, and it can't call for help.
- [ ] A public TestFlight with hikers from Michigan, through at least a month of real hiking.
- [ ] Optional tips (see [Money](#money)).

**Done when** version 1.0 for iPhone is on the App Store with all of Michigan.

## 6. Apple Watch

`TrailKit` already compiles for watchOS, and MadeGood's watch app has crash-safe recording to build on. MapLibre has no
watchOS version, so the watch needs its own simple map.

- [ ] Record a hike on the watch alone, as a hiking workout with heart rate.
- [ ] On the trail or off it, distance, time, and the way back to the start.
- [ ] A tap on the wrist for off trail, a closure, or the next turn.
- [ ] A drawn map: the trail, closures, your path and you. Then pre-made map images under it.
- [ ] Send hikes from the phone, and finished hikes back.

**Done when** a four-hour hike with the phone left in the car records fully, with battery to spare.

## 7. Hikers add data

Every contribution is a **suggestion**. It is compared with what is known, and a person approves it before it is
published. That is already the rule in the data project, and it is what makes the data worth trusting.

**Send a hike**

- [ ] Off unless you choose it, for each hike. Show exactly what will be sent.
- [ ] Remove the start and end near a home, all times, and heart rate, on the phone, before sending.
- [ ] Compare with known trails: confirm one, correct one, or suggest a new one. A new trail needs several hikers.

**Photograph a sign or trail map**

- [ ] AI reads facts: trail names, posted lengths, junction numbers, permits, closures and dates. Each keeps its
      photo as evidence.
- [ ] Match them to lines we already have. The photo's place and direction help.
- [ ] **Do not draw trail lines from a photographed map**, unless its owner allows it or it is a US federal work:
  - Most printed maps are under copyright. OpenStreetMap forbids copying them, and this data includes OpenStreetMap.
  - Trailhead maps are often sketches. The app warns from about 25 m off the trail, so a line has to be better.
  - Lines come from hikers' GPS and from agencies. A photo shows that a trail is missing, and whom to ask for its data.
- [ ] Ask first before a photo goes to an outside AI service. Apple requires it. Remove faces and number plates.

**Behind it**

- [ ] A small upload service and a private review page. Published data stays plain files, so the app never
      depends on it.
- [ ] Terms that let contributions be published under the data's license (ODbL).
- [ ] A new kind of source, "field report", so contributed facts never look like official ones.
- [ ] A test set of 50 real photos with known answers. Measure mistakes before opening it to everyone.

**Done when** ten hikers who don't know the project have each had a correction published.

## 8. Android

- [ ] Before starting: a short trial of sharing `TrailKit` through the official Swift SDK for Android (Swift 6.3 or
      later). Only two imports in it are Apple's own (`CryptoKit`, `Compression`), and MadeGood's part already runs on
      Linux. If the trial is painful, write it again in Kotlin and prove it with the recorded hikes from step 1.
- [ ] A native Android interface with MapLibre, using the same packs.
- [ ] Google Play and F-Droid. Wear OS later, if people ask.

**Done when** the same recorded hikes give the same results on both, and an Android phone passes the airplane mode test.

## 9. The whole US

- [ ] One reader for each kind of source, not for each state. The USGS trails dataset is public domain and covers four
      federal agencies and 36 states, 277,254 miles at the last count found. It has gaps, and is refreshed every one to
      five years.
- [ ] Go state by state. A state opens when it has a closure source, or clearly says that it has none.
- [ ] A volunteer who looks after each state. No single person can review the whole US.
- [ ] Start with Wisconsin, Minnesota, Ohio and Indiana, which share trails and hikers with Michigan.

**Done when** a new state takes configuration and review, not new code.

## Money

**Plan: free, with nothing locked, and optional tips.** The code and data are open, so anyone could rebuild a paid
version, and people give data more readily to a free app.

| Cost | About |
|---|---|
| Apple developer account | $99 a year |
| Google Play account | $25 once |
| Pack downloads | Free from GitHub Releases for a public project (2 GiB per file, no bandwidth limit) |
| Other storage, if needed | Cloudflare R2: $0.015 per GB a month, no charge for downloads. 500 GB is about $7.50 a month. |
| Reading a photo with AI | An estimated 10–20 cents each with a top model, half that when it can wait. Not measured yet. |

- Apple allows tips to a developer through in-app purchase. Only approved nonprofits may collect for a cause inside an
  app, so a donation page belongs on the website.
- The large cost is people's time to review, not servers. Spend effort there.

## Only the owner can do these

- Hike with it: a real phone, real trees, real cold.
- Approve hikes, until there are other trusted reviewers.
- Make both projects public, after checking their history for anything private.
- Ask the Michigan DNR and larger parks for permission and data files. One yes is worth more than many photos.

## Not planned

Accounts to use the app, ads, selling location data, a social feed, star ratings, and trail facts made up by AI.
