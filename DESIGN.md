# Design guide

How TrailGood looks and talks. iPhone, Apple Watch and Android all follow it. The [rules for every
screen](ROADMAP.md#easy-to-use) come first; this guide says how to keep them.

It comes from the clickable prototype and has not been tried with hikers yet. What they may change is
[at the end](#still-open). The iPhone app and the watch app follow it.

![Three phone screens and three watch faces: a red band for a closed part ahead, a green one on the way back and an amber one off the trail. The way back is an amber line on the map.](Design/on-the-trail.png)

*On the trail, in light and dark, and on the watch. Map data © OpenStreetMap contributors, trails from the Michigan DNR
and the USDA Forest Service.*

## Logo

<img src="Design/logo/icon-light.svg" width="120" alt="The app icon: an arrow in two colors, tilted to the upper right."> <img src="Design/logo/icon-dark.svg" width="120" alt="The dark app icon."> <img src="Design/logo/icon-tinted.svg" width="120" alt="The tinted app icon, in grays.">

An arrow, split by one soft fold into two colors, **Lake** and **Dune**. The files are in [`Design/logo`](Design/logo):
the bare logo for light and dark grounds and in one color, and the three app icons.

| Part | From, top left | To, bottom right |
|---|---|---|
| Dark half (Lake) | `#053038` | `#157A80` |
| Dark half on a dark ground | `#3FAEAF` | `#1C858C` |
| Light half (Dune) | `#FFEBCB` | `#F0BE86` |
| Ground of the light icon | `#F6F1E6` | `#F6F1E6` |
| Ground of the dark icon | `#04262D` | `#0C4E56` |

- It is always tilted the same way. It never turns, and it never points the way.
- It stays off every screen of a hike under way. There an arrow is a direction. You on the map have the same shape, but
  upright and blue, and that one does turn.
- Dune is only for the logo and the opening screen. Never use it for a button or a notice: it is too close to amber.
- Leave a quarter of its width free on every side. Where only one color prints, use `logo-one-color.svg`.
- The opening screen is the fold, as large as the screen, with the name in white. Lake ends at `#0F6067` there, so that
  the name can be read. The screen is there only while the app loads, never longer.
- The app uses pictures made from the icon files: `icon.png`, `icon-dark.png` and `icon-tinted.png` in
  `App/Resources/Assets.xcassets/AppIcon.appiconset`, from `icon-light.svg`, `icon-dark.svg` and `icon-tinted.svg`. Make
  them again when one changes: 1024 by 1024 pixels, nothing see-through, no rounded corners. The device cuts those.

## Colors

Every color has one meaning, and never says anything alone: there is always a word or a sign with it. Lake is for what
you can tap, in one flat color. Green, amber and red are kept for the trail, so a button never looks like a promise
about it.

| Name | Light | Dark | For |
|---|---|---|---|
| Lake | `#0A4F57` | `#97DDDB` | The main button, other things to tap, the tab you are on, and the hikes on the map of an area |
| On lake | `#FFFFFF` | `#08262B` | Words on Lake |
| Go | `#0F5233` | `#7BE0AB` | The walk on the map |
| Stop | `#941210` | `#FF9A90` | Closed. Also deleting something for good. Nothing else is red. |
| Stop ground | `#FBE6E2` | `#431512` | Behind a closure |
| Care | `#6B4300` | `#FFD27A` | Rerouted, out of season, closures unknown |
| Care ground | `#FDEECB` | `#3A2A08` | Behind those |
| You | `#0A47A9` | `#7DB4FF` | Where you have walked |
| Ink | `#0F2226` | `#F1F6F4` | Words |
| Soft | `#3C5155` | `#BACACC` | Less important words |
| Paper | `#FFFFFF` | `#0B1B1F` | The background |
| Mist | `#E9F2F1` | `#172B30` | Quiet blocks, such as "No closure listed" |
| Line | `#CBD9D8` | `#33494F` | Lines between things. Never the only way to see something. |

On the trail, the band at the top and the watch face have one of four colors, the same in light and dark:

| Band | Color | Words on it | Means |
|---|---|---|---|
| Green | `#0F5233` | `#FFFFFF` | You are right |
| Amber | `#FFC12E` | `#0F2226` | Look: you left the trail |
| Red | `#941210` | `#FFFFFF` | Closed |
| Ink | `#0F2226` | `#FFFFFF` | The app isn't guiding you now |

**Contrast.** Words have at least 7 to 1 on everything they stand on. The lowest is 7.0, Soft on Stop ground in light
mode. Stop never stands on Care ground, where it would have 6.8 in dark mode. Work it out again when a color changes.

## Type

Names, headings, numbers and buttons use **National Park**, a typeface drawn after the signs in US national parks
([SIL Open Font License](https://github.com/googlefonts/National-Park)). Everything else uses the device's own font.

| | iPhone and Android | Watch |
|---|---|---|
| What is happening now ("Off the trail") | 34, extra bold | 23, extra bold |
| The number that matters now | 28, extra bold | 36, extra bold |
| Name of a hike or screen | 31, extra bold | 23, extra bold |
| Line under what is happening | 20, semibold | 15, semibold |
| Buttons | 20, bold | 20, bold |
| Small steps, such as "Undo" | 16, bold | |
| Headings and names in lists | 19, bold | |
| Text | 17 | 15 |

- Sizes are points, and sp on Android. They all grow with the text size the hiker has set.
- When the words need more room, the map gets smaller first. What is happening now and the main button are never cut.
- Numbers that change while you walk use digits of equal width, so they don't jump.

## Words

Short, plain, and to the hiker: "You're back", not "Hike destination reached". Only the first word gets a capital
letter: "Start hike". No exclamation marks.

| Say | Not |
|---|---|
| Hike (what you do and save: Start hike, My hikes) | Session, activity, recording |
| Trail (the path on the ground, and what you look for: Trails near you, Find another trail) | Segment, way, and hike |
| Route (only what the hiker builds, or opens from a file) | Track, itinerary, plan, course |
| The walk (what we suggest there) | Itinerary |
| 6.9 mi around (once around the outside of a trail system) | 6.9 mi loop, when nothing on the map shows it |
| All trails here, 11.6 mi | 11.6 mi hike |
| Closed part | Closed section, restriction |
| Way back | Return route, backtrack |
| Dirt path | Dirt Natural |
| The maps we checked don't agree here | Sources disagree |
| Not known | N/A, or leaving it out |
| The map isn't on this iPhone yet | Region not installed, no offline data |
| Get the map, 46 MB | Download pack |
| Waiting for Wi-Fi, Waiting for a connection | Queued, pending |
| Closures read on December 26 | Last sync, data version |

**Numbers**

- Time: "About 2½ hours", to the nearest quarter hour, and "35 min" to the nearest 5 when it is under an hour. It is two
  miles an hour, and half an hour more for every 1,000 ft up. When the climb isn't known, say "on level ground". Give no
  time for more than 20 miles: that is more than a day.
- How long it still takes on the trail starts out from the same rule, or from how fast you were on your last hikes, or
  from the pace you have set. The longer you walk, the more your own pace on this hike counts: after half an hour as much
  as what is usual. Rests don't slow it down, but the breaks you usually take on such a walk are in it. It is always
  "about", and changes only when it is clearly out: by 5 minutes, and by a quarter hour from about an hour on. The clock
  time of the end, "2:35 PM", is as rough.
- Distance: "1.3 mi". Under a quarter mile "240 ft", to the nearest 10. Kilometers and meters where the phone uses them.
- Direction: "to your left" only while the phone knows which way you are facing. Otherwise "northwest".
- Date: "December 26", the day it was where the hiker is. Add the year when it isn't this one.

### Closures

Never stronger than the data, and always with who said it and when. It is the first thing under the hike's name.

| The data says | In a list | On the hike | Sign and color |
|---|---|---|---|
| Closed | Closed | **Closed.** The reason. Read from the Michigan DNR on December 26. | `closed`, Stop |
| Partly closed | Partly closed | **Partly closed: 1.2 mi.** What is closed, and how far from this walk. | `closed`, Stop |
| Rerouted | Rerouted | **Rerouted.** Follow the signs there. | !, Care |
| Outside its season | Out of season | **Out of season.** The listed season is April 1 to November 30. | !, Care |
| No source reports closures | Closures unknown | **Closures unknown.** None of our sources reports closures for this trail. Look at the sign at the start. | ?, Care |
| Nothing listed | | **No closure listed.** Read from the Michigan DNR on December 26. That doesn't mean it is open: posted signs come first. | None |
| Nothing listed, read more than 7 days ago | | **Closures are old.** Last read from the Michigan DNR on December 16. None was listed then, but something may have closed since. Connect to the internet to get new ones. | !, Care |

- If two are true, the one higher up is the title, and the other is still said.
- If we can't show a closure or a reroute on the map, say "We can't show where on the map", and show no walk and no
  directions, on the phone or the watch.
- **Always say when the closures were read:** on Find, on each hike and in Settings. After 7 days they are old. The data
  is read twice a day, so a phone that is behind by a week has had no connection for that long, and a week is enough for
  a storm or a hunt to close a trail.
- Old closures are a warning on Find, with "Look for new ones" and what came of it, and on the hike, and starting asks
  first. A closure that is listed stays the title, however old it is, with "That is long ago, so more may have closed
  since." Old never turns a closure off, and never says that a trail is open.
- "No closure listed" never gets a tick or green. Both would say "open".
- The reason stays close to the agency's own words. Never guess how long a closure lasts.

**On a route** the notice is about that route, by the same rules, and only of the trails it uses. When it is opened and
again right before the hike it is laid on the newest trails and closures on the phone.

| The data says | In a list | On the route | Sign and color |
|---|---|---|---|
| A closed part on it | Closed part | **Closed part on this route.** The reason. The map shows where. Change the route to go around it. | `closed`, Stop |
| A closure we can't place, where it runs | Partly closed | **Partly closed.** We can't show where on the map. So we lead nobody along this route. | `closed`, Stop |
| A part that isn't on a trail we know | Not all on our trails | **Not all on our trails.** How much. The map shows where, in dots. We can't lead you along that. | !, Care |
| A closed part beside it, or on the rest of those trails | Closed part nearby, or elsewhere | The same, and: A part of this pathway is closed, but not on this route. | `closed`, Stop |

- The first three can't be started. The main button is then "Change the route".
- Never put a trail in place of one that isn't there anymore. The hiker changes the route, nobody else does.

![The list of hikes, a hike with no closure listed, and a closed hike in dark mode.](Design/before-the-hike.png)

*Before the hike. Map data © OpenStreetMap contributors, trails from the Michigan DNR and the USDA Forest Service.*

### On the trail

The band says one thing at a time. If two are true, the one higher up wins. The table shows the usual case: where a rule
below it says otherwise, the rule wins.

| Now | Band | Sign | Line under it | On the wrist |
|---|---|---|---|---|
| **Paused** | Ink | `paused` | No distance, time or warnings until you go on. | |
| **Finding you** | Ink | `gps` | This can take a few minutes. Stay in the open. | |
| **GPS signal lost** | Ink | `gps-lost` | The map shows where you last were. | One long buzz |
| **Still hiking?** | Ink | | You seem to be driving, so nothing is counted. | One long buzz |
| **This part is closed** | Red | `closed` | Leave it, and follow posted signs. | One long buzz, three taps |
| **Closed part ahead** | Red | `closed` | It starts in 240 ft. Turn around. | One long buzz, three taps |
| **You're back** | Green | `tick` | This is the parking. | One short tap |
| **Off the trail** | Amber | `arrow` to the trail | The trail is 200 ft to your left. | Two short taps |
| **Keep going**, or **Turn around** | Green | `arrow` to the way back | 1.1 mi to the start. About 35 min, there at about 2:35 PM. | |
| **Look at the map** | Green | | Follow the yellow line. 1.1 mi to the start. About 35 min, there at about 2:35 PM. Closed part 80 ft to your left. | |
| **This trail is closed** | Red | `closed` | 1.1 mi back, the way you came. Follow posted signs. | |
| **Off your route** | Amber | `arrow` back to it | You left it 240 ft from here, behind you. | Two short taps |
| **End of your route** | Green | `tick` | 1.1 mi back, the way you came. About 35 min, there at about 2:35 PM. | One short tap |
| **On your route** | Green | `tick` | 1.2 of 3.6 mi along it. | |
| **Not on the trail yet** | Ink | `arrow` to the trail | The trail is 220 ft northwest. | |
| **On the trail** | Green | `tick` | 1.1 mi back, the way you came. About 35 min, there at about 2:35 PM. | |

- **A closure is never dropped while we know where you are,** except during a break. When something else wins, the line under it still says so:
  "Closed part 240 ft northeast."
- **The way back is shown only when one is known that stays clear of every closed part.** Then no warning takes it away:
  its button, its line on the map and its distance stay, also under a red band. With "Turn around" they are there on the
  phone without being asked for. On the watch the red face says "turn around", and the way back is on its map, one tap
  away. When there is none, say "We know no way back that avoids the closed part" and show no direction. The map still
  shows where you walked. That is always so on the closed part of a trail that is open elsewhere, and when we can't
  place a closure. Where nothing is closed, say "We know no way back along the trail".
- Going straight over a junction that a closed trail also comes to, or crosses, is not walking on it. So the way back may
  do that. It never uses any length of the closed trail, not even a footbridge of a few feet. Where the map only shows
  two trails that stop short on either side of a closed one, there is no way across.
- An arrow is rough: it has eight directions and looks 65 ft ahead. So within 100 ft of a closed part, or more when GPS
  is less exact, there is none for the way back, and no "straight on" or "to the left" in words. The band then says "Look
  at the map" and "Follow the yellow line." "The way you came" stays, as that is no guess.
- A warning that comes while we are still finding you waits until we know where you are, and is then given if it still
  holds.
- After a break or a restart there is no way back until GPS says where you are now. "Finding you" then says "The map
  shows where you last were."
- The one exception is a trail that is closed from end to end. Whoever is out on it still gets the way back, always with
  the warning. The watch then has the arrow and the distance under the `closed` sign. Someone who has left such a trail
  is led back to it only after asking for the way back. Until then "Off the trail" has no arrow, and says "The trail is
  listed as closed."
- No other direction leads along or over a closed part, neither as an arrow nor in words. Never suggest a detour nobody
  has checked: "The trail is 200 ft away, past a closed part. Stay off that part."
- "Closed part ahead" is only for a closed part on the way you are walking. One that is only near, such as another
  branch at a junction, goes in the line under the band, with the same buzz and taps.
- "Turn around" under it needs a way back, and that way has to be behind you. Otherwise it is "It starts in 240 ft.
  Don't go past it."
- "You're back" also comes a little off the trail, as the car may be there. Whoever taps "Walk on" gets the usual words.
- The way back gets a time from a quarter mile on. Before that the distance says enough. When its climb isn't known, it is
  "About 35 min on level ground, there at about 2:35 PM."
- **A walk to follow** is a route of your own, or the walk of a hike that has only one: a loop, there and back, or one
  way. There the band says "On the trail" as everywhere, with "1.2 of 3.6 mi along it", and at its end "End of the
  walk". A trail system has no walk to follow, and neither has a hike with a closed part. Its total is never shown as
  what is left.
- How far along you are comes from the whole way so far. So the same path there and back, or a place the walk comes by
  twice, changes nothing. A loop can be walked either way round and begun anywhere, and then ends there.
- Coming by the start in the middle of a walk is not "You're back", unless you are on the way back.
- Someone who leaves their route is not led along another one. The band says how far back they left it, and the arrow
  points there only when no closed part is near, by the rule for the way back.
- Up on an arrow means straight on, so it is only shown while the phone knows which way you are facing. Otherwise the
  words name the direction.
- When the phone gives no place at all, the band is Ink with `gps-lost`. It says "Location is off", "No location" or
  "Precise Location is off" and where to turn it on, and the main button opens Settings.

## Signs

They are in [`Design/signs`](Design/signs), black, to be tinted: `arrow`, `tick`, `closed`, `paused`, `gps`, `gps-lost`,
and `find` and `my-hikes` for the two tabs. The app has copies in `Assets.xcassets/Signs`. They are our own because
Apple's symbols may only be used in apps for Apple products, and a sign has to look the same on every device.

- One meaning, one sign: the eight-sided `closed` sign is the same in the band, in a list, on the map and on the watch.
- A sign has its word next to it, except on the map. VoiceOver and TalkBack read the word and skip the sign. For the map
  they read what is on it, closed parts first.
- For everyday things such as back, share and search, use what each device has. That goes for the bar with the tabs too:
  Find, My hikes, and the device's own search.

## Screens

- The main button is at the bottom, within reach of a thumb: 64 points high, filled with Lake, and never two on a
  screen. Another button has an outline. On the watch the main button is as wide as the screen.
- A button that says what the app is doing, such as "Finding you", can't be tapped but has to be read: its words are Ink
  and never dimmed, and the main button is then filled with Mist.
- **The three numbers** are how far you have walked, for how long, and how far it is back. On a walk to follow they are
  how far is left, how long that takes, and about when you are done: "2.4 mi left", "1¼ h to go, about", "3:45 PM finish,
  about". When the climb isn't known, it says "on level ground".
- They change to the first three whenever we can't say how far it still is, instead of guessing: off the route or the
  trail, near or on a closed part, without GPS, during a break, and after a break or a restart until GPS says where you
  are now. Also on the way back, as the walk is not what matters then, and at the end.
- On the trail: the band, the map, three numbers, two buttons. Nothing covers the map but one button and the credit.
  With the largest text sizes the map and the numbers scroll away under the band's words, and the buttons stay.
- **Old closures** are said there too, for as long as the hike goes on and also after a restart: one small line under the
  three numbers, `!` in Care and "Closures are old, last read on December 17." in Ink. It never takes the place of a
  warning or a direction and never covers the map, which gives it the room. It doesn't move, buzz or come back, and
  VoiceOver reads it after the numbers without announcing it. Where no source reports closures, nothing is said. The
  watch has the same line under its two numbers, on the page of the buttons. On its face every line takes room from a
  direction or a warning.
- Its main button is "Way back", and "Keep hiking" while that leads. Next to it is "Pause or end". So ending takes two
  taps: a break has "Keep hiking" and "End hike". Someone who is back, or at the end of the walk, gets "End hike" and "Walk on".
- After "End hike" comes "Saved", with the map of where you walked, the distance and the time. Under 330 ft and ten
  minutes it asks first, "You've hardly left", as that was most likely started by accident. Then nothing is saved.
- **Building a route:** a map, one line that says what to tap, and under it what the route is so far: how long, which
  shape, and about how much time. Every tap lands on a trail, and the route takes the shortest way there that isn't
  closed. What makes sense next is a small button that says what it gives: "Loop, 1.6 mi", "There and back, 1.5 mi",
  "Undo", "Start over". A tap that can't be followed changes nothing, and says why where the hint was.
- From too far out to tell trails apart, the first tap only looks closer. The map doesn't move under the finger when the
  words below it change.
- "List" does the same without the map, junction by junction: the direction, how far, and what is there. With VoiceOver
  it is what opens first. A closed part is in the list too, with its reason, and can't be chosen.
- A route starts out with a name, such as "Norway Ridge Pathway, loop". It is at the top of My hikes and in Search, and
  is hiked like any other hike. Its climb isn't known, so its time is "on level ground".
- A trail that two hikes draw a little apart is one trail: what closes it for one of them closes it for routes on both.
- Before a route is shared, say what is in the file: its name and its line, and nothing about the hiker.
- A file can hold more than one line, or one with a gap. The longest line without a gap is opened, and the app says so.
- Corners: 18 points on buttons, 26 on sheets and large maps, 22 on smaller ones, 16 on the maps in a list. Shadows only
  on what lies on the map.
- Nothing moves for decoration. With Reduce Motion on, the map jumps instead of gliding.
- The gear on Find opens Settings. There the hiker picks the colors: the same as the iPhone, light or dark.
- **The first start goes straight to Find.** No question, no region to choose and no prompt. All trails of Michigan are
  there. From far out each is a dot on the map of the state, and a red one is closed. A tap from there only looks closer.
- **A hike whose map isn't on the phone** shows on the coarse map of the state. Under the map a quiet block says "The map
  isn't on this iPhone yet", which region it is, and has one button with the real size: "Get the map, 46 MB". The same
  block then shows how far it is, with "Pause" and "Cancel". Once the map is there, the block is gone and the map
  changes in place.
- **Maps wait for Wi-Fi,** and say so, with "Use cellular now". The hyphen in "Wi-Fi" is one that never ends a line.
  What went wrong is said in words, with "Try again".
- **Starting without the map** asks once: what is missing without it, and that it can't be had where there is no signal.
  Getting the map is the main button, "Start without it" is the other.
- **Maps,** in Settings, lists every region: its counties, how many trails, how large it is and what can be done. Those on
  the phone come first, and nothing changes its place while the page is open. Deleting asks first, and says what stays.
- New trails and closures come without a word when the app opens, and never during a hike. The list doesn't move under
  the finger for them.
- **Building a route from Find** first asks where: on the map of the state, or in the list with a search field. "Another
  trail" goes back to that until something is built.
- Settings also has "Save hikes to Apple Health", off at first. It is never shown as on while Apple Health doesn't allow
  it. Then a notice on Care ground says so, and where to allow it. Always write "Apple Health", as Apple asks, and
  don't use its icon.
- A hike that is in Apple Health too has two answers under "Delete this hike?": "Delete here and in Apple Health", and
  "Delete only here". One that the watch saved there says so, and that removing it may not work from the iPhone. While
  TrailGood may not add anything to Apple Health on the iPhone, the only answer is "Delete", with where to delete the rest.
- A small button for one of several steps is 48 points high, with an outline and round ends.
- Ask for the location only after a tap on "Show the nearest first" or "Start hike". Without it, the hikes are listed
  from A to Z: by the first letter of the name, without the signs before it. Numbers come after Z.
- On the map of an area a hike is a pin with its time. Where pins would cover each other, or there is no time to give, it
  is a dot.

![The opening screen, a saved hike with the map of where you walked, and My hikes with a small map for each hike.](Design/opening-and-after.png)

*Opening, and after the hike. Map data © OpenStreetMap contributors, trails from the Michigan DNR and the USDA Forest
Service.*

**A hike is shown by its own map**, also when it is small: in a list, in My hikes and on the watch. Never by a filled
shape or a drawing of its outline. That hides the trail, and says nothing about where it is.

- The walk is green. Where you walked is blue.
- There are no names, height lines or parking on it. Under 90 points wide there are also no roads and no other trails.
- Under 200 points wide its lines are 0.8 times as wide as on a large map, and under 90 points 0.6 times.
- A closed hike shows its trails as other trails, under one large `closed` sign. When only a part is closed, that part
  keeps its red dashes, and the sign is next to the word.

**The watch** says one thing: the sign on top, at least a third of the height, then the word, the number, and what it
counts to. On the trail the sign is the arrow back, and the tick only when there is no way back to show. The map is one
tap away. When the always-on display is dimmed, the ground is black, and the sign and the number keep the dark-mode
color of what is happening: Go, `#FFC12E` or Stop.

| On the watch | |
|---|---|
| Trails | The nearest twelve, and every trail that begins where you are. Then "All of Michigan". At a trailhead that trail is on top with "Start hike" under it. Until the watch may know where you are, the list has "Show the nearest first" and the regions. |
| All of Michigan | The regions by name, in each its parks, forests and counties, and in each of those the trails from A to Z. Every row says how many trails there are. A region that is one park opens that. |
| A trail | Its name, how far away it is, the notice, its length, the buttons by the rules of the phone, and its map. |
| During a hike | Three pages, one above the other: the buttons, the face, and the map. It opens on the face, and goes back to it when the wrist goes down. A tap on the face opens the map. |
| Buttons | "Way back" or "Keep hiking", then "Pause or end". Below them how far you hiked and for how long, that the closures are old, and what is wrong with the workout, if anything. |
| Map | Around you, with the way you walk up, or all of it after a tap on "Whole map". |
| Break | "Keep hiking" and "End hike" right under the word. What a break means comes after them. |
| Saved | Where you walked, how far and how long, and that the hike goes to the iPhone by itself. |

- "Closures are old" is said as on the phone: over the list, below the trail you stand at, and before the start. As the
  watch can't connect to anything, it says "Open TrailGood on your iPhone to get new ones." New ones come without a word,
  and the list doesn't move under the finger for them.
- The face has fewer words than the band, but **never says less about a closure**. When something else wins, the closed
  part is on a red line of its own, and the number gets smaller to make room.
- The whole face is in sight without scrolling, on the smallest watch too. With large text the word and the number, which
  are large anyway, give way first, and then the lines under them. Only buttons, a closed part and a problem may make it
  scroll.
- "Closed ahead" is the title on the watch, as "Closed part ahead" doesn't fit on one line. The number is how far it is,
  and under it "turn around" or "don't go past it".
- On a walk to follow the sign is the tick, and the number is what is left. The arrow back would point away from what the
  number counts.
- Ending takes two taps, also at the parking: the first is on the face and the second in a question. The double tap
  gesture does what the main button does, but never the tap that ends a hike.
- Before the first hike one question says what TrailGood needs and why. Then watchOS asks: location, notifications, and
  last Apple Health, which has several pages. Nothing is asked for on the trail.
- When the workout stops, the page of the buttons says so, and whether notifications can still warn with the screen off.
- Buttons are at least 50 points high. The ground of every other screen is black.
- With the wrist down the face stays, never the map.
- A tap on the wrist is one of Apple's own: the long buzz is `notification`, the short tap `directionUp`.

## Map

What you follow is loud. Everything else is quiet. From top to bottom:

| | Light | Dark | Edge in light mode | Line |
|---|---|---|---|---|
| You, the logo's shape upright, the way you face | `#0A47A9`, right half `#062F73` | the same | White | 47 high with its edge. A dot of `#0A47A9` when the phone doesn't know. |
| Closed | `#941210` | `#FF9A90` | White | 5.5 in dashes of 9 and gaps of 8, edge 9, with the `closed` sign |
| Way back | `#FFC12E` | `#FFC12E` | Ink | 7.5, edge 12 |
| What is still to come of a walk to follow | `#0F5233` | `#7BE0AB` | White | 5.5, edge 9. As the walk, but over where you walked: there and back, the same path is both. |
| Where you walked | `#0A47A9` | `#7DB4FF` | White | 4, edge 7 |
| The walk | `#0F5233` | `#7BE0AB` | White | 5.5, edge 9 |
| A part of a route that isn't on a trail we know | `#3C5155` | `#BACACC` | White | 3 in dots with gaps of 7, edge 6 |
| Other trails | `#24563B` | `#6FAE8A` | White | 2.4 in dashes of 7 and gaps of 5, edge 5 |
| Roads | `#FFFFFF` | `#59635C` | `#9D9A8C` | 4.2, edge 6. Small roads 2.2, edge 3.6 |
| Tracks and paths that aren't ours | `#A79F8B`, `#8A7D66` | `#5A5A4C`, `#6E6A59` | None | 1.2 and 1, in short dashes |
| Streams | `#5FA9D3` | `#2D6A8D` | None | 1.3 |
| Height lines | `#C5B188` | `#4E4A38` | None | 0.6, and 1.2 for every fifth |

In dark mode every edge is `#0C1210`, except around you, which stays white.

| Ground | Light | Dark |
|---|---|---|
| Land | `#EEF0E2` | `#19211C` |
| Woods | `#D3E2BE` | `#1F2F24` |
| Wetland | `#D9E6DC` | `#1D2E2C` |
| Sand | `#F3E6BD` | `#3A3524` |
| Water | `#A5D2EC` | `#123A52` |

- A trail system where the data marks no walk has all its trails drawn as the walk. If something there is closed and we
  can't show where, they are all drawn as other trails.
- Height lines need contour data, which our maps don't have yet. Until then the hills are lightly shaded.
- Everything down to the other trails has at least 7 to 1 with its edge, and at least 4.5 to 1 with every ground in this
  table. Two stand out by their edge instead: the way back in light mode, and you in dark mode.
- A route is drawn as the walk, and every other trail as other trails. A ring with "Start" is where it begins, and a
  smaller ring where it ends, when that is somewhere else. While building, all trails are drawn as other trails, so that
  the route stands out.
- On a walk to follow only what is still to come is drawn as the walk. The rest is under where you walked, as other
  trails.
- The signed way around a closed part is drawn as the walk, with "Way around" next to it.
- Closed is always dashed and has its sign, so it can be told from the walk without seeing red or green. A sign is left
  out where it would cover another one.
- Parking is a white P on a square of `#0A47A9`. Junction numbers, where we have them, are Ink on Paper.
- Names are Ink with an edge of Land, at least 12 points, and 14 on the trail. Water names are blue and slanted:
  `#0B3B5D`, dark `#9FD0EE`. Trail names come before road names when there isn't room for both.
  On the trail the way back and closed parts lie over the names, so that no name hides them.
- On the trail, up is the way you are walking. At home, up is north.
- Every phone screen with a map says "© OpenStreetMap contributors", in the corner of the large map or once under the
  small ones.
- The watch always uses the dark map, with lines 1.3 times as wide and no height lines, tracks or names.

## Website

[trailgood.app](docs/site.md) uses the same colors, type and words, in light and dark.

- Hikes are shown only by real screenshots of the app, with the credit for the map.
- The opening of the front page is the fold of the logo. Words stand only on its dark side. Dune is nowhere else.
- No scripts, no animation and no store badge before the app is in the store.

## Still open

| Question | Settled by |
|---|---|
| Does everyone understand "Way back"? Does "No closure listed" sound like "open"? | The three hikers who try the prototype |
| Is the map easier when up is the way you walk, or north? | The three hikers |
| Can the amber line and the names be read in full sun? | A walk outside with a real phone |
| Can the two warnings be told apart on the wrist? The watch only offers Apple's own taps, so they are built from those. | The Apple Watch trial |
| Is a week right for "Closures are old"? | The first invited testers, and how often a closure is news |
| Can the clock be read on the amber face? watchOS draws it white, and an app can't change that. | The Apple Watch trial |
