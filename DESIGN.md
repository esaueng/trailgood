# Design guide

How TrailGood looks and talks. iPhone, Apple Watch and Android all follow it. The [rules for every
screen](ROADMAP.md#easy-to-use) come first; this guide says how to keep them.

It comes from the clickable prototype and has not been tried with hikers yet. What they may change is
[at the end](#still-open).

![Three phone screens and three watch faces: a closed part ahead in red, the way back in green, off the trail in amber.](Design/on-the-trail.png)

*On the trail, in light and dark, and on the watch. Map data © OpenStreetMap contributors, trails from the Michigan DNR
and the USDA Forest Service.*

## Colors

Every color has one meaning, and never says anything alone: there is always a word or a sign with it.

| Name | Light | Dark | For |
|---|---|---|---|
| Go | `#0F5233` | `#7BE0AB` | The main button, and the walk on the map |
| On go | `#FFFFFF` | `#06170E` | Words on Go |
| Stop | `#941210` | `#FF9A90` | Closed. Also deleting something for good. Nothing else is red. |
| Stop ground | `#FBE6E2` | `#431512` | Behind a closure |
| Care | `#6B4300` | `#FFD27A` | Rerouted, out of season, closures unknown |
| Care ground | `#FDEECB` | `#3A2A08` | Behind those |
| You | `#0A47A9` | `#7DB4FF` | Where you have walked |
| Ink | `#14201A` | `#F1F5F0` | Words |
| Soft | `#435349` | `#BCCAC0` | Less important words |
| Paper | `#FFFFFF` | `#121A16` | The background |
| Raised | `#EEF2E8` | `#1F2A24` | Quiet blocks |
| Line | `#D3DACB` | `#34423A` | Lines between things. Never the only way to see something. |

On the trail, the band at the top and the watch face have one of four colors, the same in light and dark:

| Band | Color | Words on it | Means |
|---|---|---|---|
| Green | `#0F5233` | `#FFFFFF` | You are right |
| Amber | `#FFC12E` | `#14201A` | Look: you left the trail |
| Red | `#941210` | `#FFFFFF` | Closed |
| Ink | `#14201A` | `#FFFFFF` | The app isn't guiding you now |

**Contrast.** Words have at least 7 to 1 on everything they stand on. The lowest is 7.2, Soft on Raised in light mode.
Work it out again when a color changes.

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
| Hike (what you do and save) | Session, activity, recording |
| Trail (the path on the ground) | Route, segment, way |
| The walk (what we suggest there) | Itinerary |
| All trails here, 11.6 mi | 11.6 mi hike |
| Closed part | Closed section, restriction |
| Way back | Return route, backtrack |
| Dirt path | Dirt Natural |
| The maps we checked don't agree here | Sources disagree |
| Not known | N/A, or leaving it out |

**Numbers**

- Time: "About 2½ hours", to the nearest quarter hour, and "35 min" to the nearest 5 when it is under an hour. It is two
  miles an hour, and half an hour more for every 1,000 ft up.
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

- If two are true, the one higher up is the title, and the other is still said.
- If we can't show a closure or a reroute on the map, say "We can't show where on the map", and show no walk and no
  directions, on the phone or the watch.
- "No closure listed" never gets a tick or green. Both would say "open".
- The reason stays close to the agency's own words. Never guess how long a closure lasts.

![The list of hikes, a closed hike and a hike with unknown closures.](Design/before-the-hike.png)

*Before the hike. Map data © OpenStreetMap contributors, trails from the Michigan DNR and the USDA Forest Service.*

### On the trail

The band says one thing at a time. If two are true, the one higher up wins. The table shows the usual case: where a rule
below it says otherwise, the rule wins.

| Now | Band | Sign | Line under it | On the wrist |
|---|---|---|---|---|
| **Paused** | Ink | `paused` | Nothing is counted until you go on. | |
| **Finding you** | Ink | `gps` | This can take a few minutes. Stay in the open. | |
| **GPS signal lost** | Ink | `gps-lost` | The map shows where you last were. | One long buzz |
| **This part is closed** | Red | `closed` | Leave it, and follow posted signs. | One long buzz, three taps |
| **Off the trail** | Amber | `arrow` to the trail | The trail is 200 ft to your left. | Two short taps |
| **Closed part ahead** | Red | `closed` | Closed bridge in 240 ft. Turn around. | One long buzz, three taps |
| **You're back** | Green | `tick` | This is the parking. | One short tap |
| **Keep going**, or **Turn around** | Green | `arrow` to the way back | 1.1 mi to the start, about 35 min. | |
| **Not on the trail yet** | Ink | `arrow` to the trail | The trail is 220 ft northwest. | |
| **On the trail** | Green | `tick` | 1.1 mi back, the way you came. | |

- **A closure is never dropped while we know where you are.** When something else wins, the line under it still says so:
  "Closed part 240 ft northeast."
- **The way back is shown only when one is known that stays clear of every closed part.** Then no warning takes it away:
  its button, its line on the map and its distance stay, also under a red band. When there is none, say "We know no way
  back that avoids the closed part" and show no direction. The map still shows where you walked. That is always so on
  the closed part of a trail that is open elsewhere, and when we can't place a closure.
- The one exception is a trail that is closed from end to end. Whoever is out on it still gets the way back, always with
  the warning. The watch then has the arrow and the distance under the `closed` sign. Someone who has left such a trail
  is led back to it only after asking for the way back. Until then "Off the trail" has no arrow, and says "The trail is
  listed as closed."
- No other direction leads along or over a closed part, neither as an arrow nor in words. Never suggest a detour nobody
  has checked: "The trail is 200 ft away, past a closed part. Stay off that part."
- "Closed part ahead" is only for a closed part on the way you are walking. One that is only near, such as another
  branch at a junction, goes in the line under the band, with the same buzz and taps.
- "Turn around" under it needs a way back, and that way has to be behind you. Otherwise it is "Closed bridge in 240 ft.
  Don't go past it."
- Up on an arrow means straight on, so it is only shown while the phone knows which way you are facing. Otherwise the
  words name the direction.

## Signs

They are in [`Design/signs`](Design/signs), black, to be tinted: `arrow`, `tick`, `closed`, `paused`, `gps`, `gps-lost`,
and `find` and `my-hikes` for the two tabs. They are our own because Apple's symbols may only be used in apps for Apple
products, and a sign has to look the same on every device.

- One meaning, one sign: the eight-sided `closed` sign is the same in the band, in a list, on the map and on the watch.
- A sign has its word next to it, except on the map. VoiceOver and TalkBack read the word and skip the sign. For the map
  they read what is on it, closed parts first.
- For everyday things such as back, share and search, use what each device has.

## Screens

- The main button is at the bottom, within reach of a thumb: 64 points high, filled with Go, and never two on a screen.
  Another button has an outline. On the watch the main button is as wide as the screen.
- On the trail: the band, the map, three numbers, two buttons. Nothing covers the map but one button.
- Corners: 18 points on buttons, 26 on sheets. Shadows only on what lies on the map.
- Nothing moves for decoration. With Reduce Motion on, the map jumps instead of gliding.

**The watch** says one thing: the sign on top, at least a third of the height, then the word, the number, and what it
counts to. On the trail the sign is the arrow back, and the tick only when there is no way back to show. The map is one
tap away. When the always-on display is dimmed, the ground is black, and the sign and the number keep the dark-mode
color of what is happening: Go, `#FFC12E` or Stop.

## Map

What you follow is loud. Everything else is quiet. From top to bottom:

| | Light | Dark | Edge in light mode | Line |
|---|---|---|---|---|
| You, an arrow the way you face | `#0A47A9` | `#0A47A9` | White | 50 high. A dot when the phone doesn't know. |
| Closed | `#941210` | `#FF9A90` | White | 5.5 in dashes of 9 and gaps of 8, edge 9, with the `closed` sign |
| Way back | `#FFC12E` | `#FFC12E` | Ink | 7.5, edge 12 |
| Where you walked | `#0A47A9` | `#7DB4FF` | White | 4, edge 7 |
| The walk | `#0F5233` | `#7BE0AB` | White | 5.5, edge 9 |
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

- Everything down to the other trails has at least 7 to 1 with its edge, and at least 4.5 to 1 with every ground in this
  table. Two stand out by their edge instead: the way back in light mode, and you in dark mode.
- Closed is always dashed and has its sign, so it can be told from the walk without seeing red or green. A sign is left
  out where it would cover another one.
- Parking is a white P on a square of `#0A47A9`. Junction numbers, where we have them, are Ink on Paper.
- Names are Ink with an edge of Land, at least 12 points, and 14 on the trail. Water names are blue and slanted:
  `#0B3B5D`, dark `#9FD0EE`. Trail names come before road names when there isn't room for both.
- On the trail, up is the way you are walking. At home, up is north.
- The watch always uses the dark map, with lines 1.3 times as wide and no height lines, tracks or names.

## Still open

| Question | Settled by |
|---|---|
| Does everyone understand "Way back"? Does "No closure listed" sound like "open"? | The three hikers who try the prototype |
| Is the map easier when up is the way you walk, or north? | The three hikers |
| Can the amber line and the names be read in full sun? | A walk outside with a real phone |
| Can the two warnings be told apart on the wrist? The watch only offers Apple's own taps, so they are built from those. | The Apple Watch trial |
| How old may closures be before we warn, and with which words? | Step 3 of the roadmap |
