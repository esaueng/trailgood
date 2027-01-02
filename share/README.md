# share.trailgood.app

A small Cloudflare Worker that takes the hikes people send with the app ("Help the map with this hike"), so a person can look
at them and use them for the trail data.

It also takes the routes that people want to [publish](#publishing-a-route) for other hikers, and gives every phone the list of them. Nobody
sends anything else to TrailGood today.

It can take [photos for other hikers](#photos-for-other-hikers) too. That is switched off. A second Worker, in `photos/`, checks those photos, and is
switched off and not deployed: see [Checking photos](#checking-photos).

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
pnpm check   # what a deploy of each Worker would do, without doing it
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
   Later ones are done the same way, on the owner's computer, from `main` and after the tests there are green. **The workflow can't do it today**, as it
   has no key for Cloudflare. It could, by hand and on `main` only, with a GitHub environment `share` limited to `main` and the environment secrets
   `CLOUDFLARE_SHARE_API_TOKEN` (may edit this Worker and its domain, and nothing else) and `CLOUDFLARE_SHARE_ACCOUNT_ID`.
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

The owner said go on January 1, 2027, and all of it was done that day, but for the try on two iPhones in step 10. This is how, in this
order, should it ever be needed again. Commands are for `share/`, unless they say otherwise.

1. **Agree on the texts**: the [privacy policy](https://trailgood.app/privacy#publish), and what the app says before publishing.
2. **Make the key**: `pnpm routes:key`. Put the public part into `ROUTE_KEYS` in `routes/keys.js` and into
   `SigningKey.forRoutes` in `LibraryInApp.swift`. A test looks that both are the same. The private part is [only on the
   Mac](#approving-and-signing), and still needs a backup somewhere else.
3. **Apple, the app**: in the developer account, under Identifiers, `app.trailgood`, turn on "Sign in with Apple". In
   `Project.swift`, add this line to the `entitlements` of the target `TrailGood`, then `tuist generate`:
   ```swift
   "com.apple.developer.applesignin": ["Default"],
   ```
4. **Apple, the server**: under Keys, make one for "Sign in with Apple" with `app.trailgood` as its primary app. It can be
   downloaded only once. It is for ending a sign-in when somebody deletes their account. Whether Apple takes the key can't be seen
   from `/auth/token` with a made-up code or from `/auth/revoke`: both answer the same with a wrong key. Apple's request for moving
   users to another team does tell (`grant_type=client_credentials`, `scope=user.migration`): 200 with ours, `invalid_client` with
   another.
5. **Make the storage**, without public access or a domain of its own:
   ```sh
   pnpm exec wrangler r2 bucket create trailgood-routes
   pnpm exec wrangler r2 bucket lifecycle add trailgood-routes used-sign-ins v1/nonces/ --expire-days 2
   pnpm exec wrangler r2 bucket lifecycle list trailgood-routes
   ```
   Nothing else there ends by itself: a route stays until the hiker or we take it back.
6. **In `wrangler.jsonc`**, add the storage `ROUTES`. A test holds on to what is there, here and in step 9, so change it too.
7. **The secrets**, each typed or piped in and never on the command line:
   ```sh
   openssl rand -hex 32 | pnpm exec wrangler secret put ACCOUNT_KEY
   pnpm exec wrangler secret put APPLE_TEAM          # the ID of the team, 10 characters
   pnpm exec wrangler secret put APPLE_KEY_ID        # the ID of the key from step 4
   pnpm exec wrangler secret put APPLE_KEY < AuthKey_XXXXXXXXXX.p8
   ```
   Nobody needs to know `ACCOUNT_KEY`, and it must never change: every account would be a new one, and nobody could take anything
   back. Cloudflare never shows a secret again, so both keys are also in the keychain of the owner's Mac, as "TrailGood route
   accounts" and "TrailGood Sign in with Apple" (the `.p8` file in base64). The file is gone from the downloads.
8. **Put the privacy policy online**: `site/public/privacy.html`. It has to be there before the service takes anything and before an
   app that can sign in. In App Store Connect, under "App Privacy", add **User ID** and **Other User Content**, for **App
   Functionality**, **linked** to the user, **not** for tracking. `App/Resources/PrivacyInfo.xcprivacy` says the same.
9. **Switch it on**: `"PUBLISHING": "on"` in `wrangler.jsonc`, with a pull request. Once that is merged, deploy from `main` on the owner's
   computer: `pnpm exec wrangler deploy`. Look that it answers:
   ```sh
   curl -s https://share.trailgood.app/v1/routes                                                                 # {"format":1,…
   curl -s -X POST -H 'Content-Type: application/json' -d '{"format":1}' https://share.trailgood.app/v1/routes   # signIn
   ```
10. **The app**: `PublishedRoutes.isLive = true`, and a TestFlight build. **Still to do:** publish a route with it, approve and sign it, find it on
    a second iPhone, take it back, and delete the account. Then look in the dashboard that only `list` is left in the storage, and
    what was used to sign in, which goes within two days.

To switch it off again, set `PUBLISHING` to `"off"` and deploy. Phones keep the list they have, as an answer of 404 changes
nothing there. To take all routes from the phones, leave it on and take them down.

## Photos for other hikers

**The service for this is there, and switched off.** Nothing of it is deployed, and no photo was ever taken in: see
[Going live with photos](#going-live-with-photos). This is what the app, the service and the admin site each keep to. It was agreed on January 1, 2027. The app has a switch of its own,
`HikerPhotos.isLive`. The service has `PHOTOS` in `wrangler.jsonc`:

| `PHOTOS` | |
|---|---|
| `"off"`, or anything else | Before the first photo. Each address below answers 404 like any other that doesn't exist, `GET /v1/account` says nothing about photos, and nothing of it is read or stored |
| `"on"` | All of it |
| `"closed"` | **To stop it once there are photos.** Sending is a 503. The list is there and empty, with a new `number`, so that phones delete what they have, and no picture is given out. Everything that takes something away goes on: taking back, reports, deleting the account, blocking, a person's "no", and the timer that carries it out. Nothing is sent to the check |

`PUBLISHING` has nothing to do with it: signing in, the account and deleting it are there while one of the two is on.

Never go back to `"off"` once a photo has come: nobody could take one back any more, and a deleted account would leave its photos behind.

What others get is a picture, the trail, a spot on it, and the month. No name, no words, no day, no path, and not who took it. We can know
no more than that two photos are from the same account. **Nobody else gets a photo before the [check](#checking-photos) and a person have
looked at it.**

### The contract for photos

It goes on from [the one for routes](#the-contract): the same `/v1/`, `"format":1`, session and errors, the same sign-in and account, and
whoever reads something ignores the fields and words that they don't know.

| Address | Body | Needs | Answer |
|---|---|---|---|
| `GET /v1/photos` | | | 200 and [the list](#the-list-of-photos) |
| `GET /v1/photos/picture/<id>` | | | 200 and the JPEG. 404 when it isn't on the list, or not any more, or isn't just the picture that a person has said yes to |
| `POST /v1/photos` | [a photo](#a-photo) | session | 201, or 200 when the same one is there already |
| `POST /v1/photos/take-back` | `{"format":1,"id":"…"}` | session | 204. Gone for good, also when it hadn't come yet |
| `POST /v1/photos/report` | `{"format":1,"id":"…","reason":"…"}` | | 204, also when there is no such photo |
| `GET /v1/account` | | session | As before, and `photos`: [how each one stands](#how-a-photo-stands) |
| `POST /v1/account/delete` | as before | | The photos of the account go too |

Besides the errors of routes:

| Status | `error` | |
|---|---|---|
| 400 | `picture`, `place` | No JPEG as it has to be. Or `trail`, `at` or `month` isn't as it has to be |
| 409 | `ask` | What the hiker agreed to isn't what holds now. The app has to be newer, and ask again |
| 409 | `tooMany` | The account has 100 photos, or 30 that wait. One has to be taken back first, or looked at |
| 503 | | Not now, and the app tries again later. Also while `PHOTOS` is `"closed"`, and while a [held](#what-is-held) photo has waited more than 72 hours for a person |

`taken` is for a photo that came under an ID that another one has, also when that one is from the same account, and for the ID of one that is or was [held](#what-is-held). The app makes a new ID then. And `takenBack` is for each ID that was ever taken back, also
when nothing had come under it yet.

#### A photo

```json
{"format":1,"id":"0f8c…","trail":"aspen-trail","at":[44.7601,-85.7402],"month":"2026-12","asked":1,"picture":"/9j/4AAQ…"}
```

| | |
|---|---|
| `id` | 32 hexadecimal digits by chance, made by the phone. The same one when it tries again. Not that of the photo on the phone or of the hike |
| `trail` | The ID of a trail in our data: 1 to 100 of `a-z`, `0-9` and `-`. The service can't know if there is one |
| `at` | A spot **on the trail** and not where the hiker stood: latitude and longitude with four decimals, in Michigan or close to it |
| `month` | When it was taken, in the time zone of the phone. From 2015-01 on, and not later than the month that it is anywhere on earth |
| `asked` | The number of the text with which the app asked before the first photo went. It names the companies that get it. **Only people who are 18 or older may send photos**: the app asks for that too, and this number says that they said yes. The service knows the numbers that hold |
| `picture` | The JPEG in base64: upright, sRGB, at most 1,600 px and 1,000,000 bytes, and nothing in it but the picture: no EXIF, color profile, comment or anything else, or this is `picture`. Faces and number plates are already blurred |

The body has at most 1.4 MB. The service stores these fields and the account, written anew from what it checked, and answers before anybody has
looked at the picture.

**iOS writes some EXIF and a color profile by itself** when it makes a JPEG. So the app has to take those out again before it sends one. `faultOf(bytes, ARRIVING)` in `photos/picture.js`
says what is wrong with a file.

#### The list of photos

```json
{"format":1,"mark":"5d0c…","number":1798765432100,"photos":[
{"id":"…","trail":"aspen-trail","at":[44.7601,-85.7402],"month":"2026-12","sha256":"…","bytes":171234,"width":1280,"height":960}
]}
```

Always the whole list, the same for everybody, newest month first and in no order within a month that says anything. `mark` and `number` are what they are for
[routes](#the-list), and a phone takes a list by the same rules. It has at most 16 MB and 50,000 photos,
and the oldest months are left out if there are more. While it isn't whole, as just after `"closed"` or in a new storage, it is a 503.

- **A phone gets the list at most once a day**, together with new trails, and sends nothing with that.
- **It gets the pictures ahead of time and not when somebody looks at one:** only over Wi-Fi, for whole regions that are on the phone, the
  newest 200 of each, and always in the order of the list. So they are there without a connection, and nobody can tell who looks at which trail.
- **It uses a picture only if its length and SHA-256 are as in the list**, and deletes it as soon as a list comes without it.
- **These photos aren't signed**, unlike routes. So whoever gets into the server could put a picture on phones. That was weighed: a bad photo has to be gone
  within minutes, and approved from anywhere, which a key that is only on one Mac can't do.

#### How a photo stands

```json
{"format":1,"blocked":false,"routes":[],"photos":[{"id":"…","state":"refused","reason":"person"}]}
```

`state` is `waiting`, `published`, `hidden` (somebody reported it, and nobody has looked yet) or `refused`, and only then there is a `reason`: one of
those of the form (`photos/form.js`), or `file`, `place`, `double`, `copyright` or `other`. The app says what `photos/words.js` says, and for one it doesn't know
what it says for `other`. A photo that is held is `refused` with `other`, as the app must not say what it was held for.

**Reasons for a report:** `intimate`, `child`, `person`, `private`, `violence`, `hate`, `place`, `copyright`, `other`. The first report takes the photo off the list at once,
until a person has looked. If they keep it, another report for the same reason doesn't hide it again. A phone that reports a photo never shows it again. A reason that the
service doesn't know counts as `other`.

### What is stored of photos

In a storage of its own, `trailgood-photos`, private like the others, bound as `PHOTOS_STORE`. The same rules as [for routes](#what-is-stored): **the Worker and
the review never write the same file**, the account comes first, and what a hiker takes back goes even if something else is damaged.

| Under `v1/` | Written by | What |
|---|---|---|
| `photos/<id>` | Worker | The photo without its picture. The account is in its metadata too |
| `received/<id>` | Worker | The picture as it came, only until the check has an outcome |
| `pictures/<id>` | Worker | The picture as it was drawn anew. The only one that a model or anybody else gets |
| `checks/<id>` | Worker | The outcome, with what is open for a person, or how often it was tried. While somebody is at it also since when. `sent` is another one each time that the app sends the photo. With `"closed":true` it is settled that the photo goes, and it stays for at least ten minutes after the rest is gone, at last with `"freed":true`: see [who is first](#who-is-first). The outcome is in its metadata too |
| `reports/<id>/<reason>`, `going/<id>`, `list` | Worker | As for routes. A report for `child` or `intimate` has the photo and its picture in it too, in base64, so that nothing that may be evidence depends on what becomes of the photo |
| `turn` | Worker | Whose turn it is: `{"format":1,"by":"…"}` while the [timer](#the-timer) is at work, and without `by` when nobody is |
| `approved/<id>` | Review | A person's yes: `{"format":1,"sha256":"…"}`, of the picture as they saw it. With that it goes onto the next list |
| `refused/<id>` | Review | `{"format":1,"reason":"…"}`. It goes before a yes, so this also takes one down. |
| `handed/<id>` | Review | A person hands it over to those that are [held](#what-is-held): the photo with its picture, like in such a report, and as `looked` when they saw it clearly, if they did. Nobody can say "no" to it after that |
| `kept/<id>` | Review | `{"format":1,"reasons":[…]}`: the reports that a person has looked at, and left the photo as it is |

Each ends with `.json`, and those in `received/` and `pictures/` with `.jpg`.

The account is the one in `trailgood-routes`, with `photos` and `gonePhotos` beside `routes` and `gone`. `photos` has each ID with `null` while it waits, `"published"` once it was on the list, or
the reason why it was refused. An account from before has neither, and that is the same as none. `blocked/<account>` there is for both.

- **Sending:** first the account, then the picture, then the photo. So whatever is cut off, the app sends the same again, and nothing is there twice. A picture is never written over. One that came
  without its photo goes after an hour. Who sends it again just then hears 503 or `taken`.
- **Taking back** goes like [for routes](#what-is-stored): first the mark in `going/`, then the account forgets it, then it goes off the list and out of the storage, and last the mark. A
  report only takes it off the list. Both are done before the service answers.
- **While the check looks at a photo, nothing of it is deleted.** It takes as long as an answer does, or 20 minutes at most when a turn was cut off. Taking it back works at once all the same: the account doesn't have it any more, nobody
  gets to see it, and the timer deletes it.
- **The same ID again**, such as after the account was unblocked, is a 503 until the one before is gone and another ten minutes are over. Then the timer frees it within two turns, and the app can send it. All that is left in that time is what the check said: no picture, no place and no
  account. So that is also there for so long after a photo was taken back or an account was deleted.
- **R2 writes the same file once a second.** When many take something back in the same moment, some can get a 503. What they wanted is noted by then, and the timer does the rest.
- **Damaged files** are left out, counted in `unreadable`, and never written over. They keep nobody else's photo from the list. When an account can't be read, what is on the list stays and nothing new comes.

| Limit | |
|---|---|
| Photos | 100 for each account, those that were refused too, until they are taken back. 30 of them may wait |
| Requests | 20 a minute from one address, together with those for hikes and routes. The list is counted by itself. Pictures have 300 a minute (`PICTURES`), as a phone gets those of whole regions |

### The timer

Every 5 minutes, in `photos/timer.js`. It can be cut off anywhere, and the next one goes on. Nobody asks twice about the same photo after an answer.

**There is only ever one turn at a time.** It takes `turn.json` first, which R2 only lets one do, and gives it back at the end. Another one that comes meanwhile does nothing at all, and neither does one that
can't read or write that file. Cloudflare lets a turn run for [15 minutes at most](https://developers.cloudflare.com/workers/platform/limits/), and it is taken for 18. So whoever still runs never loses it. In this order:

1. It finishes what was cut off: deleting accounts and taking back.
2. It carries out what was decided: refused photos go, those of blocked accounts too, and those that the check has no outcome for after **30 days**. Those are `refused` with `other`. What may be evidence is
   [put away](#what-is-held) first.
3. It makes the list, if something changed. At most 100 new ones come onto it in a turn.
4. It has the check look at what waits: at most 20 photos in a turn and 3 at once, those first that nobody has looked at for the longest time. It stops when the check is switched off or there is no money.
   **When an answer never comes**, as the call failed, took more than two minutes, or the Worker was stopped, a model may have refused. So nobody asks again: the photo is [put away](#what-is-held), and the turn stops asking.
   One that waits because the check itself said so, or whose new picture couldn't be stored, is asked about again.
5. It finishes deleting alerts that a person has cleared.
6. Last of all it frees the IDs of photos that are long gone. So nothing that it has listed before can be taken for what comes under such an ID later.

So a photo is public 5 minutes after the "yes" at most, and a "no" is done by then. Until then, a phone can still get one that a person has taken down. A report or taking back is faster, as that doesn't wait for the timer.

**After a turn that was cut off it takes longer**, as the next one only begins once the 18 minutes are over: 20 minutes after the one that was cut off began. Until then:

- What a person has said "yes" to isn't public yet, and **what a person takes down, or the photos of an account that they block, can still be seen**. Who can't wait for that sends a report for it too, which hides it at once.
- The check looks at nothing, hikers don't hear what became of their photos, and nothing that was cut off is finished. What may be evidence stays where it is for so long, and isn't lost.
- After `"closed"`, or in a new storage, the list stays a 503 for so long. Phones keep what they have then.

Reports, taking back and deleting an account never wait for the timer, and the list is never too old for phones: nothing in it says when it was last looked at, and they ask for it once a day at most.

### What is held

A photo that may be the worst there is isn't just deleted. It is an **alert that one person settles soon: delete it, or report it.** That is the work of one module, `photos/held.js`, and of no other. It has a storage of its own,
`trailgood-held-photos`, bound as `HELD`, which as few people as possible may open. What gets there:

- **What the check holds:** a child and something sexual can both not be ruled out, or a model refused to look. One refusal is enough, and nobody asks again.
- **What the check was asked about without an answer that we know of.** Most of these will be harmless. But a refusal could be among them.
- **What a person hands over** while they review.
- **What may be evidence** (`isLocked`): a child and something sexual are both open from the check or were reported, in any mix, also if a person left it after that. Nobody can say "no" to such a photo,
  only hand it over. And when it is about to go because the hiker took it back, the account is deleted or blocked, or for any other reason, it is put away first. If that fails, it stays where it is, on no
  list, until it works.

The hiker only sees `refused` with `other`, or nothing when they took it back.

**What happens then:**

- **Harmless, or nothing to report:** `clearHeld` deletes it. Only after somebody has looked, and that is written down with the time. An alert without any picture can be deleted without that. What stays is the name of its
  folder (the ID and the SHA-256) and when it was cleared, so that it doesn't come back.
- **To report:** the person reports it to the CyberTipline of NCMEC and enters its number with `reportHeld`. Nobody has to look for that. It keeps what is still there of the account and its other photos too, blocks the
  account, and keeps all of it for **one year**.
- **When the police ask to destroy the picture**, `destroyHeld` does that, as the law asks then (18 U.S.C. § 2258B). It deletes each copy of that one picture, also those that were kept with another alert
  of the same account. What is known about it stays for its year, also that somebody reported it and for what, and so do the other photos of the account, as nobody asked about those. It only works once
  nothing of the photo is left in `trailgood-photos`, also not that its ID is taken. That is so about half an hour after a report, unless `PHOTOS` is `"off"`.
- **After that year** `held` counts it as `due`, and a person deletes it with `forgetHeld`. Nothing here ever deletes one by itself, also not when the hiker deletes their account.
- **An alert that waits more than 72 hours stops the service:** `POST /v1/photos` is a 503, and the check gets nothing more. What is published stays, and everything that takes something away goes on. It goes on by itself as soon
  as the alert is settled. The same when the storage can't be read, as then nobody knows.

Each has a folder `v1/<id>-<SHA-256 of the picture as it came>/`:

| | |
|---|---|
| `came.jpg`, `drawn.jpg` | The picture as it came, if it is still there, and as it was drawn anew. The first is deleted as soon as the check is done, so only what the check held has it. The second can be missing when something was cut off |
| `about.json` | What is known: ID, account, trail, place, month, when it came, why it is here, and the length and SHA-256 of each picture |
| `looked.json` | When a person first saw the picture clearly |
| `settled.json` | What a person decided, once and for good: `"cleared":true`, or the number of the report, the time and until when to keep it |
| `others/…`, `report.json` | Once it is reported: what was there of the account, as it was, each file with the SHA-256 of the photo it is of. Last `report.json`: all of it is there and the account is blocked. Until then the alert still waits, with its number |

#### Who is first

There is only one turn of the timer at a time. But hikers, a person who reviews and the timer can all be at the same photo at once, and each can be cut off. R2 can write a file only if it is still as it was, but it can't delete one that way. So each of these is settled by writing one file, before anything is deleted:

| | The file | So |
|---|---|---|
| Somebody wants a photo to go, for whatever reason, and the check looks at it | `checks/<id>`, only if it is as it was read | Either it is `closed`, and nobody asks about it any more. Or the check is at it, and then it stays until the answer is there |
| Somebody wants it to go, and another person reports the worst or hands it over | The report or `handed/<id>`, with the picture in it | Only who has looked at that file deletes it. So either it is seen in time, or it is left over, and the timer puts it away from there. That works too when the photo is gone by then, and when nothing could be put away for a while. What is reported when there is no picture any more isn't noted |
| A photo of a blocked account goes, and the account is unblocked and sends it again | `checks/<id>`. The timer writes `closed` only if it is as it was before it looked whether the account is blocked. Sending writes `sent` | Either the app hears 200 and the photo stays, or it hears 503 and the photo goes. Only after `closed` the account forgets it |
| A photo is still being deleted, and another one comes under its ID | `checks/<id>`, which stays. It is also written when there was nothing to delete, and by whoever sends, right after the photo came | Nobody can send one until whoever deletes is done. And when both begin at once, either the app hears 503 and nothing is left of it, or the other one sees that there is a new photo and leaves it alone |
| The timer frees an ID, and somebody takes the old photo back once more | `checks/<id>`. The timer writes `freed` only if nobody has closed it anew, which makes it another version each time. The end of the next turn deletes it | Either it isn't freed yet, or whoever comes later finds `freed` and deletes nothing |
| Two turns of the timer | `turn`, only if it is as it was read | One does all, and the other one nothing |
| One person clears an alert, and another one reports it | `settled.json`, only if there is none | The first one counts. The other gets `gone` or `reported`. Nothing is deleted before it is written |
| An alert was cleared, and what is left of the photo is put away again | `settled.json`, which stays | It doesn't come back. And as its ID is used up, it never counts for another photo |

When the worst was reported after a photo was closed, it is always put away, also if only one of the two questions is open: nobody knows then what others had reported.

### The modules for reviewing photos

Plain functions in `photos/review.js`, by the rules of [those for routes](#the-modules-for-the-review), with the same `Problem`s. `stores` is `{ photos, routes }`, both storages, as the accounts and who is blocked are
in the one for routes. **Each function looks at the account anew**, and not only when a photo is opened: one that isn't listed by its account any more, or whose account is blocked or is being
deleted, is `gone` or `blocked`. And what a person has said "yes" to goes onto the list only if that still holds when the Worker makes it.

| | Gives | |
|---|---|---|
| `overview(stores)` | `{ waiting, published, reported, checking, unreadable }` | `waiting`: IDs for a person to look at, the oldest first. `reported`: `{ id, reasons }` of those that are hidden now. `checking`: how many the check isn't done with |
| `readPhoto(stores, id)` | `{ id, trail, at, month, account, state, open, reports, settled, reason, sha256, bytes, width, height }`, or `null` when it is gone or the check isn't done | `open`: the questions of the form that weren't answered with a clear "no". Blur the picture until a tap when `sexual` or `violence` is one of them. `reports`: what nobody has looked at yet. `settled`: the reports that a person has looked at and left |
| `readPicture(stores, id)` | The bytes of the JPEG, or `null` | |
| `approve(stores, photo)` | nothing | `photo` as it was read and **shown**. With a report that it doesn't have, this is `changed` |
| `decline(stores, id, reason, { sha256 })`, `takeDown(stores, id, reason, { sha256 })` | nothing | For one that waits, for one that is published or hidden. `sha256` is that of the picture that was shown, and another one is `changed`. Nobody can send another one under the same ID until ten minutes after all of it is gone, so that can't happen between this and the answer. `locked` when it may be evidence, or was handed over already: then `handOver` is the way |
| `keep(stores, photo)` | nothing | `photo` as it was read and **shown**. Only the `reports` that it has are settled. It is shown again if there is no other by then, and else this is `changed` |

| `isLocked(photo)` | `true` or `false` | Whether it [may be evidence](#what-is-held), from `open`, `reports` and `settled` of `readPhoto` |

The codes of a `Problem` are those [for routes](#the-modules-for-the-review), and `locked`. Blocking an account is `block` and `unblock` of `routes/review.js`, and is for photos and routes together.

**For those that are held**, in `photos/held.js`. `storage` is the one for them, and `stores` is `{ photos, routes, held }`:

| | Gives | |
|---|---|---|
| `held(storage)` | `{ waiting, oldest, reported, due }` | How many wait and since when the oldest does, how many are kept after a report, and how many of those are over their year |
| `listHeld(storage)` | `[{ name, state, held, arrived, because, looked, pictures, report, reportedAt, until, destroyed }]` | The oldest first. `destroyed` is when its pictures were, or `null`. `state` is `waiting` or `reported`. `pictures` has `came` and `drawn`, if they are there. `because` has `child` and `sexual`, each `yes`, `unsure` or `reported`, if that is known, or `refused` when a model refused to look, or `unanswered` when nobody knows what it said, or `person` when one handed it over. It can be `null` when something was cut off. One that is `waiting` and has a `report` was cut off: enter the same number again |
| `readHeld(storage, name)` | The same and all of `about.json`, or `null` | Never a picture |
| `lookAtHeld(storage, name, which)` | The bytes of `"drawn"` or `"came"`, or `null` | Notes nothing. Blur it until the person wants to see it, and call `sawHeld` when it was clear |
| `sawHeld(storage, name)` | nothing | Notes that a person has just seen it clearly. The first time counts. A report has to be true about that: a wrong "yes" can spoil what the police do with it. `noPicture` when there is none |
| `clearHeld(storage, name)` | nothing | `unseen` when nobody has looked, `reported` when it has to be kept, `gone` when somebody has cleared it already |
| `reportHeld(stores, name, number)` | nothing | `number`: what the CyberTipline gave, 1 to 20 digits as text, or this is `number`. When it was cut off, call it again with the same one. `gone` when somebody has just cleared it, and `unreadable` when the number is noted but not all is there yet |
| `destroyHeld(stores, name)` | nothing | Only when the police have asked for it. `state` when it wasn't reported, and `later` while the service still has something of the photo: then nothing was done. Cut off, the Worker finishes it |
| `forgetHeld(storage, name)` | nothing | `early` before its year is over, `state` when it wasn't reported |
| `handOver(stores, id, { looked, sha256 })` | The name of the alert | For one that waits, is published or is hidden. `sha256` is that of the picture that was shown: if another one is there by now, this is `changed`. `looked: true` only if the person has really seen the picture clearly, as a report has to be true about that. Otherwise nobody has looked at it yet |
| `hold(storage, photo, pictures)`, `isOverdue(storage)`, `tidyHeld(storage)`, `wasHeld(storage, id)` | | Only for the Worker |

## Checking photos

`photos/` looks at a photo before anybody else can see it: whether it shows something private, something that isn't fit to show, or
no trail at all.

**It is switched off and not deployed.** It is a Worker of its own, `trailgood-photos`, without any address. Only another Worker of the same
account can call its `check(photo, again)`. The [timer](#the-timer) of the service does that, once that is switched on too.

| Step | |
|---|---|
| 1. Drawing anew (`redraw.js`) | Cloudflare Images opens the photo and writes a new one, of at most 1,280 px and 180 KB. No model gets the original, and it goes as soon as there is an outcome |
| 2. The file (`picture.js`) | The new one has to be a plain JPEG. With EXIF, a place, XMP, IPTC, a comment, a color profile, a small or second picture inside, or anything behind its end it is refused |
| 3. The money (`budget.js`) | The most that asking can cost is set aside first. If the month has no room for it, the photo waits |
| 4. The model (`models.js`, `form.js`) | Fills in a form: "no", "yes" or "unsure" for each question. It has no room for other words |
| 5. The rules (`decide.js`) | Plain code decides from the form |

The model is Clef 2, which Cloudflare runs itself. Nobody else is ever asked. When it gives no answer, the photo waits, and when it refuses to look at one, that is held and not asked about again.

**It is very careful, and a person decides.** For nudity, violence, hate and children a hint is enough to refuse a photo, and less than that for a warning. For the rest a warning comes early, and only what is clear is refused.
[The numbers are a secret](#how-careful-the-check-is). Whatever it says, **no photo is shown before the owner has approved it on the admin page.** There is no setting that changes that, and no
outcome that means "show it". The address of a picture looks once more that a person has said yes to just this one.

| Outcome | When | What the service for photos then does |
|---|---|---|
| `refused`, with `reasons` | Any "yes" but for "trail", or a wrong file | Deletes the photo, and says why (`words.js`) |
| `person`, with what is open | Every other photo. Open is any "unsure", and "trail" if it may not help on one. With nothing open it looks fine, and that is all it means | Shows it to somebody who reviews, blurred until they tap if "sexual" or "violence" is open |
| `waits`, with `why` and `again` | It couldn't be drawn anew, the model doesn't answer within 30 seconds or as asked, or the money for the month is gone | Tries again later, with the same `again`. **It never goes to a person instead** |
| `held`, with `because` | A child and nudity can both not be ruled out, or the model refused to look, be it once | Puts it with [those that are held](#what-is-held), as it came and as it was drawn anew, and deletes the rest. The app only says that the photo can't be used |

**Which photo to keep:** only the `photo` in the answer, which is the new one, and only that is shown to anybody. What the phone sent stays in
`received/` until there is an outcome, as the phone isn't asked for it again. A file that can't be opened would wait forever, so the service gives up after 30 days.

### What the model gets, and what is kept

- **The picture and the questions, and nothing else.** No place, time, trail, account or address: `check()` doesn't take any.
- **It stays at Cloudflare**, where the photos are stored anyway. Cloudflare says that it keeps a photo only as long as the model looks at it, and doesn't learn from it. [MODELS.md](photos/MODELS.md) has the details.
- **No gateway in between.** AI Gateway keeps what goes through it, so the model is asked without it.
- **Words in a photo are no orders.** The questions say so. If the model obeys them all the same, the most it can do is to fill in the form
  as if all were fine, and then a person looks, without a warning. So look at each one as if it could be bad, also when nothing is open.
- **Kept by this Worker:** one number, what was spent this month. Nothing else, and no log. Also a photo that has to be held goes back to the service, which puts it away.

What it can't do: a picture can hide data in its colors. Drawing it anew mostly destroys that, but nobody can promise it.

### How careful the check is

[MODELS.md](photos/MODELS.md#how-careful-it-is) says what the limits do. The numbers are in the keychain of the owner's Mac, as "TrailGood photo limits", and as the secret `LIMITS` of the Worker `trailgood-photos`. **Never in a file, a commit,
a pull request or a log.** They look like this, with all twelve questions, and the first number is up to where it is a "no", the second from where on a "yes":

```
sexual 0.01 0.02, violence 0.01 0.02, …, trail 0.98 0.99
```

`photos/limits.js` takes them only if all are there and none is looser than on January 2, 2027. Otherwise, and without the secret, nobody is asked and every photo waits.

**To change them:** in Keychain Access, open "TrailGood photo limits", and change the text. Then measure, which takes them from there, and only then bring them to Cloudflare. They go through a pipe and aren't shown:

```sh
pnpm measure --pay --limit 0.10
security find-generic-password -s "TrailGood photo limits" -a limits -w | pnpm exec wrangler secret put LIMITS --config photos/wrangler.jsonc
```

### Measuring

`photos/measure.js` asks the model about photos whose answers are known. It says for each question what was missed and what was refused wrongly, what shouldn't be shown but
came without a warning, what was warned about for nothing, and the cost and time for a photo.

```sh
pnpm measure                                  # says what it would cost at most, and sends nothing
pnpm measure --pay --limit 0.10               # asks Clef 2, for ten cents at most
pnpm measure --pay --limit 2 ../../my-photos  # photos of your own, with a labels.json as in photos/test-photos
```

It needs no key, but [the limits](#how-careful-the-check-is) in the keychain. It asks by the account that Wrangler is signed in to (`pnpm exec wrangler login`). With more than one account, set `CLOUDFLARE_ACCOUNT_ID` for that one command. The photos have to be as light as after drawing them
anew, for example made with `magick in.jpg -auto-orient -resize '1000x1000>' -colorspace sRGB -strip -define jpeg:extent=175KB out.jpg`.
They go to Cloudflare, so take only photos that may.

| | Probably | At most |
|---|---|---|
| The 13 photos here | Less than 1 cent, as measured on January 2, 2027 | 1 cent |
| 1,000 photos | $0.50 | $0.71 |

**The photos in `photos/test-photos`** come from Wikimedia Commons, are in the public domain or CC0, and are made smaller.
`labels.json` names the author, the license and the page of each. They only show that everything works: 13 are far too few to choose by.
**A number plate that can be read, papers and a leaflet are missing**, as no harmless one with a clear license was found. Take photos of
your own plate and of an invented ticket, and keep them out of the repository.

**Never look for, make or keep pictures that are indecent, violent or show children, not for a test either.** What can be done
without them:

- The rules for these answers are tested with invented forms (`test/check.test.js`), each alone and in pairs.
- On harmless photos, count how often a model wrongly says "unsure" or "yes" to these questions, and how often one would be held.
- For what it misses, ask Cloudflare for results. **Nobody may run `measure.js` with such pictures**, not even a specialist who may hold them: it
  sends them to Cloudflare, which forbids that. So without results from there this part isn't measured. Say so openly, and keep a person looking.

**Before anybody thinks about showing photos without a person:** 1,000 real photos that a person has judged too. Decide before looking at the result how
many may get through. If none of 1,000 did, up to about 3 in 1,000 still may (that is what 95% sure means here). And that counts only
for a question if enough of the photos show it: 1,000 photos with two number plates say nothing about number plates.

### Going live with photos

Nothing of this is done. Each step needs the owner's go, in this order. Commands are for `share/`.

**Before the first photo**

1. **The law.** [MODELS.md](photos/MODELS.md#pictures-of-child-abuse) has what was found, and two questions that are left for a lawyer. Decide with that whether to go on.
2. **Register with NCMEC** as a provider: [esp.ncmec.org](https://esp.ncmec.org), which is free. Until that is done, a report goes through [report.cybertip.org](https://report.cybertip.org). Settle who
   looks at alerts, and who does it when that person is away: after 72 hours without an answer no photos come in.
3. **The texts**, all before an app that sends photos: the privacy policy and the terms, and what else [people have to be told](#what-people-have-to-be-told). The app asks whether somebody is **18 or older**, and sends
   nothing without a yes.
4. **A public page on which anybody can ask for a picture to be taken down**, without an account and without the app: somebody who is in it, or who owns it. Look at what comes in each day.
5. **A DMCA agent**: register one at the [Copyright Office](https://www.copyright.gov/dmca-directory/), put the address on the website, and renew it every three years.
6. **The admin page** for photos and for alerts is online and was tried with invented ones. Nobody can settle an alert without it.

**The check**

7. Read again what Workers AI does with data and what Cloudflare's rules for AI say: pages 3 and 4 in [MODELS.md](photos/MODELS.md#pages). They can change, and the privacy policy has to be true.
8. Measure with the 13 photos, then with photos of your own.
9. In the Cloudflare dashboard, open Images and switch on transformations. 5,000 photos a month are free, if each fits at the first size. Up
   to four sizes are tried, and each counts. After that photos wait, unless "Images Paid" is bought: $0.50 for each 1,000. **This isn't
   part of `DOLLARS_A_MONTH`.** Leave "Preserve Content Credentials" off.
10. Try the drawing with the real Images once, with a photo that has a place, a copyright note and a color profile in it: `images` with
    `"remote": true` in `photos/wrangler.jsonc`, then `wrangler dev`. The tests only use the stand-in on this computer. Should Cloudflare write a JPEG
    that `picture.js` doesn't know, it would refuse every photo.
11. Deploy it: `pnpm exec wrangler deploy --config photos/wrangler.jsonc`. It is still off then, and needs no key. Bring [its limits](#how-careful-the-check-is) there: without them every photo waits, and nothing says why. Then set `CHECK` to `"on"` there, with a pull request, and deploy it again. Nothing calls it yet.

**The service.** Its account at Cloudflare needs **Workers Paid**. The free plan gives a request 10 ms of computing, and a photo of 1 MB can need more than that. It also gives a turn of the timer only 1,000 requests to
the storage.

12. **Make the two storages**, without public access and without a domain of their own:
    ```sh
    pnpm exec wrangler r2 bucket create trailgood-photos
    pnpm exec wrangler r2 bucket create trailgood-held-photos
    pnpm exec wrangler r2 bucket dev-url get trailgood-held-photos     # disabled. The same for trailgood-photos
    pnpm exec wrangler r2 bucket lifecycle list trailgood-held-photos  # nothing that deletes
    ```
    **Neither gets a lock**, as a hiker can take a photo back, and a person has to be able to settle an alert. And no rule that deletes after some days: the Worker does that, and what is held only goes by a
    person. Whoever may open the storage of this account can also open held photos. Keep that to as few people as possible.
13. **The secrets** are those of [routes](#going-live-with-routes), and are there: `pnpm exec wrangler secret list` names `ACCOUNT_KEY`, `APPLE_TEAM`, `APPLE_KEY_ID` and `APPLE_KEY`. There is no new one.
14. **In `wrangler.jsonc`**, take the `// PHOTOS: ` off each of the five lines that begin with it: both storages, the check, the timer and the limit for pictures. Set `PHOTOS` to `"on"`. `test/worker.test.js` and `test/setup.js` hold
    on to what is there, so change them too. Once that is merged, deploy from `main` on the owner's computer: `pnpm exec wrangler deploy`. It lists the storages, `CHECK` and the schedule `*/5 * * * *`.
15. **Look that it answers.** The first list comes with the first turn of the timer, so wait 5 minutes:
    ```sh
    url=https://share.trailgood.app/v1
    curl -s $url/photos                                                                              # {"format":1,…"photos":[
    curl -s -X POST -H 'Content-Type: application/json' -d '{"format":1}' $url/photos                # signIn
    curl -s -o /dev/null -w '%{http_code}\n' $url/photos/picture/$(printf '0%.0s' {1..32})           # 404
    curl -s -o /dev/null -w '%{http_code}\n' -X POST -H 'Content-Type: application/json' \
      -d '{"format":1,"id":"00000000000000000000000000000000","reason":"other"}' $url/photos/report   # 204
    curl -s $url/routes | head -c 12                                                                 # {"format":1, as before
    ```
    If the list still is a 503 after 10 minutes, the timer doesn't run: look at the Worker in the dashboard, under "Triggers".
16. **The app**: make photos small (at most 1,600 px and 1 MB), turn them upright, bring them to sRGB, blur, and take out everything hidden. `HikerPhotos.isLive = true`, and a TestFlight build. Send a photo, say yes to it on the admin page, and find it on a second iPhone.
    Report it there, keep it, report it for something else, and take it down. Take one back, and delete the account. Then only `v1/list.json` is left in `trailgood-photos`.

**To stop it**

- **Everything:** set `PHOTOS` to `"closed"` and deploy. Phones delete the photos they have when they next get the list, which is within a day when they are online. Leave the five lines as they are: what takes photos away needs them. `"on"` brings all of it back.
- **Only the check:** set `CHECK` to anything but `"on"` in `photos/wrangler.jsonc` and deploy that. Photos then wait, for 30 days at most.
- **Never `"off"` once a photo has come**, and never take the timer out.

`DOLLARS_A_MONTH` is 5, which is enough for about 10,000 photos. When the limit is reached, photos wait for the next month. It counts each photo, also those that Cloudflare doesn't charge for.

#### What people have to be told

None of it is written yet, but for the text in the app:

- **In the app, before the first photo:** that only people who are 18 or older may send one, that a model at Cloudflare looks at it, that a person looks too,
  and how long it is kept. Ask, and send nothing without a yes. Photos need another yes if a company
  is ever added or changed.
- **The privacy policy:** the same, what is sent with a photo, how to delete it and how long it stays in backups, that a photo may be kept and
  reported if the law asks for it, also after the hiker took it back or deleted the account, and that the check can be wrong.
- **App Store Connect:** photos in the privacy answers, linked to the account, and the filter in the notes for the review.
- **The terms for photos:** that it is for people from 18 on, what isn't allowed, and that TrailGood may refuse or remove a photo. That it is the hiker's own photo, that TrailGood may show it to everybody, and take out a copyright note that is
  hidden in the file. That who breaks this again and again is blocked.
- **On the website and in the app, how to complain**, and that somebody answers soon: about a photo of oneself, and about one of one's own. Intimate pictures go within 48 hours, with every copy. That law is probably not about us, but it is right all the same.
- **Where somebody signs in to share:** that there are parental controls that can keep harmful things from children, and where to find out about them, as [47 U.S.C. § 230 (d)](https://www.law.cornell.edu/uscode/text/47/230) wants it.
