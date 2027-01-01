# share.trailgood.app

A small Cloudflare Worker that takes the hikes people send with the app ("Help the map with this hike"), so a person can look
at them and use them for the trail data. It is the only thing that anybody sends to TrailGood.

It can also take the routes that people want to [publish](#publishing-a-route) for other hikers. **That is switched off**: nobody has agreed
to it yet, and the Worker answers as if it weren't there.

## What it takes and stores

`PUT /v1/hikes/<name>` stores a line, and `DELETE /v1/hikes/<name>` takes it back. There is no way to read or list hikes here.

```json
{"format":1,"pieces":[[[44.51234,-84.70000],[44.51302,-84.70011]]]}
```

- **The line, and nothing else.** Pieces of latitude and longitude with five decimals. No time, height, speed, name, trail, phone or
  version. The app cuts off both ends and thins the points before (`HikeCut.swift` says how, and why).
- **The name is the SHA-256 of a random key** that only the phone has. Whoever has the key can delete the line, and nobody can tell from
  the name whose it is or which lines belong together.
- **A line that is taken back leaves a mark**, `{"format":1,"takenBack":true}`, under its name and in its place, and one that
  we have looked at leaves `{"format":1,"lookedAt":true}`. The line can still be
  on its way then, as when the phone lost the connection. With nothing there it would be stored after all, and nobody would have
  its key any more. The mark says nothing about the hike, and goes after a year like a line.
- What is stored is written anew from the numbers that were checked, so nothing else can get in. It has no metadata. The storage
  itself notes when a line came, which it needs to delete it after a year.
- **Nothing about a request is written down**: no address, no header, no log. To stop floods, Cloudflare counts requests per
  address for a minute, in memory. Cloudflare itself sees the address of whoever connects, like for every website, and shows
  the owner of the account some of the latest requests in the dashboard, with time and path. Don't use that, and never compare it with the stored lines.

| Limit | |
|---|---|
| Body | 512 KB, and it has to say how long it is |
| Line | At most 200 pieces and 20,000 points, at least 395 m, all in Michigan or close to it |
| Requests | 20 a minute from one address |

| Answer | |
|---|---|
| 201, 200 | Stored, or it was there already with the same line, or we have looked at it |
| 204 | The line is gone for good, also when there was none yet |
| 400, 413 | Not a line as the app sends it, or too large |
| 403 | The key doesn't fit the name |
| 409 | There is another line under this name |
| 410 | The line of this name was taken back |
| 404, 405 | There is nothing else here |
| 429, 503 | Not now. The app tries again later |

`test/example.json` is what the app sends for an invented hike. The tests of the app and of this service both use it, so
neither can change the format alone. The limits are also in `HikeLine.swift`.

**Why a late line can't get past a mark.** A line is only written if there is nothing under its name, and R2 looks at that
in the moment in which it writes, not when the request begins: "The condition is always evaluated against the committed state of the
bucket at the moment the write commits, never against an older snapshot" ([Consistency
model](https://developers.cloudflare.com/r2/reference/consistency/#conditional-writes), read on December 28, 2026). The mark is written
without a condition, so it replaces a line that came first. The page shows this with the S3 API. A Worker's `put()` with `onlyIf` is the same condition of the
same storage, and a test asks it of the storage that runs on this computer.

## Working on it

```sh
pnpm install --ignore-scripts
pnpm test    # in Cloudflare's own runtime, on this computer
pnpm check   # what a deploy would do, without doing it
```

`review/` is the page for [looking at hikes](#looking-at-hikes-that-wait). It has packages of its own, so that a deploy doesn't install them.

`.github/workflows/share.yml` runs both. No Cloudflare account is needed.

## Looking at hikes that wait

```sh
pnpm install --ignore-scripts
pnpm review              # opens the page in your browser. Ctrl+C ends it
pnpm review --count      # only says how many lines wait
pnpm review --invented   # invented lines to try it with, and no Cloudflare
```

The owner can do the same on the phone, on [the private admin site](../admin/README.md#lines-that-hikers-sent), once that is live. It uses the
modules of `review/` and keeps the same rules. There is no third place for lines.

Lines are where people walked, so `pnpm review` runs only on your own computer (`review/`):

- **The lines** are only in the memory of the command and of the page. They are never on the disk, in a log, in an address or in an error, and
  are gone when the command ends. Don't take pictures of the page with real ones, and don't hand them on.
- **The page** loads nothing from outside. Its server answers only on 127.0.0.1 and only to the page that it opened itself: that needs a
  secret of this run, which it gets from an address that works once.
- **The sign-in** is the one of `pnpm exec wrangler login`, or `CLOUDFLARE_API_TOKEN`. The page never gets it. When more than one account has the
  storage, set `CLOUDFLARE_ACCOUNT_ID`.
- **The maps** come from data.trailgood.app and stay in `.maps/`: the trails of all regions, and the base map of a region (5 to 161 MB) once a line is
  there. Always whole files, as a tile would tell the server where a line is. So `.maps/` does show in which regions lines were.

**What it says by itself.** Every 10 m of a line are compared with our trails and with the paths and roads of the base map: how far off, and
whether they lead the same way. What a line follows has to hang together: whoever crosses one trail after another, or hops between them, is
on none of them, and so is whoever walks straight on through a net of trails, or turns off left and right in it four times within 300 m, as
GPS that drifts does. Where trails are so close that GPS can't tell them apart and lead less than about 20 to 25 degrees away from the walk,
nobody can know, and it counts as on them. The same can happen at larger angles too where GPS drifts from side to side in step with a net of
trails, as the recorded line then really runs along them. That took invented nets: in 325 real places, drift hid about as much as other
noise did. What is left for 150 m or more is "on no map we have", which finds most paths from 200 m on. When GPS is very poor, a known trail
can come out as unknown too: better that than the other way round. It is also pointed out when a line runs beside one of our trails for 300
m or more, but 20 to 80 m off: our line can be wrong there. All of that is about, as GPS is off by 5 to 25 m. A path that runs closer than
that to one we have isn't found. Lines with nothing new are only counted, and can be finished together: nobody needs to look at them.

**What you do with a place:**

- **Draw a line.** By hand, point by point. **A line is never published as it was sent**, so nothing here takes one over or snaps to it. Leave out what
  leads to a house or over private land. A trail that we don't have needs more than one line, or the link of another public source: one hike
  alone doesn't show that a trail is there or that it is allowed. Several lines can still all be from one person, and nobody can know.
  The drawing is saved in `drafts/`, with nothing of the lines in it. A name or a link that trailgood-data would refuse is refused here already. Take it to `surveys/` in trailgood-data with a pull request, which a person reviews.
- **Nothing to use** finishes the lines, and so do the buttons after a drawing and for lines with nothing new. A mark takes the place of
  each. That can't be undone. A mark that is there already stays, and so does a line that is no longer the one that was looked at. When
  Cloudflare's answer is lost, the page looks again, and says so when it still can't know. That stays so until Cloudflare says what is
  there. If the hiker takes the line back in the second after the page has looked, the mark says "looked at" instead of "taken back". The
  line is gone either way.
- **Leave it for now** changes nothing.

**Never delete a line or a mark by hand**, in the dashboard or with `wrangler`. The name would be free again, and a line that
is still on its way could come back after the hiker was told that it is gone. Only the rule after 365 days removes marks.
Whatever else ever reads the storage has to leave out the marks (`isMark` in `hike.js`), as the admin site does. `look.js` and `looked.js` do the same for files that were fetched
one by one, for when the page can't be used. Those are on the disk, in `waiting/`: delete them right after.

If someone takes a hike back after a trail was drawn from it, the trail stays. The app says so before sending.

Someone who no longer has the app has no key, and nobody can find their hike for them. It goes after a year at the latest.

## Going live

Each step needs the owner's go. Do them in this order:

1. Make the storage, **without** public access or a domain of its own, and let it delete everything after 365 days:
   ```sh
   pnpm exec wrangler r2 bucket create trailgood-shared-hikes
   pnpm exec wrangler r2 bucket lifecycle add trailgood-shared-hikes delete-after-a-year v1/ --expire-days 365
   pnpm exec wrangler r2 bucket lifecycle list trailgood-shared-hikes
   ```
   Cloudflare deletes within about a day after that. The rule is for the lines and for the marks.
2. Deploy: `pnpm exec wrangler deploy`. This also makes the domain `share.trailgood.app` and its DNS record.
   Later ones can use the workflow, by hand and on `main` only. It needs a GitHub environment `share` limited to `main`, with
   the environment secrets `CLOUDFLARE_SHARE_API_TOKEN` (may edit this Worker and its domain, and nothing else) and `CLOUDFLARE_SHARE_ACCOUNT_ID`.
3. In Cloudflare, keep Web Analytics, Network Error Logging and any Logpush for the zone off, and set no cache or
   challenge rule for this address: the app can't solve one.
4. Try it with the example, and then take it back. The key here is an invented one:
   ```sh
   key=$(openssl rand -hex 32); name=$(printf %s "$key" | xxd -r -p | shasum -a 256 | cut -d' ' -f1)
   url=https://share.trailgood.app/v1/hikes/$name
   curl -i -X PUT -H 'Content-Type: application/json' --data-binary @test/example.json "$url"   # 201
   curl -i "$url"                                                                               # 405
   curl -i -X DELETE -H "TrailGood-Key: $key" "$url"                                            # 204
   curl -i -X PUT -H 'Content-Type: application/json' --data-binary @test/example.json "$url"   # 410
   ```
5. Put the privacy policy online, which is in `site/`, before an app that sends anything.
6. In App Store Connect, answer under "App Privacy": the app collects **Precise Location**, for **Other Purposes**, **not linked** to
   the user and **not** used for tracking. `App/Resources/PrivacyInfo.xcprivacy` says the same. Apple calls a place precise from
   three decimals on.

## Publishing a route

Everything about this is behind `PUBLISHING` in `wrangler.jsonc`. While that isn't `"on"`, each address below answers 404 like any
other that doesn't exist, and nothing of it is read or stored. The app has a switch of its own (`PublishedRoutes.isLive`).

What is published is a name, a length and a line on trails that everybody can see on our map anyway. Who published it is never
said, and we can't know more than that two routes are from the same account. A person looks at each route before anybody else gets
it.

### The contract

All addresses begin with `/v1/`. A change that an older app or service couldn't live with gets another number. Otherwise fields
are only ever added, and **whoever reads something ignores the fields and words that they don't know**. Every body is JSON in
UTF-8 with `"format":1`.

| Address | Body | Needs | Answer |
|---|---|---|---|
| `GET /v1/routes` | | | 200 and [the list](#the-list) |
| `POST /v1/routes` | [a route](#a-route) | session | 201, or 200 when the same route is there already |
| `POST /v1/routes/take-back` | `{"format":1,"id":"…"}` | session | 204. Gone for good, also when it hadn't come yet |
| `POST /v1/routes/report` | `{"format":1,"id":"…","reason":"…"}` | | 204, also when there is no such route |
| `POST /v1/account/sign-in` | `{"format":1,"token":"…","nonce":"…"}` | | 200 `{"format":1,"session":"…"}` |
| `GET /v1/account` | | session | 200 and [how each route stands](#how-it-stands) |
| `POST /v1/account/delete` | `{"format":1,"token":"…","nonce":"…","code":"…"}` | | 200 `{"format":1,"revoked":true}` |

The ID of a route is in the body and not in the address, as Cloudflare shows the owner of the account some requests with their
address and the IP address they came from. So that list can't say who published which route, or who reported it.

The session goes into the header `Authorization: Bearer …`. What isn't done says why, with `{"format":1,"error":"…"}`:

| Status | `error` | |
|---|---|---|
| 400 | `unreadable`, `name`, `line` | Not as it has to be. Trying the same again doesn't help |
| 401 | `signIn` | No session, or one that isn't good any more. Or Apple's token isn't good |
| 403 | `blocked` | This account may not publish |
| 403 | `notYours` | The route is from another account |
| 409 | `taken` | There is another route with this ID |
| 409 | `tooMany` | The account has 20 routes. One has to be taken back first |
| 410 | `takenBack` | It was taken back. It never comes again under this ID |
| 413 | `tooLarge` | |
| 404, 405, 429, 503 | none | Not there or not now. The app tries again later. Signing in also gets a 503 while the account is being deleted, and the list while the service has none with all routes |

#### A route

```json
{"format":1,"id":"0f8c…","name":"Evening loop","length":8046,"line":"_p~iF~ps|U…"}
```

| | |
|---|---|
| `id` | 32 hexadecimal digits by chance, made by the phone. The same one when it tries again. It says nothing about who or when |
| `name` | 1 to 80 characters (Unicode code points, NFC) and at least one letter or digit. Letters, marks, digits, punctuation, `+` and single spaces: no control or invisible characters, no emoji, not more than two marks in a row, and nothing that looks like a link (`://`, `www.`, `@`, or a dot between letters, as in `example.com`) |
| `length` | Whole meters along the trails: 400 to 160,000. The line is a little shorter, as it is thinned. So it fits when it is from 0.98 times the line less 25 m to 1.2 times the line and 50 m more |
| `line` | 2 to 4,000 places with five decimals, all in Michigan or close to it, none twice in a row, as an [encoded polyline](https://developers.google.com/maps/documentation/utilities/polylinealgorithm): latitude first, in steps of 0.00001° |

The body has at most 40 KB. The service stores these fields and the account, written anew from what it checked. Whatever else was
in the body is not stored. It can't know the trails, so it doesn't check that the line is on them: the app does before, and [the
review](#the-modules-for-the-review) again.

The app thins the line, and leaves out what is closer than 3 m to the rest. Two phones lay it on the newest trails anyway.

#### The signature

A route gets to other phones only with the signature of a key that is on the owner's computer and nowhere else. It is Ed25519 over
these bytes in UTF-8, with one line feed (`\n`) between the lines and none at the end:

```
TrailGood route 1
<key, such as routes-1>
<id>
<length>
<line>
<name>
```

None of them can have a line feed in it, so there is only one way to read it. Fields that come later are not covered by it. One
that has to be gets another first line.

The app has the public part, drops each route without a good signature, and uses the others. So whoever gets into the server can
leave routes out, and can bring back one that was signed once and then taken back, but can never put anything else on a phone.

`test/route-example.json` has an invented route with its signature, and names that are fine and names that aren't. The tests of
the app and of this service both use it, so neither can change any of this alone.

#### The list

```json
{"format":1,"mark":"5d0c…","number":1798765432100,"routes":[
{"id":"…","name":"…","length":8046,"line":"…","key":"routes-1","ed25519":"…"}
]}
```

It is always the whole list, the same for everybody, in no order that says anything. Each route has a line of its own, so that the
service can take one out without reading the others. `mark` is made by chance each time it is written, so that no two versions are
the same. The service needs that, and phones ignore it.

`number` grows with each version: the milliseconds since 1970, and at least one more than in the version before. The service writes it
only together with that version, and only if nobody else has written one meanwhile. **A phone leaves a list alone that has a lower
number than the one it has**, or none at all. If the storage is ever made anew, its numbers are still higher, as time has gone on. And if the
number that a phone has is more than a day ahead of its own clock, something was wrong with it, and the phone takes what it gets. So no phone
is stuck for longer than a day.

This protects from an old list that comes by mistake: from a cache, from a copy of the storage that was put back, or from two answers
that overtake each other. **It doesn't protect from somebody who controls the service**, as the list as a whole isn't signed. They could go on
giving out an old list, or leave routes out, and could give an old one a new number. They could never add a route, as each of those is signed.
A signature for the whole list would have to be made by the service itself, so it would prove no more than that.

**Nobody gets a list that lacks published routes because it isn't finished.** Phones would take it for the newest and throw the others away.
So when there is no list, the first time or because it was lost, it is made under a mark that says "unfinished", and everybody gets a 503
until all routes are on it. One turn adds 150, and the next request goes on at once. If a turn breaks off, another one begins after a minute.

A phone gets it at most once a day, together with new trails, and sends
nothing with that. So nobody can tell who looks at which route, and it is all there without a connection.

**How large it gets.** Joined to walks of 5 miles, our own trails take about 700 characters for the line, and about 950 bytes with
everything. So 1,000 routes are about 0.9 MB, and 3,000 are 2.8 MB, or 1.8 MB as it is sent, with gzip. The app reads at most 16
MB and 20,000 routes. With many more than 3,000 it should be split by region, which still says little.

A route is on the list within 10 minutes after it was signed, if anybody asks for the list then, and off it at once when the hiker takes
it back. That doesn't put the others off: what counts is when everything was last looked at, not when the list was last written. Phones
notice with their next list.

#### How it stands

```json
{"format":1,"blocked":false,"routes":[{"id":"…","name":"…","state":"refused","reason":"closed"}]}
```

`state` is `waiting`, `published` or `refused`, and only then there is a `reason`. One that a person has approved and nobody has
signed is still `waiting`. Once the service has thrown away a refused route there is no `name` any more.

| `reason` | The app says |
|---|---|
| `name` | The name can't be used |
| `trails` | A part isn't on a trail we know |
| `closed` | A part is closed |
| `private` | A part may be on private land |
| `double` | There is one like it already |
| `other`, or one it doesn't know | It can't be used |

Reasons for a report: `closed`, `name`, `danger`, `other`.

### Signing in

With Apple, only to publish, and asked for without name and email address.

1. The app makes 32 random bytes, the `nonce`, in hexadecimal digits, and gives Apple the SHA-256 of those 64 characters.
2. Apple gives the app a token. The service checks that Apple has signed it (RS256, with a key from
   `https://appleid.apple.com/auth/keys`), that it is from `https://appleid.apple.com` and for `app.trailgood`, that it is from
   the last 10 minutes and hasn't ended, and that it has the hash of this `nonce`. It notes the hash, so that the same token never
   works again. The note goes after an hour at the earliest, when the token is too old anyway, and has nothing in it that leads to
   an account.
3. It makes the name of the account: HMAC-SHA-256 of Apple's ID for the person, with a secret that only the Worker has. Apple's ID
   and the token are not stored. Without the secret nobody can tell whose account it is, and we can't either, unless they sign in.
4. It makes a session of 32 random bytes and keeps only its SHA-256. The app keeps the session in the keychain of the phone, and
   it is in no backup that another phone could use. An account has at most 5, and a sixth ends the oldest.

**Deleting the account** takes a new sign-in. First everything goes: routes that wait or are published, the sessions, the account.
Then the service trades Apple's `code` for a token and has Apple end the sign-in with it. That token is never stored. If Apple
doesn't answer, `revoked` is `false`, and the app says where to end it by hand. It works the same when there is no account any
more.

It is about the account as it is at the first look. First each of its routes gets the mark that it is being taken back (`going/<id>`), as if the hiker had
taken back all of them. So from then on they go, whatever cuts it off and whatever becomes of the account. Only then the account gets its own
mark, and only if nobody has changed it since that look. Otherwise this is a 503, and the app says that it didn't finish and can be done again. That way
it can never hit a new account of the same person, or a route that was published later. That one has no mark, and if it has the same ID as an old one,
the mark names another upload. One gap is left, as R2 deletes by the name only: a request that stands still while it deletes, until the person is back and
has sent a route with the very same ID again, deletes that one too. The app makes a new ID each time.

While the account has its mark nobody can sign in or send anything, from any phone. Whatever cuts it off, the rest is done by the next try, by the
next sign-in, or when the list is made the next time. For one minute it belongs to the request that began it, and everybody else gets a 503. That is
because R2 can't delete something only if it hasn't changed: of two that are at the last step, the slower one could otherwise delete a new account.
So that request looks once more before the last step. Only the person can begin a deletion.

An account that can't be read can be deleted like any other, as every route has the name of its account in the metadata. Only how it is told from a
new one differs. R2 writes only if the ETag is still the same, and that is made of what is in the file, so two damaged files can have the same one. For
these the time of the upload is the condition. It stands alone, as R2 ignores it beside an ETag that fits. In the first second after such a file was
written, the deletion is a 503, as R2 may count in whole seconds.

### What is stored

In a storage of its own, `trailgood-routes`. Nobody can read it from outside. Everything is JSON with `"format":1`, and each name
ends with `.json`.

| Under `v1/` | Written by | What |
|---|---|---|
| `accounts/<account>` | Worker | `sessions`: their hashes. `routes`: the ID of each of its routes, with the reason when it was refused, or else `null`. `gone`: the last 100 that were taken back, so that one that was still on its way can't come after that. `deleting`: only while it is being deleted, by which request and since when |
| `routes/<id>` | Worker | `account`, `name`, `length`, `line`. Written once and never changed. The account is in its metadata too |
| `reports/<id>/<reason>` | Worker | That somebody has reported it for this. Not who, when or how often |
| `nonces/<hash>` | Worker | That a sign-in was used |
| `going/<id>` | Worker | That this route is being taken back, or goes with its account, which is in the metadata. So is the `version` that R2 gave this upload of the route, if it was there. The mark is done when there is another upload by now. Made before anything is changed and gone at the end, so that the next list finishes what was cut off |
| `list` | Worker | [The list](#the-list), as phones get it. In the metadata, `swept`: when everything was last looked at, `unfinished` while routes may be missing and nobody gets it, and `unreadable`: how many files couldn't be read, if any ([Damaged files](#damaged-files)) |
| `approved/<id>` | Review | The mark of a person's yes: `{"format":1,"sha256":"…"}`, of the route as they saw it |
| `published/<id>` | Review | The signature: `{"format":1,"key":"routes-1","ed25519":"…"}` |
| `refused/<id>` | Review | `{"format":1,"reason":"…"}`. It goes before the two above, so this also takes one down |
| `blocked/<account>` | Review | `{"format":1}`. This account may not publish |

- **The Worker and the review never write the same file.** So nobody has to know whether the other one is at it. The review only
  says what was decided, and the Worker carries it out: when somebody asks for the list and the last look is more than 10 minutes ago, it looks
  at the names of all files, takes in what was signed and throws away what is refused, blocked or left over. So whatever was cut
  off in the middle is put right there.
- **One damaged file keeps nothing else from the hikers.** A signature or a route that can't be read is left out of the list, and an account
  that can't be read is left alone. They are only counted, in the metadata of the list, and never deleted or written over by that. Once such a file
  is mended, the next list has the route.
- **What a hiker takes back or deletes goes even when the account can't be read.** If that was cut off, the next list deletes the route and its other
  marks. Only `going/<id>` stays, and the account is counted each time, until it is mended and can be told, or is gone. Such marks take no turn from
  the others: routes that are still there come first.
- **A route counts only while its account lists it as its own, and it isn't being taken back.** Every route with a mark in `going/` for this upload is
  left off the list, however many there are. Only cleaning up is done for 50 in a turn. In the review any such mark counts, whichever upload it is
  about, as Cloudflare's REST API doesn't tell them apart. If it is another one, the next lists take the mark away. If the marks can't be read, the
  old list stays.
- **The account comes first.** An account lists a route before that is stored, and forgets it before it goes. So
  what isn't listed is left over, such as from a sending that broke off after the route was taken back or the account deleted. Nobody gets to see it in
  the review, it can't be approved or signed, and the next list leaves it out and deletes it. That needs no waiting time: one that is just being sent is
  always listed, as the list looks at the routes first and at their accounts after that. It looks at 150 in a turn, those first that would come onto
  the list, and begins somewhere else each time with the others.
- **When the account can't be read, nobody knows.** Then a route that waits stays where it is, and can be neither approved nor signed. One that is
  published stays on the list, unless it is being taken back (`going/<id>`), and can still be taken down.
- **A route that was refused or taken down is deleted** with that. Only the reason stays with the account, until the hiker takes
  the route back.
- **Blocking deletes all routes of the account, but not at once:** that is done when the list is made the next time. This
  can be in a moment, as it is ten minutes after the last time, or later when nobody asks. Until then phones still get them, and unblocking keeps them all, which undoes a mistake. After that they are gone for good, and
  unblocking only lets the hiker publish again. The name of the account stays in `blocked/`, also when the account is deleted, or deleting it
  would be the way around it. That is the only thing that ever stays of a deleted account. Only the routes that were seen go, and only if the
  account is still blocked when its turn comes. So what the hiker publishes right after unblocking stays.
- Nothing says when, but for the list as a whole. R2 itself notes when a file came, for all of them, and only the Worker and the owner can see that.
- As everywhere here: no address, no header, no log.

| Limit | |
|---|---|
| Routes | 20 for each account, those that were refused too, until they are taken back |
| Requests | 20 a minute from one address, together with those for hikes. The list is counted by itself |

#### Damaged files

`pnpm routes` says how many there are, with the number that the service wrote when it last made the list. It counts a `published/<id>`
whose signature or route can't be read, and an account that can't be told what became of its route. A route that waits or is approved
is named when it is its turn and it or its account can't be read. Nothing says what is in such a file.

A damaged account is counted for as long as a route that was taken back waits for it. The mark of that route in `going/` has the account in its
metadata. When it only couldn't be told that its route was refused, or that it was blocked, it is counted that one time, as the route is gone then. Mend
the file by hand in the storage. Or delete it, if no route has this account in its metadata any more: then its hiker only has to sign in again. The next
list does the rest. If the file still has its own mark of a deletion in the metadata, the next list finishes that by itself, and counts it that one time.

### The modules for the review

Plain functions in `routes/`, for whatever page or command looks at routes. They write no log and ask no server. They use only
what Node, a Worker and a browser all have. `storage` is an R2 binding, or something with the same shape: `get`, `put`, `list`,
`delete`. They never need `onlyIf`, so Cloudflare's REST API will do too (`routes/rest.js`).

| `routes/review.js` | Gives | |
|---|---|---|
| `overview(storage)` | `{ waiting, approved, published, reported, blocked, unreadable }` | Lists of IDs, without reading a route. So until the next list, `waiting` can have one that is being taken back or that its account doesn't list, for which `readRoute` gives `null`. `unreadable` is only a number: [damaged files](#damaged-files), as the service counted them last. `reported` has `{ id, reasons }`, and `blocked` has accounts. `approved` are those that aren't signed yet |
| `readRoute(storage, id)` | `{ id, name, length, line, places, account, state, reason }`, or `null` when it is gone, or it is being taken back, or its account doesn't list it | `places` is the line as `[lat, lon]`s. `state` is `waiting`, `approved`, `published` or `refused`. `reason` is only there for that one |
| `approve(storage, route)` | nothing | `route` as it was read and **shown**. Only the decision: nobody gets it before it is signed |
| `decline(storage, id, reason)` | nothing | For one that waits or is approved |
| `takeDown(storage, id, reason)` | nothing | For one that is published. Off the list within 10 minutes |
| `settle(storage, id)` | nothing | Forgets the reports of a route and leaves it as it is |
| `block(storage, account)`, `unblock(storage, account)` | nothing | It can't publish any more. Its routes are deleted when the list is made the next time, which can be in a moment or in ten minutes, and then don't come back. Unblocking before that keeps them |
| `publish(storage, route, signature)` | nothing | Puts a signature there, once it is checked. Only for an approved route that is still what was approved |
| `signApproved(storage, signer, look)` | `{ signed, left, unreadable }`, IDs | `signRoute` and `publish` for each approved one for which `look(route)` says `true`. `left` are the others, and `unreadable` those that can't be read, or whose account can't, which nobody was asked about |

| `routes/sign.js` | Gives | |
|---|---|---|
| `signRoute(route, signer)` | `{ key, ed25519 }` | `signer` is `{ key: "routes-1", privateKey }`, with the private key as PKCS #8 in base64 or as a `CryptoKey`. Touches no storage, and stores the key nowhere |
| `isSigned(route, signature, keys)` | `true` or `false` | `keys` are those of `routes/keys.js`, unless a test has its own |

| `routes/compare.js` | Gives | |
|---|---|---|
| `new Trails(features, closures)` | | `features`: those of the `trails-….json.gz` files of every region around the route, or of all. `closures`: what is in `closures-….json.gz`. `RegionMaps` of `review/regions.js` has both, `features(regions)` and `closures()`, from files that were checked |
| `compareRoute(route, trails)` | `{ isGood, along, off, closed, private }` | `along` has `{ id, name, length }` for each trail it uses, the longest first. The others are stretches, `{ length, places, trails }`, in m and `[lat, lon]`s: on no trail we have, on a closed one, on land that may be private. All three are empty when `isGood` |

Reasons are in `REASONS` and `REPORTS` of `routes/route.js`. What can't be done throws a `Problem` (`routes/problem.js`) with a
`code` and a `message` that can be shown. Whatever else is thrown comes from the storage, and then nobody knows whether it was
done. Each of these functions can simply be called again.

| `code` | |
|---|---|
| `gone` | There is no such route any more. The hiker took it back, or it was refused |
| `state` | That can't be done with a route that is where this one is |
| `changed` | The route isn't what was approved |
| `blocked` | Its account is blocked |
| `reason` | No such reason |
| `key` | The app doesn't know this key, or the private key isn't the one for it |
| `unreadable` | What is in the storage isn't what the service writes: the route, or the account of one that isn't published yet |

A page that uses them should show the **name** large and as plain text, the line on the map, and what `compareRoute` says, and
offer "Publish" only when `isGood`. The names come from strangers.

**In the admin site** (`../admin`) they fit like this. Nothing of it is there yet:

- Its Worker gets a binding `ROUTES` to the bucket `trailgood-routes`, once [that exists](#going-live-with-routes): a deploy with a
  binding to a bucket that isn't there fails. `worker.js` passes it on, as in `({ ROUTES }) => overview(ROUTES)`. An ID or an account
  only ever stands in the body of a POST, never in an address. Nor does a name.
- `overview` lists names of files and `readRoute` reads one small route, so both are little work for the Worker. `compareRoute` belongs in
  the browser: `new Trails(await maps.features(maps.trailRegions(places)), await maps.closures())`, with `[lon, lat]`s for
  `trailRegions`. For that `BrowserMaps` still needs `closuresFile()`, which gives the unpacked bytes of `index.closures`.
- A `Problem` of these modules has a `code` where the one of `answers.js` has a status, so it has to be made into that: `gone` is a 404,
  `reason` and `key` a 400, and the others a 409.
- Say on the page that it is a name from a stranger, and never let the page with routes ask GitHub.

### Approving and signing

Approving is the decision of a person, and can be made anywhere, on the phone too. Signing is what lets a route onto other phones,
and needs the private key. **That key is on the owner's own computer**, which was decided on January 1, 2027. Changing that needs
no change to the app, the service or the format.

- **On the owner's own computer**, in the keychain of the Mac. This is what we do. A route that was approved on the phone is
  published only after `pnpm routes sign` ran on that Mac. Whoever gets into the Cloudflare account can't put a route on anybody's
  phone. They could mark one as approved, though, so the command compares each route once more and shows it, and only signs after
  a yes.
- **As a secret of the admin Worker**, which we don't do. An approved route is published within minutes, also from the phone. But whoever can deploy
  that Worker or gets into the Cloudflare account can sign too, and so put any name of 80 characters with any line in Michigan on
  hikers' phones. The app would still check each against our trails and closures. The only way to end that is an app without this
  key.

The key is only for routes in both cases. The app doesn't take it for trail data, nor the key of the trail data for routes.

### On the command line

```sh
pnpm routes              # what waits, what is approved and what was reported. Then it asks what to do
pnpm routes sign         # only signs what is approved, with the key from the keychain, each after a yes
pnpm routes --invented   # the same with invented routes and a key for only that, and without Cloudflare
```

For when there is no page, and to try things. It signs in at Cloudflare like the page for hikes, and gets the trails and closures
of today into `.maps/`. It can't show a map, so it says which trails a route follows, and how far.

### The key for the signatures

`pnpm routes:key` made the key `routes-1` on January 1, 2027. It puts the private part into the keychain of the Mac, and prints the public part. It
refuses when there is one already. Make a backup of that keychain item: without it, a new key and a new app are needed when the
Mac is gone. A second key can take over step by step, as the app and these modules can know several.

### Going live with routes

Steps 2 to 7 were done on January 1, 2027, except for the deploy in step 6. Everything is still switched off. Each of the others
needs the owner's go, in this order. Commands are for `share/`, unless they say otherwise.

1. **Agree on the texts**: the [privacy policy](#draft-for-the-privacy-policy) below, and what the app says before publishing.
2. **Make the key** (done): `pnpm routes:key`. Put the public part into `ROUTE_KEYS` in `routes/keys.js` and into
   `SigningKey.forRoutes` in `LibraryInApp.swift`. A test looks that both are the same. The private part is [only on the
   Mac](#approving-and-signing), and still needs a backup somewhere else.
3. **Apple, the app** (done): in the developer account, under Identifiers, `app.trailgood`, turn on "Sign in with Apple". In
   `Project.swift`, add this line to the `entitlements` of the target `TrailGood`, then `tuist generate`:
   ```swift
   "com.apple.developer.applesignin": ["Default"],
   ```
4. **Apple, the server** (done): under Keys, make one for "Sign in with Apple" with `app.trailgood` as its primary app. It can be
   downloaded only once. It is for ending a sign-in when somebody deletes their account. Whether Apple takes the key can't be seen
   from `/auth/token` with a made-up code or from `/auth/revoke`: both answer the same with a wrong key. Apple's request for moving
   users to another team does tell (`grant_type=client_credentials`, `scope=user.migration`): 200 with ours, `invalid_client` with
   another.
5. **Make the storage** (done), without public access or a domain of its own:
   ```sh
   pnpm exec wrangler r2 bucket create trailgood-routes
   pnpm exec wrangler r2 bucket lifecycle add trailgood-routes used-sign-ins v1/nonces/ --expire-days 2
   pnpm exec wrangler r2 bucket lifecycle list trailgood-routes
   ```
   Nothing else there ends by itself: a route stays until the hiker or we take it back.
6. **In `wrangler.jsonc`**, add the storage `ROUTES` (done). A test holds on to what is there, here and in step 9, so change it
   too. Leave `PUBLISHING` at `"off"`, merge, and deploy with the workflow (**not done yet**).
7. **The secrets** (done), each typed or piped in and never on the command line:
   ```sh
   openssl rand -hex 32 | pnpm exec wrangler secret put ACCOUNT_KEY
   pnpm exec wrangler secret put APPLE_TEAM          # the ID of the team, 10 characters
   pnpm exec wrangler secret put APPLE_KEY_ID        # the ID of the key from step 4
   pnpm exec wrangler secret put APPLE_KEY < AuthKey_XXXXXXXXXX.p8
   ```
   Nobody needs to know `ACCOUNT_KEY`, and it must never change: every account would be a new one, and nobody could take anything
   back. Cloudflare never shows a secret again, so both keys are also in the keychain of the owner's Mac, as "TrailGood route
   accounts" and "TrailGood Sign in with Apple" (the `.p8` file in base64). The file is gone from the downloads.
8. **Put the privacy policy online**: the draft below goes into `site/public/privacy.html`. This has to be there before an app
   that can sign in. In App Store Connect, under "App Privacy", add **User ID** and **Other User Content**, for **App
   Functionality**, **linked** to the user, **not** for tracking. Put the same into `App/Resources/PrivacyInfo.xcprivacy`.
9. **Switch it on**: `"PUBLISHING": "on"` in `wrangler.jsonc`, with a pull request, then deploy with the workflow. Look that it
   answers:
   ```sh
   curl -s https://share.trailgood.app/v1/routes                                                                 # {"format":1,…
   curl -s -X POST -H 'Content-Type: application/json' -d '{"format":1}' https://share.trailgood.app/v1/routes   # signIn
   ```
10. **The app**: `PublishedRoutes.isLive = true`, and a TestFlight build. Publish a route with it, approve and sign it, find it on
    a second iPhone, take it back, and delete the account. Then look in the dashboard that only `list` is left in the storage, and
    what was used to sign in, which goes within two days.

To switch it off again, set `PUBLISHING` to `"off"` and deploy. Phones keep the list they have, as an answer of 404 changes
nothing there. To take all routes from the phones, leave it on and take them down.

### Draft for the privacy policy

For `site/public/privacy.html`, which goes live as soon as it is merged. So it is only here for now.

> **Publishing a route**
>
> On the page of a route you can tap "Publish", so that other hikers can find it. The app first shows exactly what they will get.
>
> - **What others get.** The name you gave the route, its length, and its line along trails that are on our map anyway. Not who
>   made it, not when, and nothing about your hikes. Don't put your name or anything private into the name of the route. The app
>   only takes routes that stay on trails we know.
> - **Signing in.** To publish, you sign in with Apple. We ask Apple for neither your name nor your email address. Apple tells us
>   a number that stands for you in TrailGood. We don't store that number, only a scrambled form of it, which lets us recognize
>   the same account again. It is there so that you can take your routes back, and so that we can block somebody who misuses this.
>   Everything else in the app works without an account.
> - **What happens with it.** A person at TrailGood looks at each route before anybody else can see it. Until then it is in
>   private storage of ours at Cloudflare, share.trailgood.app. If we don't use it, we delete it there and keep only the reason,
>   so that the app can tell you.
> - **Taking it back.** Tap "Take it back" whenever you want. The route is then gone from our server, and goes from other phones
>   the next time they get the list of routes, usually within a day of being opened with a connection. Whoever has saved a copy of
>   it keeps that.
> - **Deleting your account.** In Settings, under "Your data" and "Published routes". It deletes everything you published or that
>   still waits, and ends the sign-in at Apple. Nothing of it stays, with one exception: if we have blocked an account for misuse,
>   we keep its scrambled number, or deleting it would be a way around that.
>
> **Routes of other hikers.** The app gets the list of all published routes from share.trailgood.app, at most once a day, when you
> open it. It is always the whole list, so nobody learns which route you look at or follow. When you report a route, we learn
> which one and why, and not who reported it.
>
> Cloudflare's server sees the IP address of your connection with each of these requests. We don't store it. Some requests can be
> in the list that Cloudflare keeps for about a month, with the time and the IP address, but not with which route they were about.

At the top of the page, "TrailGood has no accounts, no ads and no tracking" becomes "TrailGood has no ads and no tracking, and you
need an account only to publish a route". The same goes for "There is no account" further down, for "Unless you send a hike, it
connects to nothing else by itself", and for "The app and this website don't ask anyone for personal data" under "Children".
