# Design guide

How TrailGood looks and talks. iPhone, Apple Watch and Android all follow it. The [rules for every
screen](ROADMAP.md#easy-to-use) come first; this guide says how to keep them.

It comes from two clickable prototypes and has not been tried with hikers yet. What they may change is
[at the end](#still-open).

![Three phone screens: a red band for a closed part ahead, a green one on the way back and an amber one off the trail. The way back is an amber line on the map. Three watch screens: the walk as a ring around the map, a red screen for a closed part ahead, and an amber edge off the trail.](Design/on-the-trail.png)

*On the trail, in light and dark, and on the watch. Map data © OpenStreetMap contributors, trails from the Michigan DNR
and the USDA Forest Service.*

## Logo

<img src="Design/logo/icon-light.svg" width="120" alt="The app icon: an arrow in two colors, tilted to the upper right."> <img src="Design/logo/icon-dark.svg" width="120" alt="The dark app icon."> <img src="Design/logo/icon-tinted.svg" width="120" alt="The tinted app icon, in grays.">

An arrow, split by one soft fold into two colors, **Lake** and **Dune**. The files are in [`Design/logo`](Design/logo):
the bare logo for light and dark grounds and in one color, and the three app icons.

| Part | From, top left | To, bottom right |
|---|---|---|
| Dark half (Lake) | `#053038` | `#157A80` |
| Dark half on the ground of the light icon | `#5CC4C2` | `#35A6A7` |
| Dark half on a dark ground | `#3FAEAF` | `#1C858C` |
| Light half (Dune) | `#FFEBCB` | `#F0BE86` |
| Ground of the light icon | `#187780` | `#073C45` |
| Ground of the dark icon | `#04262D` | `#0C4E56` |

- The icon never has a pale ground. Dune nearly disappears on it, most of all in a list on a white screen. Both halves have at
  least 3 to 1 against the ground of the light icon. The website uses the same picture on its light pages.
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
| Care | `#6B4300` | `#FFD27A` | Rerouted, out of season, closures unknown, an official weather alert, dark before you're back, an old forecast |
| Care ground | `#FDEECB` | `#3A2A08` | Behind those |
| You | `#0A47A9` | `#7DB4FF` | Where you have walked |
| Rain | `#4A3FAE` | `#B3A9FF` | How likely rain is, in the hours of the weather |
| Ink | `#0F2226` | `#F1F6F4` | Words |
| Soft | `#3C5155` | `#BACACC` | Less important words |
| Paper | `#FFFFFF` | `#0B1B1F` | The background |
| Mist | `#E9F2F1` | `#172B30` | Quiet blocks, such as "No closure listed" |
| Line | `#CBD9D8` | `#33494F` | Lines between things. Never the only way to see something. |

On the trail, the band at the top has one of four colors, the same in light and dark. On the watch only a warning has a
ground of its color, amber or red. Everything else is on black there:

| Band | Color | Words on it | Means |
|---|---|---|---|
| Green | `#0F5233` | `#FFFFFF` | You are right |
| Amber | `#FFC12E` | `#0F2226` | Look: you left the trail |
| Red | `#941210` | `#FFFFFF` | Closed |
| Ink | `#0F2226` | `#FFFFFF` | The app isn't guiding you now, or there is no trail to follow |

**Contrast.** Words have at least 7 to 1 on everything they stand on. The lowest is 7.0, Soft on Stop ground in light
mode. Stop never stands on Care ground, where it would have 6.8 in dark mode. Work it out again when a color changes.

## Type

Names, headings, numbers and buttons use **National Park**, a typeface drawn after the signs in US national parks
([SIL Open Font License](https://github.com/googlefonts/National-Park)). Everything else uses the device's own font.

| | iPhone and Android | Watch |
|---|---|---|
| What is happening now ("Off the trail") | 34, extra bold, and 17 bold in the small sign | 23, extra bold |
| The number that matters now | 28, extra bold | 33 to 40, extra bold, and 45 to 57 on the Big number screen |
| Name of a hike or screen | 31, extra bold | 23, extra bold |
| Line under what is happening | 20, semibold | 14 to 15, semibold |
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
| Hike (what you do and save: Start hike, Hikes) | Session, activity, recording, history |
| Trail (the path on the ground, and what you look for: Find a trail, 23 on this map) | Segment, way, and hike |
| Route (only what the hiker draws, makes of a hike of their own, or opens from a file) | Track, itinerary, plan, course |
| Plan (only the tab, for what comes before a hike) | A plan |
| The walk (what we suggest there) | Itinerary |
| 6.9 mi around (once around the outside of a trail system) | 6.9 mi loop, when nothing on the map shows it |
| All trails here, 11.6 mi | 11.6 mi hike |
| Your own way (the part of a route that goes where you once walked, on no trail we know) | Off-trail, custom path |
| From a hiker, Routes from hikers | Community, user route, by Anna |
| Photos from hikers, and the month of each | Recent photos, current conditions, live |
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
  miles an hour, and half an hour more for every 1,000 ft up, until the hiker's own pace is known or set. Then it is by
  that, and says "for you". When the climb isn't known, say "on level ground". Give no time for more than 20 miles: that is
  more than a day.
- How long it still takes on the trail starts out from the same rule, or from how fast you were on your last hikes, or
  from the pace you have set. The longer you walk, the more your own pace on this hike counts: after half an hour as much
  as what is usual. Rests don't slow it down, but the breaks you usually take on such a walk are in it. It is always
  "about", and changes only when it is clearly out: by 5 minutes, and by a quarter hour from about an hour on. The clock
  time of the end, "2:35 PM", is as rough.
- Distance: "1.3 mi". Under a quarter mile "240 ft", to the nearest 10. Kilometers and meters where the hiker has
  chosen them. VoiceOver says the units in full.
- Direction: "to your left" only while the phone knows which way you are facing. Otherwise "northwest".
- Date: "December 26", the day it was where the hiker is. Add the year when it isn't this one.

**Names of others**

- "iPhone" and "Apple Watch" have no plural and are never part of our name. Those of other hikers are "other phones".
- TrailGood is "on the App Store". "Sign in with Apple" is a name: "Sign in with Apple didn't work", not "the sign-in with
  Apple".
- Agencies, parks and trails are named as sources and places, without their logos, and never as if they stood behind us.
- Whose marks they are stands once in each place: at the foot of the website's first page, in the app under "Licenses and
  thanks", and in the README.

### Closures

Never stronger than the data, and always with who said it and when. It is the first thing under the hike's name.

| The data says | In a list | On the hike | Sign and color |
|---|---|---|---|
| Closed | Closed | **Closed.** The reason. Read from the Michigan DNR on December 26. | `closed`, Stop |
| Partly closed | Partly closed | **Partly closed: 1.2 mi.** What is closed, and how far from this walk. | `closed`, Stop |
| Rerouted | Rerouted | **Rerouted.** Follow the signs there. | !, Care |
| Outside its season | Out of season | **Out of season.** The listed season is April 1 to November 30. | !, Care |
| No source reports closures | | **Closures unknown.** None of our sources reports closures for this trail. Look at the sign at the start. | ?, Care |
| Only a note, such as one on a road that the trail touches | | **Closures unknown.** None of our sources says whether this trail is closed, but the National Park Service has a note on closures here. Look at the sign at the start. | ?, Care |
| Nothing listed | | **No closure listed.** Read from the Michigan DNR on December 26. That doesn't mean it is open: posted signs come first. | None |
| Nothing listed, read more than 7 days ago | | **Closures are old.** Last read from the Michigan DNR on December 16. None was listed then, but something may have closed since. Connect to the internet to get new ones. | !, Care |

- If two are true, the one higher up is the title, and the other is still said.
- Name the agency whose word it is: the Michigan DNR, the National Park Service or the U.S. Fish and Wildlife Service.
  Their notes stand under "What the National Park Service says", in their own words, before the elevation and the
  weather: they can tell when a trail opens again. Where the data leaves open whose closure it is, name both.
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
| A part that isn't on a trail we know | Not all on our trails | **Not all on our trails.** How much. The map shows where, in gray dots. We can't lead you along that. | !, Care |
| Its trails can't be read right now | Can't check this route | **Can't check this route.** We don't know what is closed there and can't lead you along it. | !, Care |
| A closed part beside it, or on the rest of those trails | Closed part nearby, or elsewhere | The same, and: A part of this pathway is closed, but not on this route. | `closed`, Stop |

- The first four can't be started. The main button is then "Change the route", and where nothing of it is on a trail we can
  show, "Draw another route".
- Never put a trail in place of one that isn't there anymore. The hiker changes the route, nobody else does.

**Your own way.** A route that you made of a hike may go where there is no trail we know: you have been there. So it can be
hiked again, but the app never makes more of it than it is.

- Its page has a second block, with ? in Care: **Your own way.** How much of it isn't on a trail we know, and that it goes
  there the way you walked. We don't know whose land that is, or if it's closed. That part of the line has dots, as on land
  that may be private. A row says "On 2 trails and your own way", or only "Your own way".
- The notice counts it as a trail that no source reports closures for: **Closures unknown.** Only something worse on the
  trails of the route goes before that.
- Where the hike was on a trail, the route is on that trail, and what closes the trail closes the route. Its own part may
  not go over or right beside a closed part either. Then the line in the table is: "We lead nobody along it, so you can't
  follow this route now." There is nothing to draw around it with, so the main button is "Draw another route".
- The same line in a file, also in your own, is a file from somebody: "Not all on our trails."

### Land that may be private

The data has trails on land that no record shows as public. The app shows them too, and says so in three places:

- **On the map** the line has dots. The dots of the chosen trail are in its line, which stays unbroken: only what is closed
  has gaps. Other trails like that are a row of dots, where the rest are dashes. Closed comes first: a closed part is red,
  whoever owns the land.
- **In a list** "May be private" is in the row, with ? in Care, under what is closed.
- **On the page** a second block under the closures: **May be private.** Why, in the words of the data. Follow the signs
  there. On the map its line has dots.

A route says it only when it goes over such land, with the names of those trails, and only that part of its line has dots.
That is so from the first tap, while it is drawn, and on the map of all your routes. The line of where you have walked never
has dots: it says where you were, not where a trail goes.
Such a trail can be started like any other. At a trailhead the button says "Look".

Of all other trails nothing is said about the land. Never write "public": that the data has no doubt isn't the same.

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
| **This trail is closed** | Red | `closed` | 1.1 mi back, the way you came. Follow posted signs. | One long buzz, three taps, when it is news during a hike |
| **Off your route** | Amber | `arrow` back to it | You left it 240 ft from here, behind you. | Two short taps |
| **Off your route**, on your own way | Amber | `arrow` to it | Your route is 200 ft to your left. | Two short taps |
| **End of your route** | Green | `tick` | 1.1 mi back, the way you came. About 35 min, there at about 2:35 PM. | One short tap |
| **Dark at about 5:40 PM** | Amber | | The way back takes about 1¼ hours. | One long buzz |
| **Thunder possible at about 3 PM** | Amber | | Forecast from 11 AM. The way back takes about 35 min. | |
| **Rain at about 3 PM** | Amber | | Forecast from 11 AM. The way back takes about 35 min. | |
| **iPhone battery is low** | Amber | | 25% left. The way back takes about 35 min. | One long buzz |
| **Left in 240 ft**, and at the junction **Turn left** | Green | `arrow` the way the walk goes on | Onto Shore Trail. 1.2 of 3.6 mi along it. | One long rising tap, unlike any warning |
| **Look at the map**, at a turn | Green | | In 240 ft. Follow the green line. 1.2 of 3.6 mi along it. | The same tap |
| **On your route** | Green | `tick` | 1.2 of 3.6 mi along it. | |
| **Not on the trail yet**, or on your own way **Not on your route yet** | Ink | `arrow` to the trail | The trail is 220 ft northwest. | |
| **On the trail** | Green | `tick` | 1.1 mi back, the way you came. About 35 min, there at about 2:35 PM. | |
| **Closed part nearby**, without a trail | Amber | `closed` | Stay off it, and follow posted signs. Closed part 120 ft to your left. | One long buzz, three taps |
| **Hiking**, without a trail | Ink | | 1.1 mi back, the way you came. About 35 min, there at about 2:35 PM. | |

- **A closure is never dropped while we know where you are,** except during a break. When something else wins, the line under it still says so:
  "Closed part 240 ft northeast."
- **The way back is shown only when one is known that stays clear of every closed part.** Then no warning takes it away:
  its button, its line on the map and its distance stay, also under a red band. With "Turn around" they are there on the
  phone without being asked for. On the watch the red face says "turn around", and the way back is on its map, one tap
  away. When there is none, say "We know no way back that avoids the closed part" and show no direction. On the face of
  the watch that is "We know no way back around it", as more wouldn't fit. The map still shows where you walked. That is
  always so on the closed part of a trail that is open elsewhere, and when we can't place a closure. Where nothing is
  closed, say "We know no way back along the trail".
- Going straight over a junction that a closed trail also comes to, or crosses, is not walking on it. So the way back may
  do that. It never uses any length of the closed trail, not even a footbridge of a few feet. Where the map only shows
  two trails that stop short on either side of a closed one, there is no way across.
- An arrow is rough: it has eight directions and looks 65 ft ahead. So within 100 ft of a closed part, or more when GPS
  is less exact, there is none for the way back, and no "straight on" or "to the left" in words. The band then says "Look
  at the map" and "Follow the yellow line." "The way you came" stays, as that is no guess.
- A warning that comes while we are still finding you waits until we know where you are, and is then given if it still
  holds.
- **What comes later** is said once, while there is time to turn around, and takes the band only while all is well: over
  "On the trail", "On your route" and the way back. It stays for two minutes, or until "Way back". Off the trail or off
  your route it goes in the line under the band: "Rain at about 3 PM." It waits while anything about a closed part is
  said, while we are finding you, and during a break.
  - Dark means that one needs a lamp. It is told when the way back takes until then, with a quarter of an hour to spare,
    unless the walk ends before. When no way back is known, the time you've been out counts instead: "That's in about as
    long as you've been out." Who starts in the dark isn't told.
  - Where the forecast has only one chance for six hours, it says so: "Thunder possible between 3 PM and 9 PM", never "at
    about 3 PM".
  - An alert that was on the phone before the start is on the trail's page, and isn't told again. One that comes with newer
    weather is told, also if it holds already.
  - Rain, snow and thunder are told an hour ahead, if you are still out then. They are from the last forecast on the
    phone, which never gets a new one during a hike, and after a day it says nothing.
  - A severe official alert for where you are is told an hour ahead too, also when you will likely be back by then, and it
    takes the place of anything else that is told about later. It has its own official name. One that held at the start
    was on the trail's page and isn't told again.
  - The battery is told when it would hardly last for the way back, or at 15%, and not while it charges. Each device
    tells its own. The watch has no weather, so it tells nothing of that.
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
- **The next turn.** On a walk to follow the band says what to do where the walk could be left for another trail we know.
  A bend of the same trail is no turn, and neither is a junction where nobody would go wrong.
  - The words are "Left in 240 ft", "Right in", "Keep left in" and "Keep right in" at a fork, "Straight on in" only where
    another trail could be taken for the way, and "Turn around in" at the far end of there and back. At the junction they
    are "Turn left", "Turn right", "Keep left", "Keep right", "Go straight on" and "Turn around". Junctions a few steps
    apart are one.
  - It is there from half a mile on, and gone once the turn is taken. The line says the name of the trail that comes next
    when that is another one and the data has its name.
  - **A wrong hint is worse than none.** Where the lines don't make it clear which way is meant, it is "Look at the map" and
    "Follow the green line", without an arrow, and only from 330 ft on. There is nothing while we aren't sure where on the
    walk you are or which way round you go, when GPS is less exact than 65 ft, and within 100 ft of a closed part.
  - We don't know every path. So never write that there is no other junction before it, and never "the next junction".
    Neither is there a hand where the walk leaves the junction to the other side at first, as a hook in its line does.
  - It goes as soon as fixes get too poor to use, or stop for some seconds while you walk. The last good one says nothing any
    more then. Who stands still keeps it.
  - Its arrow shows how the walk goes on for who comes along it, not where to point the phone. So it is the one arrow that
    doesn't turn with you, and that is there also while we don't know which way you face. But who stands near a turn and by
    the compass faces more than about 60° away from the way the walk comes there would take the arrow for another trail. They
    see "Look at the map", until they face that way again or walk on.
  - **Everything else goes first.** Whatever is higher up in the table takes its place, and so do a break, the way back and
    being off the route. Only under something that comes later does a near turn stay, in the line: "Right in 240 ft."
  - You are told of it once, about 20 seconds before, and never within 10 seconds after a warning, whichever device that came
    from. A warning that comes then cuts it off, and no warning ever waits for a turn. A missed turn is "Off your route", and
    nothing more. When the app was closed on the way, or a part of the trail turned out to be closed, you aren't told again.
  - Only one device tells it: the watch, when it says that it has, also with the iPhone's screen on, which shows it all the
    same. That is unlike a warning, of which two are better than none.
- **Without a trail** there is no "On the trail" and no "Off the trail", as the app can't know where you want to go. The
  way back is the way you came, without the loops in it, and "You're back" is where you began. Closed trails around you
  count as everywhere: a warning near one and on it, and no way back along one. A line from GPS is too rough to tell which
  side of a closed trail it is on, so close to one the way back follows the open trails on the map next to where you
  walked, and there is none where they don't lead on. Where a part of the way is missing, or was a drive, say so and where
  the start is: "We can't lead you back the way you came. The start is 1.2 mi northeast, in a straight line." That is no
  way to walk, so it has no arrow and no line on the map.
- Up on an arrow means straight on, so except for the next turn it is only shown while the phone knows which way you are facing. Otherwise the
  words name the direction.
- When the phone gives no place at all, the band is Ink with `gps-lost`. It says "Location is off", "No location" or
  "Precise Location is off" and where to turn it on, and the main button opens Settings.

## Signs

They are in [`Design/signs`](Design/signs), black, to be tinted: `arrow`, `tick`, `closed`, `paused`, `gps`, `gps-lost`,
and `find`, `plan` and `hikes` for the tabs. The app has copies in `Assets.xcassets/Signs`. They are our own because
Apple's symbols may only be used in apps for Apple products, and a sign has to look the same on every device.

- One meaning, one sign: the eight-sided `closed` sign is the same in the band, in a list, on the map of a hike and on
  the watch. The map with all trails has no sign: a closed one is [a quiet red line](#map) there.
- A sign has its word next to it, except on the map. VoiceOver and TalkBack read the word and skip the sign. For the map
  they read what is on it, closed parts first.
- For everyday things such as back, share and search, use what each device has.

## Screens

**One map, one sheet, one bar.** The map fills the whole iPhone, under every screen. What you read and tap lies on a
sheet over it, and the bar with Find, Plan and Hikes floats at the bottom. Going from one screen to another moves the
sheet and the camera. The map itself is never a new one.

### The map stays clear

- With the sheet down, the bar and what lies on the map cover less than a tenth of the screen. Measure it when something
  is added.
- **Nothing on the map has a box.** Scale, credit and compass stand on the map itself, with a thin edge in the color of
  the land, as names have. A button on the map is a circle of 40 points, see-through, with a target of at least 44.
- **Compass:** in the upper right corner, under the status bar. It shows north, and a tap turns north up. On the trail a
  tap changes between north up and the way you walk. Two fingers turn the map only from 20° on: whoever only wants to look
  closer keeps north up.
- **Scale:** in the lower left corner, just over the sheet or the bar: a line with a mark in the middle, and over it
  what it is and how long that takes: "¼ mile, about 5 min". The time is by the hiker's own pace, from ¼ mile to 2
  miles. It takes round lengths only: 100, 200 and 500 ft, ¼, ½, 1, 2, 5, 10, 25 and 50 miles.
  In meters 50, 100, 200 and 500 m, and 1, 2, 5, 10, 20, 50 and 100 km, with a time from 500 m to 2 km.
- **What the rain map says** is "Heavy rain where you are" or "Dry where you are" for the time that is chosen, and of the
  radar also when it saw that: "Dry where you are, seen at 2:10 PM". Where no radar reaches it says "Not known where you
  are" and has a gray veil. Opened from a trail it is about that: "Dry at Norway Ridge Pathway". Without the location it
  is about the middle of the map, which then has a ring: "Dry at the ring on the map".
- **Its colors:** violet is rain, copper is rain with snow or ice, and blue is snow. More is darker on a light map and
  brighter on a dark one. Copper and not pink, as pink and the blue of snow look the same to whoever doesn't see red and
  green. The rain lies under the trails and the names.
- **Kind of map** is the button under the compass, three layers. A tap opens a small card next to it, on Paper: "Map" and
  "Mountain", each with a picture of the same place, and on Find under a rule "Rain map". The one that is on has an edge
  of Lake and a tick. The map changes at once under the open card, and stays where it is. The card goes with a tap on the
  map or on the button, and never comes by itself. The sheet goes down for it, so that more of the map is in sight. With the largest text the kinds stand one under the other. One more
  kind is one more picture.
- With Mountain on, one sentence in the card says what the lines are, "Close up there's a line about every 20 ft of
  height, and a strong one every 100 ft", or what is missing here: "The height lines of Northeast Michigan aren't here
  yet", with "Get the height lines, 6 MB". The hills and colors are there all the same.
- The choice is kept, for all screens. During a hike the button is there too, while there is room for it.
- **The button to go to where you are is always there,** in the same place, so that a tap brings you back from anywhere.
  Its arrow is filled while you are in the middle, or the map goes along with you.
- A tap on the bare map puts everything else away, but not that button, and another tap brings it back. A warning always
  brings it back.
- "© OpenStreetMap contributors" stands in the lower right corner. "© OpenStreetMap" is enough there, and a tap shows it
  in full, with what else the map is made from.

### The sheet

- Three heights: **low**, where only the bar or the first line is in sight, **half**, and **tall**, up to under the
  status bar, and never nearer than 36 points to the top, or iOS takes a pull on the handle for Notification Center. It
  follows the finger and stops at the next height in the direction of a flick. At its tallest its content scrolls.
  Pulling down from the top of the content pulls the sheet.
- The camera takes the sheet into account: what a screen is about lies in the part of the map you can see.
- With VoiceOver the handle says the height and changes it by swiping up or down. Everything works without dragging: a
  tap on the handle goes to the next height.
- With the largest text sizes the sheet opens tall, and the numbers stand one under the other.
- A page on top of a tab, such as a trail, has a close button, an X in a circle, in its upper right corner. A page of
  Settings has a back button in its upper left corner. The bar isn't there on such a page, so that the main button is at
  the bottom.

### The bar

- One row of 68 points, 12 from the edges, round ends: **Find, Plan, Hikes**. What you are on is Lake, on a ground of
  Mist that slides from one to the other.
- On Find at its lowest the first part is the search: "Find a trail", and under it how many are on the map: "23 on this
  map". It also says what filter or word is on. A tap opens the sheet at half, with the cursor in the search field.
- **Settings isn't in the bar.** It is a button with its name on Hikes.
- **At a trailhead,** on Find with the sheet low, a second row over the bar says "Sleeping Bear Point Trail" and "You're
  at the start", with "Start". It is only there with an exact place, within 330 ft of where a trail starts, when nothing
  there is closed and its map is on the iPhone. When closures are unknown or old, or the land may be private, the button
  says "Look", and opens the trail. When several start there, it says how many, and opens the list.

### Find

- From top to bottom: the search field, "Name or place"; the filters "Near me", "Under 2 hours", "Loops", "Hilly",
  "Flat" and "All of Michigan", of which several can be on; how many trails there are; the weather in one line; the
  list.
- The list is what is on the map, the nearest to its middle first. It follows when the map comes to rest, and stays as
  it is while a finger is on it. With a word in the search field it is all of Michigan: "80 trails in Michigan".
- Without the location it works the same. "Near me" asks for the location, and nothing else on Find does.
- **A row** has the small map, the name in up to three lines, and then one line each: "About 1¾ hours · 3.6 mi"; "There
  and back, 700 ft up"; the place. A trail system has "11.6 mi of trails" and no time. Something closed, rerouted or out
  of season has its sign and word in the row, and so has land that may be private. "Closures unknown" isn't in the row but on the trail's page: nearly every
  trail would have it, and then nobody reads it.
- When nothing fits, say so and what to do: "No trail by that name. Try only a part of the name, or the place.", "None
  on this map. The nearest:".
- Closing a trail goes back to the list where it was, and the map to where it was.
- Old closures are a warning over the list, with "Look for new ones" and what came of it.
- The weather is for the middle of the map, and says so under it, with from when it is: "Forecast from 10 AM, for the
  middle of this map". Out on the lakes there is no forecast, and the middle of all of Michigan is there. Then it is for
  the first trail in the list: "Forecast from 10 AM, at the first trail here". A tap on it opens the rain map. With a word
  in the search field it isn't there: the list is then not of this map.

### The rain map

- It opens from the button on the map, from the weather on Find and from a trail's page, and the X goes back there. The map
  glides out to about 150 miles across, as rain is seen from farther out than a trail.
- The sheet stays low. On it are the time, "Radar, 2:10 PM" or "4 PM", what it says for that time,
  what the colors mean, and "Forecast from 10 AM. Made from NOAA data." The button to play it and the slider are at the
  bottom, within reach of the thumb, and stay there when the words change.
- It plays once by itself and stops at the last hour. A tap or the slider stops it before. With Reduce Motion, VoiceOver
  or the largest text sizes it only plays when asked. The slider reads out the time and what it says.
- Without a signal it is the one from the last time, and says from when. When none of its hours is left, or there never
  was one, it says that, with "Look for newer weather" and what came of it.

### A trail

- From top to bottom: its name and place; three numbers; the notice about closures; what else to know before setting out,
  on Care ground: an official alert for the time of the hike, and "Dark before you're back"; the block for a map that isn't
  on the iPhone yet; elevation; weather; daylight; good to know; sources. The main button is "Start hike", and "Directions"
  next to it.
- The three numbers are time, distance and climb: "1 hour" with "about, for you" under it, "2.1 mi" with "loop", "310
  ft" with "up in all". Until something is known about the hiker's pace, it says "about". What isn't known says "Not
  known".
- **Elevation** is one line over the walk, with the highest place named and the height of the start. Sliding a finger
  along it shows the height and how far that is, and a dot on the map shows where. The heights are estimated from a
  model, so say "about" when it is read out. Say nothing about a part whose height isn't known, and leave a gap there.
- **Weather** is for the time the hike would take from now: "41°, rain from about 3 PM, while you're out." Then hour by
  hour, those of the hike on Mist. It always says from when it is: "Forecast from 10 AM", and when that is old. An
  official alert stands over it, in its own words, with who said it. Of a long one the first lines show, with "Read all of
  it". The notice at the top has only its name and when it holds. Without a time for the hike it is for the next 12 hours.
- The line says "rain from about 3 PM" when rain is at least as likely as not, and "rain possible around 3 PM" from a
  chance of 20% on. Thunder is "possible" from 30% on. Below that it is about the sky: "41°, partly cloudy". It never says
  that it stays dry, nor that there are no alerts, as there can always be newer ones than the phone has.
- **Daylight** says how much is left: "Dark at about 5:40 PM. That leaves 5 hours." When the hike would end in the dark,
  the notice at the top says so, "Dark before you're back", with how long the walk takes. Once it is dark, this block is
  on Care ground: "It's dark now. It gets light at about 7:40 AM."
- Next to the close button are the star, which makes the trail a favorite, and the share button. A trail is sent as a link
  with its name and place, and nothing about closures: the phone that opens it has its own, and may have newer ones.
- **Photos from hikers** are a row in the order along the trail, after daylight: squares of 92 points, each with its month,
  "Dec 2026". Without any there is no row, and nothing says that there is none. Under it: "Each shows how it was that month, and
  not that the trail is open now." A photo never counts as a sign that something is open, dry or cleared.
  - A tap opens one as large as the screen, and swiping goes to the next. Under it are the month, "From a hiker, 1.2 mi from the
    start", and that it shows how it was then. In a trail system, and where a part is closed, nobody can say how far it is from
    the start, so it says nothing about that.
  - "Report this photo" asks why, in plain words, and sends that without an account. "Hide this photo" asks first and tells nobody.
    Both take it from this iPhone at once and for good, also without a signal. Under them: "Are you in this photo? Ask us to
    remove it", which leads to that part of the rules on trailgood.app.
  - VoiceOver says what is known, as nobody has described the picture: "Photo from a hiker, on Norway Ridge Pathway, 1.2 miles
    from the start, December 2026".
  - They come ahead of time and never because somebody looks: over Wi-Fi only, for the regions whose maps are here. The switch
    "Photos from hikers" in Settings, under the maps, says how much room they take. Turning it off deletes them.

### Plan

- "Draw a route" is the main button. Under it "Favorites", "Your routes" and "Open a route from a file". The map over it
  shows your routes that can be walked.
- **Favorites** are the trails and routes with a star, in one list, the last one first. A route is there or under "Your
  routes", which then says "Your other routes", and never in both. Only the hiker sees what has a star.
- A route's row is a trail's: "About 1¾ hours · 3.9 mi"; "Loop, 440 ft up"; "On 3 trails".
- **Drawing** has the whole map. The first line says what to tap: "Tap a trail to start", then "Now tap where to go".
  From then on the sheet has how long, how far with its shape, and how much up, and they change with every tap. Under
  them "Undo", "Back to start" and "Save route".
- "Back to start" goes back the same way. Where there are other trails to go back on, it asks which: "Loop, 3.9 mi" or
  "There and back, 4.2 mi".
- Every tap lands on a trail, and the route takes the shortest way there that isn't closed. From too far out to tell
  trails apart, a tap only looks closer, and the first line says so. The map doesn't move under the finger when the words
  change, but for the end of the route, which never stays under the sheet. A tap that can't be followed changes nothing,
  and says why where the hint was, or over the numbers.
- A new drawing opens at the trail nearest to you, unless you have moved the map: then it stays there.
- "List", a button on the map, pulls the sheet up. It does the same without the map, junction by junction: the
  direction, how far, and what is there. With VoiceOver it is what opens first. A closed part is in the list too, with its
  reason, and can't be chosen.
- Leaving with something drawn asks first: "Leave without saving? The route you drew is gone then."
- A route starts out with a name, such as "Norway Ridge Pathway, loop". It can be renamed, is found by the search, and
  is hiked like any other hike. Its page is a trail's page, with "Change the route", "Rename" and "Delete this route"
  at the end. Changed, it keeps a name you gave it, and one it got by itself goes with its new shape.
- A trail that two hikes draw a little apart is one trail: what closes it for one of them closes it for routes on both.
- **Sharing** is one tap on the button next to the name, and then AirDrop, Messages or whatever the phone has. A drawn route
  goes right away, as its file has only its name and its line, and nothing about the hiker. One made of a hike, and a
  hike, first say that the line is where you walked, and shows where your home is if it begins there. When you were where
  is only in the file of a hike when you tap "Share it with the times". That is a button and no switch, which would still
  be on for the next one who gets the file.
- **A route made of a hike** looks like any other. "Made from" says which hike. It has no "Change the route" while a part of
  it is your own way, as only trails can be drawn along. Deleting the hike leaves the route, and the question says so.
- A file can hold more than one line, or one with a gap. The longest line without a gap is opened, and the app says so.
- **Publishing a route** is one quiet line, "Publish this route", at the end of the page of a route of the hiker's own. Nothing
  else ever asks. The line says how it stands: "Waiting", "Published", "Not used". It is switched off so far.
  - Its page shows exactly what others get, and nothing else: the line alone on the map, the name and the length. Then, in short
    lines: a person looks at it first, it can be taken back, who has saved a copy keeps it, and what our server sees.
  - When a route can't be published, one notice says why, and there is no button. Say "may be on private land", as we don't
    know it. Only a route that stays on our trails, without a closed part, can be published.
  - "Sign in with Apple" comes only after a tap on "Publish". Over Apple's own button, which nothing may change, it says that we
    ask for neither the name nor the email address.
  - "Not used" always comes with its reason. Without a signal it says "Waiting for a connection", never that something went wrong.
  - The length is the one along the trails, and the same number everywhere: for who publishes it, in the lists, and on the page
    that others open.
  - "Delete your account" is under "Your data", and asks first. It says what goes and what stays. Without an answer, as when a hike
    begins meanwhile, a notice says that it didn't finish and can be done again, and each route is "Not known". Never say that it
    is deleted then, nor that it isn't. What still waited to be sent is "Not published" from then on, also when the deletion didn't
    work, and goes only after another tap on "Publish".
  - One that was published with another Apple Account is "Not known", and never gone. Taking it back waits for that account, and
    the page says so. The same goes for one of which nobody knows with which account it was published. "Sign in" is its main button
    then.
  - Deleting a route takes it back first. When that can't be written down, the route stays, and the app says so.
  - A route of the hiker's own never looks like one from a hiker, also not in the days after it was taken back.
- **A route from a hiker never looks like one of our trails.** "From a hiker" is on its line in every list, with the sign of a
  person. On its page it stands right under the name, and again in a notice before the closures: that it isn't one of our
  trails, and that we haven't walked it. Never say who made it, or when.
  - It is in a group of its own, "Routes from hikers", after what we say about a trail, and is never mixed into a list of ours.
  - What we know about its closures is worked out each time it is opened, as for every route.
  - Saved, it is a route of one's own and looks like one. Reported, it is gone from that iPhone at once.

### On the trail

- **Small while all is well, large when it matters.** While the band is green and has nothing to do for the hiker, it is
  a small sign on the map: the tick, "On the trail" and "0.6 of 2.1 mi". So is "Hiking", in ink, on a hike without a
  trail. Everything else that is amber, red or ink is the large band across the top, over the status bar, and so is
  anything about a closure. A warning comes at once, and only goes when it is over. "Keep going" and "Turn around" are
  the small sign, with "Follow the yellow line", as long as nothing is wrong. "You're back" and "End of the walk" are
  large, as they ask for something.
- **The next turn is in the small sign too,** so that the map with the junction stays clear: the arrow, "Left in 240 ft" and
  under it "1.2 of 3.6 mi", or from 330 ft on "Onto Shore Trail". Nothing marks it on the map, where the line itself shows it.
  With the screen off it is a notification like a warning, with the usual sound of the iPhone instead of ours, and it is
  taken back once the turn is behind you. With the screen on the phone only gives one strong tap.
- **The sheet at its lowest has three numbers:** what is left, when you are done, and your pace: "1.5 mi left", "12:15
  PM finish, about", "25:45 your pace, a mile". On the way back they are "0.7 mi back", "11:55 AM there, about" and your
  pace. Then the two buttons. A tap on the bare map leaves only the numbers, the button to go to where you are, and the small
  sign while that leads back or a turn is near.
- **The map goes along with you,** you a little below the middle, so that there is more to see of what comes. Once a finger
  has moved it, it stays there, until you tap the button to go to where you are. That one is always there: with the
  largest text it goes before the compass, and that before the kinds of map. The one for all of it comes with it once the
  map was moved.
- They change to how far you have walked, for how long, and how far it is back whenever we can't say how far it still
  is, instead of guessing: off the route or the trail, near or on a closed part, without GPS, during a break, and after
  a break or a restart until GPS says where you are now. Also where there is no walk to follow, and at its end. When the
  climb isn't known, it says "on level ground".
- **Pulled up,** the sheet has elevation, with where you are on it and how much there is still to go up; the time: how
  long still, with how sure that is, "40 min to go, 35 to 45 min", how long you have been walking and your average; and
  what is ahead: rain, sunset, the end.
- While the watch measures the hike, the pulled-up sheet also has "Heart rate" between the time and what is ahead: "128",
  "beats a minute", "From your Apple Watch". It comes and goes by the same rules as on the watch. Without the hike in front
  the iPhone forgets it, and has a dash until the next one comes.
- Your pace is that of the last few minutes of walking. During a break and right after one there is a dash.
- What is ahead comes in the order of time: "Rain, about 3 PM", "Sunset, 5:40 PM", "End of the walk, about 12:15 PM". Rain
  is there when it is likely to begin within 6 hours, by the last forecast on the phone. What has begun isn't ahead.
- How much there is still to go up is only said where the heights along the walk are known. The climb of the whole walk
  doesn't say where on it that is.
- The main button is "Way back", and "Keep hiking" while that leads. Next to it is "Pause". So ending takes two taps: a
  break has "Keep hiking" and "End hike". Someone who is back, or at the end of the walk, gets "End hike" and "Walk on".
- **Old closures** are said there too, for as long as the hike goes on and also after a restart: one small line under
  the three numbers, `!` in Care and "Closures are old, last read on December 17." in Ink. It never takes the place of a
  warning or a direction and never covers the map. It doesn't move, buzz or come back, and VoiceOver reads it after the
  numbers without announcing it. Where no source reports closures, nothing is said. The watch has the same line under
  its two numbers, on the page of the buttons. On its face every line takes room from a direction or a warning.
- **A hike is on the iPhone and the watch at once.** The usual screen comes up by itself on the other one, and nothing is
  asked twice. One small line says where it is recorded, and nothing else is different: "Recorded on your Apple Watch",
  in Soft under the three numbers, with the sign of that device. The one that records has no such line.
- When contact is lost the line is in Ink and says since when: "No contact with your Apple Watch since 2:40 PM. Your iPhone
  records now." It doesn't buzz or cover anything, as the hike goes on. Only an iPhone in a pocket that can't go on by
  itself sends a notification, as something has to be done then. No line speaks of syncing or connecting.
- A warning comes on the wrist. The iPhone stays quiet only once the watch has given the same one: rather two than none.
- A hike that begins or ends on one device shows on the other once it is saved there too. On a full one the hike goes on as it
  was, and the line that it can't be saved says what to do.
- What was tapped on one device counts at once on both. Until the other has answered, a few seconds at most, the buttons
  rest. Then this one does it alone.
- Ended on one while the hiker still walks with the other, nothing ends without a word: "Still hiking? This hike was ended
  on your Apple Watch at 2:40 PM, but you have walked on since." "Keep hiking" is the main button.
- With a hike already under way, a second one doesn't start beside it: "A hike is already under way on your iPhone. Here it
  is."
- With the largest text sizes the numbers scroll away under the band's words, and the buttons stay. When there is hardly any
  map left between the band and the sheet, the scale, the credit and the compass give way, and never lie on the band.
- After "End hike" comes "Saved", with the map of where you walked, the distance, the time walking and the climb, the pace
  mile by mile, and what the app has learned from it. First of all is "Save as a route", with "To hike it again later. It
  stays on your own devices." (Once routes can be published: "…, unless you publish it.") It asks for a name and starts out
  with one. If GPS was missing for a while, it says there that only the longest part becomes the route, and how much that
  is. Afterwards the same place says "Open your route". A saved hike in Hikes has it too. Nothing about it is sent, and
  sending a hike is never part of it.
- Under 330 ft and ten minutes "End hike" asks first, "You've hardly left", as that was most likely started by accident.
  Then nothing is saved. On the watch it says "Too short to save", with "Keep hiking" and "End".

### Hikes and Settings

- **What it says about a finished hike.** The pace of each mile leaves out the breaks, and the last bit has a line of its
  own from a tenth of a mile on. The climb comes from the heights of the trails, or from GPS where that was good all along.
  Otherwise it is "Not known". "Your pace is now 2.5 mph, from this hike and 8 others." When the hike taught nothing, say
  why. A year has the number of its hikes and their distance, and their climb only when it is known for every one.
- **The heart rate of a finished hike** comes after the pace, once the hiker wants it. Until then one quiet line offers it,
  "Show heart rate", and only to those with a watch. Whoever has turned it off in Settings isn't offered it again.
  - It is the average, the highest, and a chart drawn like the elevation, with a gap where nothing was measured. It is blue,
    like everything the hiker has behind them. Never red or amber: those are closures and warnings, and this is neither.
  - Only numbers. No zones, no calories, nothing about what is high, low, good or bad, and no advice.
  - An average needs measurements for at least 5 minutes and in a quarter of the hike. Below that it says there aren't enough.
    When a tenth or more is missing, it says how much of the hike it is from. The last minute counts by its length.
  - It is from one device or app, never mixed: whichever has the most minutes of the hike, and the watch when it has as many.
    What somebody typed in doesn't count.
  - While another app is in front the page has the room for the numbers and the chart, but not them. So they aren't in the app
    switcher.
  - Apple doesn't tell an app that it may not read. So never say it was refused, but what it can be: "Maybe none was
    measured, or it hasn't arrived from your Apple Watch yet. Or TrailGood isn't allowed to read it", and where to look.
  - VoiceOver reads each number with "beats a minute", and the chart in one sentence.
- **"Start a hike" is on top of Hikes,** in Lake as "Draw a route" is on Plan, with "No trail needed. It saves where you
  walk and leads you back." under it. It asks only what isn't clear yet: for the map of where you are, and for the
  location. Find has the same as "Start a hike without a trail" where it found no trail. It isn't on the map, which stays
  clear. Such a hike is called "Hike near Alpena", after the park or town of the nearest trail.
- **The hiker's own photos** are on the page of a finished hike, also right after it. Until there are some, one quiet line offers
  it: "Add photos", with "They stay on this iPhone. TrailGood keeps a smaller copy, and changes nothing in Photos." under it.
  It opens the system's picker, so nothing asks for the photo library, and the app sees only what was picked.
  - Under the heading "Photos" they are in a row, in the order of the walk: squares of 92 points, and under each where it was,
    "1.2 mi in". A tap opens it as large as the screen, swiping goes to the next one, and "Remove this photo" asks first.
  - The place comes from the time the photo was taken, and from its own location only when the time doesn't fit. Never guess one.
    Without a place it says "No place", stands last in the row, and isn't on the map. Under the row: "1 of them has no place on the
    map. We don't know where on the hike it was taken." Where the hiker came by more than once and only the location is known, it
    says "1.2 mi in or later".
  - On the map a photo is a round picture of 40 points with the edge that everything there has, and it lies on the line of the
    walk. Closer together than 50 points they are one picture, with how many in its corner on Lake. Names go out of their way. A
    tap opens the first one.
  - They come in one after the other: "Adding photo 3 of 12", with "Stop". What didn't come in is said in a sentence, and the
    others are there all the same: "Couldn't load 2 photos. They may only be in iCloud. Try again with a connection."
  - When the watch brings more of the hike, its photos get their places anew on that line, by the same rules, also on an open page.
  - Say "changes nothing in Photos", never that the original is still there: the hiker can have deleted it.
- **Showing photos to other hikers** is one quiet line, "Show photos to other hikers", under the photos of a finished hike. Nothing
  else ever asks, and without a photo it isn't there. The line says how many were sent. It is switched off so far.
  - First the hiker picks. Each photo has a round mark in its corner, and a picked one an edge of Lake. One that can't go is pale,
    has no mark, and says why under it: "No place", "Not on a trail". A sentence under the pictures says what that means.
  - Then each one stands by itself, exactly as others would get it: the very picture that goes, with its blurs, the spot on a small
    map, the trail and the month. Only the last one has "Send", so nobody sends one that they haven't come by.
  - The spot is the one of the walk, put on the nearest trail within 160 ft (50 m). A slider moves it along the way
    walked, half a mile to both sides. The dot moves at once and the map stays.
  - Faces and number plates are blurred before the hiker sees the photo. Always say that we can miss some. In "Blur more, or less"
    the photo is as large as the screen: a tap adds a blur or takes one away, and two fingers look closer. Each blur has a white
    edge there. What is under it is gone for good in the picture that goes, and still there in the hiker's own.
  - Before the first photo, one screen says what the hiker agrees to, in four short parts: own photos that others may see,
    no children and nobody who hasn't agreed, who looks at it before others do, and taking it back with the one exception. The
    company that checks it is named there, as Apple asks for that. "How this works" has the rest, and "The rules for photos"
    opens them on trailgood.app. Right over the button, and again each time over "Send", stands "By sending you agree to the
    rules, and confirm that you're 18 or older and took this photo yourself." With the largest text the buttons are at the end
    of it all. Changing what it says needs a new number in `HikerPhotos.asked` once anybody has said yes, and everybody is asked
    again.
  - "Sign in with Apple" comes only after that yes, with the account that routes have too.
  - Each one says how it stands: "Not sent yet", "Waiting", "Shown to others", "Hidden while we look at it", "Can't be used",
    "Taking it back". "Can't be used" always comes with its reason, in the words of `share/photos/words.js`, and never accuses:
    the check can be wrong. Without a reason that the app knows it says only "We can't use this photo. Pick another one."
  - "Photos you sent" under "Your data" has all of them, also from another iPhone, and the same account as "Published routes".
  - Whoever signs in with another Apple Account still has what they sent with the one before. It says "Not known", as we can't
    tell, and never that it is gone. Taking it back waits for the account that it was sent with, and the page says so.
  - "Next" and "Send" only work once the very picture that goes is on the screen.
  - If the list of what was sent is ever damaged, all of it is taken back, as some of it may already have been deleted here. The
    page says that, and that they can be sent again.
  - Removing a photo and deleting a hike take the sent copy back first, and the question says so. When that can't be written
    down, the photo stays.
- **Helping the map with a hike.** One quiet line, "Help the map with this hike", at the end of a finished hike's page, also
  right after the hike. Nothing else ever asks: no question, no badge, and nothing during a hike. The line says how it
  stands: "Waiting", "Sent", "Taken back".
  - Its page shows on the map exactly what goes, as the line of where you walked, and what stays here, as gray dots. What is
    left out at both ends lies under a circle of Soft. No other trail is on that map.
  - The two numbers are how much goes and how much stays here. "Leave out at both ends" has ¼, ½ or 1 mile, or 400 m, 800 m
    or 1.6 km, and the map changes at once. The choice is kept.
  - Say "drives that TrailGood notices", never that no drive goes: a slow one can look like a walk. So also say to look at the
    blue line first.
  - Under that, in four short lines: what goes, who sees it, for how long, and what our server sees. The sentence that says
    what you agree to stands right over "Send". With the largest text both are at the end of the page, so that nobody can
    send without having come by it.
  - Without a signal it says "Waiting for a connection", never that something went wrong. What hasn't left can be kept here
    with "Don't send it", and what has with "Take it back". Deleting the hike takes it back too, and the question says so.
  - A hike that begins stops all of it at once, also one that comes from the watch, and it goes on after the hike. Without
    contact the iPhone doesn't know of a hike on the watch, so say "while it follows a hike on this iPhone".
  - Say "a trail we draw with its help", never that the hike itself will be on the map.
- **Hikes** has what this year came to, "Your pace", and every hike with its map, how far, how long and when. The button
  "Settings" is next to the heading.
- **Your pace** is learned from the hiker's own hikes, or set by hand. It says from how many hikes, what it means for
  some walks, and how it works in three sentences. "Forget what it learned" asks first. When it
  couldn't be done, nothing is forgotten and it says "That didn't work. Try again."
- **Settings is short, because everything starts out right.** One page, with a line for each thing that says how it is
  now: your pace, units, warnings and safety; colors, kind of map, maps on this iPhone, turn the map with me, keep the screen on;
  Apple Health, Apple Watch; your data; help, about and sources. Something that doesn't work yet isn't there.
- **Each line opens a page of its own,** and only a switch or the colors are chosen on the first page. Lines lie on Mist,
  with a rule between each two. A line that says "Always" has no switch. A line with an arrow up and to the right leaves
  TrailGood, and says where to.
- **Help** has the answers people need on a trail in the app, so that they are there with no signal. "About and sources"
  has how new the trails, closures and weather are, "Look for new ones", where all of it comes from, and the licenses in
  full.
- **Units** start out as the iPhone has them: miles and feet or kilometers and meters, pace as minutes or as speed, °F
  or °C. An example on top changes with them, and so does the watch.
- **Warnings** can be turned off one by one: leaving the trail or your route, a turn, dark before you're back, rain and
  storms, low battery. Without the one for a turn the screen still says it, and nothing taps or sounds. The one for a closed part has no switch, only a line that says so. All are on at first, and the watch does
  the same. Without the first the band still says "Off the trail", and nothing buzzes. The sound can be off, and it
  vibrates all the same. "Try a warning" shows, buzzes and sounds as a real one, and says that it was only a try.
- **Apple Health** is a page of its own, with the switch, what it does and "Add 3 finished hikes" for those from before.
  "Save hikes to Apple Health" is off at first. It is never shown as on while Apple Health doesn't allow it. Then a
  notice on Care ground says so, and where to allow it. Always write "Apple Health", as Apple asks, and don't use its
  icon.
- **"Show heart rate"** is a switch of its own on that page, off at first. Apple's question comes only with it or with the line on
  a hike's page, and is for the heart rate alone. The number during a hike comes from the watch and isn't changed by it.
- A hike that is in Apple Health too has two answers under "Delete this hike?": "Delete here and in Apple Health", and
  "Delete only here". One that the watch saved there says so, and that removing it may not work from the iPhone. While
  TrailGood may not add anything to Apple Health on the iPhone, the only answer is "Delete", with where to delete the
  rest. If it waited to be sent to us, it stays here from the tap on, also when it couldn't be deleted.
  When that can't be written down, nothing is deleted, and the app says that it didn't work.
- **Your data** says what is on the iPhone, what leaves it and who sees that, and has everything to take along or
  delete.
  - "Save all hikes as files" makes a GPX file for each, such as "2026-12-20 Cedar Run Nature Trail.gpx", with its name, line and
    times, and hands over all of them in one go. It says how many, and which couldn't be saved.
  - "Delete all hikes" asks first, and has the same two answers as for one hike when any is in Apple Health. A hike under
    way stays, and so do the routes. It says how many are deleted, and what is still there and why. What waited to be sent to
    us stays here from the tap on, also when its hike couldn't be deleted.

### Maps on the iPhone

- **The first start goes straight to Find.** No question, no region to choose and no prompt. All trails of Michigan are
  there, each as a thin line from far out, and a red one is closed, all of it or a part. A tap from there only
  looks closer.
- **A hike whose map isn't on the phone** shows on the coarse map of the state. Under its notice a quiet block says "The
  map isn't on this iPhone yet", which region it is, and has one button with the real size: "Get the map, 46 MB". The
  same block then shows how far it is, with "Pause" and "Cancel". Once the map is there, the block is gone and the map
  changes in place.
- **Maps wait for Wi-Fi,** and say so, with "Use cellular now". The hyphen in "Wi-Fi" is one that never ends a line.
  What went wrong is said in words, with "Try again". During a hike a map on its way waits, and goes on by itself after it.
- **Starting without the map** asks once: what is missing without it, and that it can't be had during the hike.
  Getting the map is the main button, "Start without it" is the other.
- **Maps on this iPhone,** in Settings, starts on the map itself: the whole state with its regions. A filled region with
  a tick is on the phone, an outlined one says its size. A tap picks one, and a card says its name, how many trails it
  has and "Get the map, 61 MB". It starts with the region the hiker is in, so nobody has to know what a region is
  called. Names aren't written on this map: 13 of them have no room. The size has its number over its unit, as the
  regions in the south are narrow. The page opens with the sheet low, so that the map and the card are in sight, and a tap
  on a region in the list brings both back.
- Under it is the list of all regions, those on the phone first, and nothing changes its place while the page is open.
  "Get all of Michigan" is at its end, with what is still missing. Several maps come one after the other, and the rest
  say "Waiting". The top line says how many are here, how large they are and how much room is free. Deleting asks first,
  and says what stays.
- "Only on Wi-Fi" and "Keep them up to date" are switches, both on at the start.
- **Height lines are a part of the map** of a region: they come with it, are in its size, and go with it. Where a map is
  here without them, they are the only thing that is fetched, by the rules of the two switches, and it says their size.
- **Where the map is missing,** the offer comes to the hiker: over the bar in Find, once one looks closer than the rough
  map goes ("Rough map only", the region, "Get, 61 MB"), on the page of the trail, and in Plan over the trails kept for
  later. In time, while there is a signal, and never as a prompt. In Mountain it offers the height lines in the same way
  where only those are missing: "No height lines yet".
- The offer in Find is a row over the bar, like the one at a trailhead, which goes before it. It is only there with the
  sheet low. "Get" starts the map without leaving Find, and a ring then shows how much has come. A tap on the name opens
  all maps with this region picked. Once the map is there, the row goes.
- **What works with no signal** is in "Good to know" on every trail: "No signal: map, trail and closures are here."
- A hike goes on only with the trail and closures it began with. They are kept beside it, on both devices. Where they are
  gone, as with a hike of an older version, it is ended and saved, and one sentence says so. On the watch too.
- When the hike is on both devices and one of them has newer trails, both warn of what those list as closed on its way, as
  of every closed part. Older trails add nothing, as that can be open again. A trail that turns out to be closed from end to
  end is told at once. So is a closed part that nobody can place: "A part of this trail is closed. We can't show where on the
  map. Follow the signs there." With such a part no walk and no way back is shown. The same is said when not all closures on it
  could be read or sent to the other device. Those that are known are on the map. What was hiked stays as it is.
- New trails and closures come without a word when the app opens, and never during a hike. The list doesn't move under
  the finger for them.

### Everywhere

- The main button is at the bottom, within reach of a thumb: 64 points high, filled with Lake, and never two on a
  screen. Another button has an outline. On the watch the main button is as wide as the screen.
- A button that says what the app is doing, such as "Finding you", can't be tapped but has to be read: its words are Ink
  and never dimmed, and the main button is then filled with Mist.
- A small button for one of several steps is 48 points high, with an outline and round ends.
- Corners: 18 points on buttons, 25 on those of the watch, 28 on the sheet, 22 on smaller maps, 16 on the maps in a list.
  Shadows only on what lies on the map.
- Ask for the location only after a tap on "Near me", "Start hike", "Start a hike" or the button to go to where you are.
- On the map a trail is its line, from every distance, and from closer up it has its name. No dots, pins or numbers
  stand for trails. A filter or a search leaves only the lines of what it finds.

### Motion

- **Motion only shows what has changed:** the sheet comes from where it was, the line of a trail draws itself once when
  it opens, numbers roll to their new value, the tick of "Saved" closes, the map glides to what was tapped.
- 0.2 to 0.4 seconds, with a soft end and no bounce. Nothing repeats, nothing waits for a movement to end, and a tap
  during one counts.
- Nothing moves during a hike except the map, the numbers and a warning that comes.
- **The map never jumps under a finger.** A flick that would leave Michigan runs out at the edge, also with Reduce Motion
  on, and the trails stay on the map while it goes closer or farther out.
- With Reduce Motion on, the map jumps, the sheet and pages fade, and lines and numbers are just there.

![The opening screen, a saved hike with the map of where you walked, and the list of hikes with a small map for each.](Design/opening-and-after.png)

*Opening, and after the hike. Map data © OpenStreetMap contributors, trails from the Michigan DNR and the USDA Forest
Service.*

**A hike is shown by its own map**, also when it is small: in a list, in Hikes and on the watch. Never by a filled
shape or a drawing of its outline. That hides the trail, and says nothing about where it is.

- The walk is green. Where you walked is blue.
- There are no names, height lines or parking on it. Under 90 points wide there are also no roads and no other trails.
- Under 200 points wide its lines are 0.8 times as wide as on a large map, and under 90 points 0.6 times.
- On the watch it is drawn once, from the rough line of the list, and is a picture from then on. A route whose closures weren't
  looked at yet is drawn as other trails, not as a way to follow.
- A closed hike shows its trails as other trails, under one large `closed` sign. When only a part is closed, that part
  keeps its red dashes, and the sign is next to the word.

**The watch** says one thing at a glance. A hike has three screens, and the hiker picks one of them like a watch face:
touch and hold, swipe, tap. The choice stays until another one is made, on the watch or in the iPhone's Settings: the newest
one counts on both. All three say the same, in the same words:

| Hike screen | |
|---|---|
| Ring, what everybody has at first | The walk lies around the edge of the screen, clockwise from the top. Blue is behind you, green is ahead, a closed part is dashed in the red of the map, a white dot is the start, and a blue one is you. In it are the map and one number. |
| Map first | The map over the whole screen, and what is left and the time to go under it. |
| Big number | One number, and under it the climb of the walk with you on it. Where no heights are known it is a plain bar of the way. |

**The picker** has the three side by side, small, alive and real. The one in the middle is large. The neighbors peek in at both
edges, a tenth smaller and darker, so that everybody sees there is more. Over it stands "Hike screen", under it the name, and
three dots. A swipe or the crown brings the next one, never two at once, with the light tick of the system. A tap on the
middle one picks it: it grows to the whole screen. A tap on a neighbor only brings that one to the middle. The one used
now has the tick. It is the same view in three places:

- **At the first opening**, before anything else, with "Swipe, then tap one" and no tick, as nobody has picked yet. It
  shows a made-up walk that goes on slowly, so it needs no location. The picked one stays for half a second. Then comes
  "Trails near you". It comes until one was picked, and never in front of a hike: that has the ring until then.
- **During a hike**, after touch and hold, with the hike as it is right now. A warning comes in front of it.
- **At the end of the list of trails**, as a small watch with the name of the chosen one.

With Reduce Motion the walk stands still and nothing grows. With the wrist down nothing moves.

What matters most is next to the clock, as a sign and two or three words, or as the sign alone while all is well. What is too
long for there stands over the number.

| On the watch | |
|---|---|
| Trails near you | Once, after the first picker: "Your place stays on your watch and iPhone.", "Show the nearest" and "All of Michigan". Only the first leads to Apple's question. It isn't there when watchOS was asked before. |
| At a trailhead | That trail is on top of the list and fills the first screen: its map with you on it, under the walk its name, its length and what is closed, and "Start hike" at the bottom. A tap on the map opens its page. |
| Start and Map | Two tiles next to each other at the top of the list, in sight at once: "Start" with a hiker, for a hike without a trail, and the sign of the map. Only the trail of a trailhead is above them, and that newer trails couldn't be opened. The first one is "No trail" then. The full map opens around you, or with all of Michigan while the watch may not know where you are. |
| Trails | Below the two tiles: the favorites under a star, your routes, the nearest twelve and every trail that begins where you are under the arrow of a place, "All of Michigan", the hike screen, and "About". Until the watch may know where you are, it has "Near you" and the regions. |
| A row | Its own small map, and next to it the name, "~50 min · 1.7 mi", and the arrow of a place with how far away it is. A "?" after that means that something isn't known of it, such as its closures or whose land it is. Its page says what. What is known to be closed has its sign and words under both. With the largest text sizes the map is over the words. |
| Favorites | The trails and routes with a star, the last one first, as on the iPhone. After five comes "All favorites". Under them "Your routes" has the routes without a star, and is "Your other routes" when one has a star. Without any, none of it is there. |
| A route | Like a trail, without a word for that. Until it was laid on the closures on the watch its button turns a wheel and does nothing. One that can't be walked has "Other trails" and says why, and its map shows where. |
| All of Michigan | The regions by name, in each its parks, forests and counties, and in each of those the trails from A to Z. Every row says how many trails there are. A region that is one park opens that. |
| A trail | All in sight at once: its name, how long it is, how far away, what is closed or not known in two or three words, and the main button by the rules of the phone, mostly "Start", with the sign for directions next to it. Nobody scrolls to start. Below are its map, the notice in full, also "No closure listed", and what kind of walk it is. On the smallest watches a long name is smaller and leaves no room for how far away it is, so that comes below the button too. The few that are longer still end after three lines there, and are said in full below. |
| A question | Its title, a sentence only where the title isn't enough, and both buttons, all in sight at once, as "Too short to save" with "Keep hiking" and "End". Only a long notice makes it scroll. |
| During a hike | The crown turns three pages: the hike screen, the climb, the numbers. One turn brings the next one, however far it is, and so does a swipe. It opens on the hike screen, and goes back to it when the wrist goes down and when a warning comes. A tap on it opens the large map. |
| Climb | The heights of the walk with you on them, and what is still to climb. Without heights for the walk the page isn't there. |
| Numbers | How far you hiked, for how long, your pace, your heart rate, and the sunset: "1.2 mi", "0:31", "25:45 /mi", "128" with a heart, "5:02" with a setting sun. The heart rate is there from its first measurement on, and is a dash once the last one is a minute old. Without a workout or a measurement the row isn't there, and nothing is said about it. |
| Buttons | One swipe to the right, as in Apple's Workout app: "Way back" or "Keep hiking" over the signs for a break and the end, which fill the screen whatever the text size. Without a way back to ask for, the two signs are over each other. Below the edge of the screen, with a small arrow that there is more: that the closures are old, that its trail couldn't be opened, where the hike is recorded when that is the iPhone, and what is wrong with the workout, if anything. |
| Large map | The full map with your hike on it. North is up. The crown goes from close around you to all of Michigan. |
| Break | The sign for it, and "Keep hiking" and "End" right under that. What a break means comes after them. |
| Saved | Where you walked, how far, how long and how much up, and "Done". Below it the name, and that the hike goes to the iPhone by itself. |

- **The Action button** of an Apple Watch Ultra saves a tap, and never a question. It has to be chosen in the settings of the
  watch. The iPhone says so under "Apple Watch" in Settings, and nothing else asks for it.
  - A press starts a hike only when exactly one begins within 330 ft, of ours and of the hiker's own routes together, with an
    exact place. Else the list opens, from the top. So it does for a closed trail, for a route that can't be walked now, and when
    newer closures couldn't be opened.
  - The iPhone is asked first whether a hike is under way there. When it can be reached and doesn't answer, the list opens. When
    it can't be reached, or there is none, the hike starts.
  - What takes too long for watchOS doesn't start later either. The list stays.
  - Nobody has read what the list says of that trail. So whatever is said there, such as "Closures unknown" or "May be
    private", is a question first, with the name of the trail. Without any the hike starts right away.
  - During a hike it is "Way back", when that button is there too, and it only ever turns that on. Else it shows the hike
    screen. A break goes on, and a question waits for its own answer.
  - watchOS only gets "Start a hike" and "Way back" from us, never which trail or where.
- Routes and stars come from the iPhone without a word, and the watch changes none of them. What only the iPhone can do is said
  so: "Change the route on your iPhone to go around it."
- "Closures are old" is said as on the phone: over the trails near you, and before the start. As the
  watch can't connect to anything, it says "Open TrailGood on your iPhone to get new ones." New ones come without a word,
  and the list doesn't move under the finger for them.
- When newer trails and closures have made the app close, it goes on with those it had and says so in one sentence, on the list,
  on the page of a trail or route, and in "About the data": "Newer trails and closures from your iPhone couldn't be opened."
  On the list it comes above everything that starts a hike, at a trailhead in the card right over "Start hike", and a double
  tap doesn't start one then. With old closures it takes the place of "Open TrailGood on your iPhone to get new ones", as
  that wouldn't help. A route that has made the app close stays in the list as "Can't check this route". A hike from the
  iPhone that did so twice only goes on after "Still hiking?". One of the watch whose trail can't be opened any more goes on
  as a hike without a trail, and the watch says that it can't lead along the trail and may not warn of closed parts. It says so
  each time the app opens until the hike is over, and it stands under the buttons all along.
- **A warning has the whole screen**, in amber or red, whichever hike screen or page was open. What is amber makes room
  for the map after five seconds with the wrist up, or after a tap, and an amber edge stays for as long as it is true.
  What is closed stays until the hiker does something about it: "Way back", or "See the map", which opens the large map
  where the hike screen has none. Then the edge is red. The same warning doesn't come twice for one time off the trail.
- A warning has only been seen with nothing in front of it. Behind a question or on another page its five seconds don't begin,
  and it doesn't answer or put away what the iPhone asks.
- That the way back to the trail goes past a closed part is news of its own: it has the whole screen too when it comes later.
  At the border of the two it is said once, and again only after it wasn't so for a minute.
- **On the other pages a warning stays right under the clock**, also one about a closed part that the hiker hasn't dealt with,
  and with the buttons it doesn't scroll away. The pages are never locked: "Pause" and "End" can be needed just then. What scrolls is black behind the warning, so that no button shines through it.
- **Every page says that something is closed**, in a red line of two or three words under the clock, unless the title says it:
  "Partly closed", "Closed in 0.7 mi", "Closed part nearby", "Closer part closed", "Past a closed part" or "Listed as closed".
  When there is a warning too it is the line under it, in letters of the same size.
  Those pages have no room for the note that says it on the hike screen. The line is there when nothing else is wrong too.
- The ring shows the way back only the way round that the map leads. Where nobody can tell which way that is, such as where
  two legs of a loop run beside each other, it shows none.
- The hike screens have fewer words than the band, but **never say less about a closure**. When something else wins, the
  closed part is on a red line of its own: how far it is when that is known, and else "Partly closed". The ring never
  shows a walk with a closed part without it, and no number then says what is "left".
- **As few words as it can.** A wrist has room for a glance. This comes before the words of the phone:
  - A sign that everybody knows stands alone: the map, directions, a break, the end, a star, a heart, the sunset, and the
    arrow of a place for how far away something is. So does the tick or the arrow of the way while all is well, and "On the
    trail", "Keep going" and "Hiking" aren't written then.
  - Words stay for all that is closed, for what nobody knows on the page of a trail, for every warning, and on a button whose
    sign could be taken for something else, such as "Way back".
  - "~50 min" is "about 50 min", and "1¾ h" is "1¾ hours". No time is ever without the "~".
  - What is no news isn't said where there is little room: that no closure is listed is only in the notice further down.
  - VoiceOver has all the words, also those of the signs.
- **Room for the words.** It holds for every screen of the watch, and is looked at on the smallest one with large text, and on
  the oldest watchOS there is (26, the last one for some watches) as well as the newest. They draw the same text differently:
  - Buttons that belong together have letters of one size, and those next to each other are equally high.
  - A name of two or three words stays on one line. A longer one rather takes two lines than letters smaller than usual.
  - Larger text never makes anything smaller than it is in the usual size. When there is no room a sign gives way first,
    then the number, which is large anyway, and then the lines around it.
  - What can be done is in sight before scrolling, and the edge of the screen cuts no line in two there. What there is to
    read begins below it. One exception: under "Show the nearest" there is no room for "All of Michigan", so the top 12 points
    of that button are in sight, without its words, and say that there is more.
  - Nothing touches the clock, the small sign that watchOS puts in front of it, the dots of the pages or the ring, and no round
    corner cuts into the lowest line. No words
    lie over the arrow of the hiker: with much to say the hiker is higher on the map.
- The whole hike screen is in sight without scrolling, on the smallest watch too. Only buttons may make a screen scroll.
- What is next to the clock stays as small as the clock, whatever the text size. With the larger sizes the word stands
  over the number too, and grows there.
- Nobody walks around the ring without a walk to follow. It is quiet then, and an amber mark on it points where the way
  back leads. So it is when the way back goes over other trails than the walk, or nobody can tell which way around it goes: the
  ring never shows another way than the map.
- The map of the hike screen has the way you go up. When we don't know that any more, as you stand and the compass can't say, it
  stays turned as it was, and only the arrow of the dot goes. North is up only while there has never been a direction.
- When GPS is gone, the dot is hollow and stays at the last place, and the screen says how long ago that was. Nothing moves
  as if it still knew.
- A time always has its "~", and "on level ground" when no heights are known. That has no room next to a second number, so
  Map first then has only one. Next to "to the parking" a time can have no room: then there is one number too. So it is with the larger text sizes, as one can
  grow and two can't. A height is a figure as on the phone.
- "Closed ahead" is the title on the watch, as "Closed part ahead" doesn't fit on one line. The number is how far it is,
  and under it "turn around" or "don't go past it". "This trail is closed" is "Trail closed" there.
- On a walk to follow the sign is the tick, and the number is what is left. The arrow back would point away from what the
  number counts.
- **The next turn** is an arrow and a distance next to the clock, in place of the tick: "0.4 mi". From 330 ft on the large number
  is how far it is, with the arrow, and under it "turn left" or "left onto Shore Trail". Where it isn't clear, or as you stand
  there and face elsewhere, it is "look at the map" without an arrow. It is on all three hike screens, never has the whole
  screen, and goes back to what is left by itself.
- Ending takes two taps, also at the parking: the first is on the face and the second in a question. The double tap
  gesture does what the main button does, but never the tap that ends a hike.
- Before the first hike one question says why: "A tap when you leave the trail", "With the screen off too, by a
  workout in Apple Health." It has one button, "Allow and start", and is closed like every sheet. Then watchOS
  asks: location if that is still open, notifications, and last Apple Health, which has several pages. Whatever is refused, the hike
  starts, and the page of the buttons says what is missing. Nothing is asked for on the trail. A hike that came from the other device is
  there first, and then one sentence says what this one still needs, with "Allow" and "Not now".
- When the workout stops, the page of the buttons says so, and whether notifications can still warn with the screen off.
- Buttons are at least 50 points high, with corners of 25. Those at the bottom of a first view ("Start hike" under the map,
  "Show the nearest", "Allow and start") are 44 on the smallest watches, and the two of a question 40 to 48, so that they are in
  sight. The words over them get as large as there is room for. On watches with rounder corners these buttons are a little narrower, so that none is cut.
- The ground of every screen but a warning and a map is black. On the hike screens and in the small maps of the lists the
  trail lies on Land alone. Woods, water, roads and names are on the full map.
- **The full map is for looking around**, before a hike from "Map" at the top of the list, and during one with a tap on the
  hike's map. North is up. A finger moves it, the crown and two taps bring it closer, from all of Michigan to 0.5 m a point.
  It opens around you and stays with you until you move it. Then a button takes you back.
- Two buttons always lie over it, see-through circles of 30 to 32 that can be touched on 48 or more: "Close the map" next
  to the clock, and the way back to you at the bottom right. Its arrow is filled while the map stays with you. With a card
  at the bottom it is above it, and then brings you to the middle of what is left of the map. The scale is at the bottom
  left.
- A tap on a trail draws it as the walk with a white edge, its closed parts still red, also where only another trail on the
  same path says so. A card at the bottom has its name, length, what is closed and how far away it is. Nearer than 30 m it
  says "Here". Where several trails share a path, "1/3" goes on to the next. A tap on the card opens the trail's
  page. During a hike the card only tells, as no second hike can begin.
- The line of a trail that was tapped covers the red of others on its path, so it comes once the watch knows all that is
  closed there. Where that can't be read the trail has only its card. The hike under way is there at once, and what the
  map has in red around it lies over its line, as red as without the hike, since a hike from the iPhone can have begun on
  other trails. At worst a red line is beside the one of the hike. Only of its own trail does a hike that is known to be
  from newer trails know more itself.
- Newer closures from the iPhone come onto the open map, which stays where it is. The card stays with its trail.
- **The detailed maps come by themselves,** all of Michigan, and nothing on the watch speaks of them. Where one is missing the map
  from close up is drawn from farther out, with fewer roads. Once it is there the map gets better where it is, also an open
  one. How it stands is in Settings on the iPhone, under "Apple Watch": "All of Michigan" or "5 of 13 regions", and under that
  the one thing it waits for, "Waiting for Wi-Fi" or "Your watch is too full. The next one needs 35 MB more there." What the
  watch has is only what it has said, and before that "Not known yet". Once the iPhone has given up on some it no longer says
  that they come, but what is known: "This iPhone has sent the rest 4 times. Your watch hasn't said that it has them." A
  switch takes them away again, and says how much room they take.
- The card's words grow with the text size as long as some of the map is in sight above it.
- A warning comes to the front over the full map too, whatever it shows.
- With the wrist down the same picture stays, dark and with thinner lines. A warning is then black with its sign and words
  in the dark-mode color. Nothing moves, and it is drawn again only when it says something else or you are 30 m on.
- watchOS draws the clock white, and an app can't change that. On amber it therefore has a small dark ground of its own.
- The lines on the map of the watch have the colors of the map. On the ring and on the climb they are the same ones, so
  blue, green and red mean one thing. Closed is dashed there too, so it can be told without seeing red.
- The watch warns for both. The iPhone only stays quiet once the watch has said that it gave the same warning, and
  otherwise warns too, some seconds later, or at once for who looks at its screen. A turn always waits for the watch.
  Without a workout the wrist can't be tapped once it is down. Whatever hasn't been played to the end by then comes as a
  notification.
- A tap on the wrist is one of Apple's own: the long buzz is `notification`, the short tap `directionUp`, and a turn `success`.
  Apple's taps for left and right only play while an app navigates with a system session, and ours records a workout. So
  the tap says that a turn comes, and a glance says which way.

## Map

What you follow is loud. Everything else is quiet. From top to bottom:

| | Light | Dark | Edge in light mode | Line |
|---|---|---|---|---|
| You, the logo's shape upright, the way you face | `#0A47A9`, right half `#062F73` | the same | White | 47 high with its edge. A dot of `#0A47A9` when the phone doesn't know. |
| Closed, on a hike, its page or a route | `#941210` | `#FF9A90` | White | 5.5 in dashes of 9 and gaps of 8, edge 9, with the `closed` sign |
| Way back | `#FFC12E` | `#FFC12E` | Ink | 7.5, edge 12 |
| Where the walk is on land that may be private, or your own way, over it | `#FFFFFF` | `#0C1210` | None | Dots of 2.6, one every 9 |
| What is still to come of a walk to follow | `#0F5233` | `#7BE0AB` | White | 5.5, edge 9. As the walk, but over where you walked: there and back, the same path is both. |
| Where you walked | `#0A47A9` | `#7DB4FF` | White | 4, edge 7 |
| What of a hike isn't sent to help the map | `#3C5155` | `#BACACC` | White | Dots of 3.4, one every 7, edge 5 |
| The walk | `#0F5233` | `#7BE0AB` | White | 5.5, edge 9 |
| A part of a route that isn't on a trail we know | `#3C5155` | `#BACACC` | White | 3 in dots with gaps of 7, edge 6 |
| Other trails | `#24563B` | `#6FAE8A` | White | 2.4 in dashes of 7 and gaps of 5, edge 5 |
| Others on land that may be private | `#24563B` | `#6FAE8A` | White | Dots of 3.4, one every 7, edge 5 |
| Closed ones among the other trails | `#941210` | `#FF9A90` | White | 2.4 in a dash of 8, a gap of 3.6, a dot and a gap, edge 5. No sign. |
| Others with a closed part that nobody can place | `#24563B` and `#941210` | `#6FAE8A` and `#FF9A90` | White | 2.4 in dashes of 17 and gaps of 5, edge 5. The first 3 and the last 3 of each dash are red. No sign. |
| Roads | `#FFFFFF` | `#59635C` | `#9D9A8C` | 4.2, edge 6. Small roads 2.2, edge 3.6 |
| Tracks and paths that aren't ours | `#A79F8B`, `#8A7D66` | `#5A5A4C`, `#6E6A59` | None | 1.2 and 1, in short dashes |
| Streams | `#5FA9D3` | `#2D6A8D` | None | 1.3 |
| Strong height lines, only in Mountain | `#8E5420` | `#B89A6A` | None | 0.6 from far out to 1.4 close up, every 100 ft or 50 m |
| The others, only in Mountain | `#A9713A` | `#94794F` | None | 0.5 to 0.8, every 20 ft or 10 m |

The widths are those from close up. Farther out other trails get thinner, and from where the screen shows more than
about 30 miles from side to side they are 0.7 to 1.5, unbroken and without an edge, closed ones too. Those with a closed
part that nobody can place are all red then.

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
- Everything down to the other trails has at least 7 to 1 with its edge, and at least 4.5 to 1 with every ground in this
  table, and with every ground of Mountain. Two stand out by their edge instead: the way back in light mode, and you in dark mode.
- **Mountain** is the same map with the hills drawn out. Trails, closures, names and the hiker have the same colors and
  lie over all of it. Its grounds are those of the table, half covered by a color for the height:

| Height, m | 176 | 215 | 260 | 320 | 400 | 480 | 600 |
|---|---|---|---|---|---|---|---|
| Light | `#DDE8CB` | `#E9EBC6` | `#F2E3B4` | `#EFD3A2` | `#E6C199` | `#DDB99E` | `#E8D3C4` |
| Dark | `#17241D` | `#202E1F` | `#2D311E` | `#383320` | `#3E3424` | `#40352A` | `#3F3833` |

- 176 m is the level of Lake Michigan, and a quarter of the state is lower than 190 m, half of it lower than 240 m. So most
  steps are where most of the land is. Between the steps the colors run into each other.
- The hills are shaded from four sides, so that no slope is hidden, and about twice as strongly as on the plain map, where
  they are only hinted at.
- The strong lines begin once the screen shows less than about 7 miles from side to side, and the others under 2 miles,
  so that they don't crowd. The height stands along a strong line, 12 points, `#6E3D12`, dark `#E3C79A`, with an edge of Land: "700 ft". The
  trails lie over those words too. Peaks have a small triangle, their name, and their height when the map knows it.
- Water lies over the lines, and nothing is drawn on the Great Lakes. Where two regions meet, each line and each hill is
  drawn once.
- The heights are from a model of the ground, so words say "about".
- **All trails at once are quiet, and so is what is closed.** From far out red alone tells it. Once dashes can be seen,
  a closed line has dashes and dots by turns, so it can be told without seeing red, and "closed" or "partly closed" is
  under the name, a little smaller. Only the closed part is red where the data says which it is. The list, the page and
  VoiceOver say it in words from every distance. On a hike, its page and a route a closed part is as loud as ever,
  also one that only another trail on the same path says is closed.
- **Green dashes with red at both ends** mean that a part of this trail is closed, and the data can't say which. It can
  be any of it, so none of it looks like a trail with no closure listed, and none like one that is closed as a whole. From
  far out, where no piece can be told from the next, all of it is red. The parts that do have a place are red as always.
  The red at the ends is short, so that a line of a few points already has both colors.
- A trail of up to a quarter of a mile is unbroken until the exact lines come, as a single dash with a gap would hide
  it.
- A path is drawn once, however many trails share it, and as the most careful of them: closed, then closed somewhere, then
  private. From close up every line is the exact one, so it lies on its path, and what is known of a path counts also when
  the trail it is from isn't among those a search has found. From far out a line may be 30 ft beside its path, and two
  paths can't be told from one. So a trail that was found has only what its own record says there. The data puts a closure
  into the record of every trail that shares 100 ft of it or more.
- A tap takes the name under the finger, or else the nearest line within 22 points. Where trails share the path it is
  the shortest of them. From far out, where a finger covers several, the map goes closer instead.
- **The map goes on around Michigan,** with land, water and the names of a few cities, but without trails, so that the
  state has no hard edge. It can't be moved so far that Michigan is out of sight, and goes no farther out than a little
  more than all of it. The rain, which we only know for Michigan, fades out beyond the state and never over it.
- A route is drawn as the walk, and every other trail as other trails. A ring with "Start" is where it begins, and a
  smaller ring where it ends, when that is somewhere else. While drawing, all trails are drawn as other trails, so that
  the route stands out, and each place you tapped has the smallest ring. The lines are what you tap.
- On a walk to follow only what is still to come is drawn as the walk. The rest is under where you walked, as other
  trails.
- The signed way around a closed part is drawn as the walk, with "Way around" next to it.
- Closed on the walk is always dashed and has its sign, so it can be told from the walk without seeing red or green. A
  sign is left out where it would cover another one, and where only another trail on the same path says that less than
  100 ft of it are closed: the page of this one has no closure listed then.
- Parking is a white P on a square of `#0A47A9`. Junction numbers, where we have them, are Ink on Paper.
- **Photos from hikers** are on the map only while the page of their trail is open: a small camera in Soft with an edge of Land, as
  names have it, and next to it how many there are when it stands for more than one. They are never pictures, as the hiker's own
  photos are. Two are at least 50 points apart, and from where a point is more than about 23 m there are none. Names of trails, closures,
  parking and the start go first: where there is no room for both, the camera is left out. None is there during a hike.
- Names are Ink with an edge of Land, at least 12 points, and 14 on the trail. Water names are blue and slanted:
  `#0B3B5D`, dark `#9FD0EE`. Trail names come before road names when there isn't room for both.
  On the trail the way back and closed parts lie over the names, so that no name hides them.
- On the trail, up is the way you are walking. At home, up is north.
- Every phone screen with a map says "© OpenStreetMap contributors", in the corner of the large map or once under the
  small ones.
- On the map of the regions the outlines are Lake. A region on the phone is filled with Lake, with a tick, and the one
  that is picked has a thicker outline. While a map comes, its region says how many percent have come.
- The watch always uses the dark map, with lines 1.3 times as wide and no height lines. Around a hike it has only what
  you follow and the trails nearby. The full map has woods, water, roads, tracks and names too, never one name over another,
  and more of them the closer you are. From far away its trails are thin lines without dashes, and one that has something
  closed is red, also when only a part of it is: from there nobody can tell the parts.

## Website

[trailgood.app](docs/site.md) uses the same colors, type and words, in light and dark.

The idea is one long look closer: all of Michigan, drawn by nothing but its trails, then one trail, then one step on it.

- The app is shown only by real screenshots, with the credit for the map. The map of Michigan and the walk are pictures of
  the trails and must not look like a screen of the app: no band, no sheet, no buttons from it.
- **Lake** is the ground at the top of every page, `#115F68` down to `#073C45`, in dark mode `#0A434C` down to `#04262D`. The
  header has the arrow alone on it, in the colors of the light icon. On any other ground it is the icon with its own.
- **Dune** is for what comes from the logo: the shore under the lake, which is its fold, the trails on the map of Michigan
  (`#FFDCAE`), and one side of the ribbon. Never for words, a button or a notice. No words stand on it.
- **The ribbon** is a trail with its real heights, folded like the logo: Dune on one side and Lake on the other. Say how many
  times as tall the heights are drawn. Lines and signs on it have the colors of [the map](#map). You are a dot there, as the
  logo never points the way.
- **A trail that was picked fills the map**, whatever its size, so a bar in the corner says how long a part of the map is.
  From that close there is no shore, as ours is too simple for it: only ground and trails, with the picked one in white.
- **The search field** is one white piece with its list. Each result has the line of the trail as a small picture, its
  place and its miles. What was typed is underlined.
- Three things can be tried, and each explains one thing about the app: the search with its map (is my trail in it?), the
  walk (what happens out there?), and airplane mode (does it work with no signal?). Another one has to replace one of these.
- Who only scrolls gets everything, and so does who has no scripts. Nothing moves by itself: the map glides to what was
  picked, in about a second, and the walk goes only as far as one scrolls. With Reduce Motion the map jumps, and the walk goes from
  step to step.
- What is made up says so, and trails have the date of their data. The site never says what is closed today.
- No store badge before the app is in the store.

## Still open

| Question | Settled by |
|---|---|
| Does everyone understand "Way back"? Does "No closure listed" sound like "open"? | The three hikers who try the prototype |
| Is the map easier when up is the way you walk, or north? | The three hikers |
| Can the amber line and the names be read in full sun? | A walk outside with a real phone |
| Can the two warnings be told apart on the wrist? The watch only offers Apple's own taps, so they are built from those. | The Apple Watch trial |
| Is a week right for "Closures are old"? | The first invited testers, and how often a closure is news |
| Is the dark ground behind the clock on amber in the right place on every watch? watchOS doesn't say where the clock is. | The Apple Watch trial |
| Are five seconds of amber enough to notice, and not too long? Which of the three hike screens do people keep? | The Apple Watch trial |
