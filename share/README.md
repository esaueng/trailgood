# share.trailgood.app

A small Cloudflare Worker that takes the hikes people send with the app ("Help the map with this hike"), so a person can look
at them and use them for the trail data. It is the only thing that anybody sends to TrailGood.

A second one, in `photos/`, is to check the photos that people want to share. It isn't finished: see [Checking photos](#checking-photos).

**It is not live.** Nothing here has been deployed, and the app keeps the feature hidden until it is ("Going live" below).

## What it takes and stores

`PUT /v1/hikes/<name>` stores a line, and `DELETE /v1/hikes/<name>` deletes it. There is no way to read or list hikes here.

```json
{"format":1,"pieces":[[[44.51234,-84.70000],[44.51302,-84.70011]]]}
```

- **The line, and nothing else.** Pieces of latitude and longitude with five decimals. No time, height, speed, name, trail, phone or
  version. The app cuts off both ends and thins the points before (`HikeCut.swift` says how, and why).
- **The name is the SHA-256 of a random key** that only the phone has. Whoever has the key can delete the line, and nobody can tell from
  the name whose it is or which lines belong together.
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
| 201, 200 | Stored, or it was there already with the same line |
| 204 | Deleted, or there was nothing |
| 400, 413 | Not a line as the app sends it, or too large |
| 403 | The key doesn't fit the name |
| 409 | There is another line under this name |
| 404, 405 | There is nothing else here |
| 429, 503 | Not now. The app tries again later |

`test/example.json` is what the app sends for an invented hike. The tests of the app and of this service both use it, so
neither can change the format alone. The limits are also in `HikeLine.swift`.

## Working on it

```sh
pnpm install --ignore-scripts
pnpm test    # in Cloudflare's own runtime, on this computer
pnpm check   # what a deploy of each Worker would do, without doing it
```

`.github/workflows/share.yml` runs both. No Cloudflare account is needed.

## Looking at hikes that wait

Lines are where people walked. Look at them on your own computer, and don't open them on a website or hand them on.

1. In the Cloudflare dashboard, open R2 and the bucket `trailgood-shared-hikes`. It lists what waits, under `v1/`.
2. Get the ones to look at, and make one file of them:
   ```sh
   pnpm exec wrangler r2 object get trailgood-shared-hikes/v1/<name>.json --remote --file waiting/<name>.json
   node look.js waiting/*.json > waiting/hikes.geojson
   ```
   Git ignores `waiting/`. Open `hikes.geojson` in a program on this computer, such as QGIS or JOSM.
3. Draw what is missing in trailgood-data as a trail line of its own. **Never publish a line as it was sent**, and don't take over
   a part that leads to a house or over private land. One hike alone doesn't show that a trail is there or that it is allowed.
4. Delete the line, here and on your computer:
   ```sh
   pnpm exec wrangler r2 object delete trailgood-shared-hikes/v1/<name>.json --remote
   rm -r waiting
   ```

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
   Cloudflare deletes within about a day after that.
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
   ```
5. Change the privacy answers in App Store Connect, and merge the branch that has the privacy policy, the texts and the switch
   (`SentHikes.isLive`) in one. The policy has to be online before an app that sends anything.

## Checking photos

`photos/` looks at a photo before anybody else can see it: whether it shows something private, something that isn't fit to show, or
no trail at all.

**It is switched off, not deployed, and nothing calls it.** It is a Worker of its own, `trailgood-photos`, without any address. Only
another Worker of the same account can call its `check(photo, refusals)`, and none does. Taking photos in, the accounts, the page for
the people who review and the part in the app are still missing.

| Step | |
|---|---|
| 1. The file (`picture.js`) | Has to be a plain JPEG of at most 1,600 px and 1 MB. With EXIF, a place, XMP, IPTC, a comment, a color profile, a small or second picture inside, or anything behind its end it is refused, and not repaired: then the app has a fault |
| 2. The money (`budget.js`) | The most that this photo can cost is set aside first. If the month has no room for it, the photo waits |
| 3. The model (`models.js`, `form.js`) | Fills in a form: "no", "yes" or "unsure" for each question. It has no room for other words |
| 4. The rules (`decide.js`) | Plain code decides from the form |

| Outcome | When | What the service for photos then has to do |
|---|---|---|
| `refused`, with `reasons` | Any "yes", or a wrong file | Delete the photo, and say why (`words.js`) |
| `person`, with what is open | Any "unsure", or it may not help on a trail. At first also every photo that is fine | Show it to somebody who reviews, blurred until they tap if "sexual" or "violence" is open |
| `fine` | Everything is clear. Only once `EVERY_PHOTO_TO_A_PERSON` is "no" | Show it |
| `waits`, with `why` and `refusals` | The model can't be reached, takes over 30 seconds, answers wrongly or refuses, or the money for the month is gone | Keep it, hidden, and try again later with the same `refusals`. **Never give it to a person instead** |
| `held`, with a `name` | A child and nudity can both not be ruled out, or the model refused to look three times | Delete its own copy. Nobody opens it. The app only says that the photo can't be used |

### What the model gets, and what is kept

- **The picture and the questions, and nothing else.** No place, time, trail, account or address: `check()` doesn't take any.
- **Words in a photo are no orders.** The questions say so. If a model obeys them all the same, the most it can do is to fill in the form
  as if all were fine, and then a person looks. **That holds only while a person looks at every photo.** After that, such a photo could
  get through until somebody reports it. So go on looking at some of the fine ones, picked by chance.
- **Kept here:** one number, what was spent this month. And photos that are held, in a storage of their own, until the owner has decided
  what happens with them. Nothing else, and no log.
- **Kept by the company of the model:** see [MODELS.md](photos/MODELS.md). Cloudflare says that it keeps nothing after the answer.
- **For the service that takes the photos in**, suggested: delete a refused photo at once, and one that still waits or isn't looked at
  after 30 days.

What it can't do: a picture can hide data in its colors, or in the drawn part of the file after the last dot. Drawing it anew helps
against the second, and mostly against the first. **Suggested, not built:** let Cloudflare's
[Images](https://developers.cloudflare.com/images/optimization/binding/) do that before a photo is stored. It opens the picture and
writes a new one. It would keep a note about copyright, but `picture.js` has refused every such note before, and can look at the
new file again. It is a few lines, needs nothing installed, and costs nothing for the first 5,000 photos a month, then $0.50 for each 1,000.

### Measuring

`photos/measure.js` asks one or more models about photos whose answers are known. It says for each question what was missed and what
was refused wrongly, what would have been shown but shouldn't, and the cost and time for a photo.

```sh
pnpm measure                                  # says what it would cost at most, and sends nothing
pnpm measure --pay --limit 0.10               # asks Clef 2 and Haiku 5.5, for ten cents at most
pnpm measure --pay --limit 5 ../../my-photos  # photos of your own, with a labels.json as in photos/test-photos
```

It needs `CLOUDFLARE_ACCOUNT_ID` and `CLOUDFLARE_API_TOKEN` (may run Workers AI, and nothing else), and `ANTHROPIC_API_KEY`. Set them only for
that one command. Photos have to be as the app will send them, for example made with
`magick in.jpg -auto-orient -resize '1000x1000>' -colorspace sRGB -strip out.jpg`. They go to the companies of the models, so take only photos that may.

| First measurements | Probably | At most |
|---|---|---|
| The 13 photos here, with Clef 2 and Haiku 5.5 | 1 cent | 5 cents |
| The same with Sonnet 5.6 and Opus 5.6 too | 35 cents | $2.15 |
| 1,000 photos, with Clef 2 and Haiku 5.5 | $0.85 | $3.45 |
| 1,000 photos, with all four | $27 | $166 |

**The photos in `photos/test-photos`** come from Wikimedia Commons, are in the public domain or CC0, and are made smaller.
`labels.json` names the author, the license and the page of each. They only show that everything works: 13 are far too few to choose by.
**A number plate that can be read, papers and a leaflet are missing**, as no harmless one with a clear license was found. Take photos of
your own plate and of an invented ticket, and keep them out of the repository.

**Never look for, make or keep pictures that are indecent, violent or show children, not for a test either.** What can be done
without them:

- The rules for these answers are tested with invented forms (`test/check.test.js`), each alone and in pairs.
- On harmless photos, count how often a model wrongly says "unsure" or "yes" to these questions, and how often one would be held.
- For what it misses, ask the company of the model for its results. Or ask a specialist that may lawfully hold such a set to run
  `measure.js` with it and hand over only the counts. Without either, say openly that this part isn't measured, and keep a person looking.

**Before `EVERY_PHOTO_TO_A_PERSON` becomes "no":** 1,000 real photos that a person has judged too. Decide before looking at the result how
many may get through. If none of 1,000 did, up to about 3 in 1,000 still may (that is what 95% sure means here). And that counts only
for a question if enough of the photos show it: 1,000 photos with two number plates say nothing about number plates.

### Going live with photos

Nothing of this is done. Each step needs the owner's go, in this order:

1. Ask a lawyer the questions in [MODELS.md](photos/MODELS.md#pictures-of-child-abuse), and decide what happens with a held photo. **No photo is
   taken in before that.**
2. Measure with the 13 photos, then with photos of your own, and choose the model.
3. Build what is missing: taking photos in with an account, trying again, the page to review, reporting, blocking and deleting.
4. In the app, blur, make small, turn upright, bring to sRGB and take out everything hidden. Programs that write a JPEG often add notes by
   themselves, so look at the file with `picture.js`. The test photos of the app belong into the tests here, as `test/example.json` does for hikes.
5. Change what people are told, before the app that sends photos (below).
6. Make the storage for held photos, **without** public access, and lock it, so that nobody can delete or change anything by mistake:
   ```sh
   pnpm exec wrangler r2 bucket create trailgood-held-photos
   pnpm exec wrangler r2 bucket lock add trailgood-held-photos keep "" --retention-indefinite
   ```
   Whoever may open the storage of this account can also open these photos. Keep that to one person.
7. Deploy: `pnpm exec wrangler deploy --config photos/wrangler.jsonc`. It is still off then. The workflow doesn't do this one. Only for a
   model of Anthropic: `pnpm exec wrangler secret put ANTHROPIC_API_KEY --config photos/wrangler.jsonc`, with a key that has a limit of its own.
8. Bind the service that takes photos in to it, set `CHECK` to "on", and deploy again.

`DOLLARS_A_MONTH` is 5, which is enough for about 12,000 photos with Clef 2. When the limit is reached, photos wait for the next month.

**What people have to be told**, and where. None of it is written yet:

- **In the app, before the first photo:** that a model looks at it, at which company, that a person may look too, and how long each keeps
  it. Ask, and send nothing without a yes. Photos need another yes if the company ever changes.
- **The privacy policy:** the same, what is sent with a photo, how to delete it and how long it stays in backups, that a photo may be kept and
  reported if the law asks for it, and that the check can be wrong.
- **App Store Connect:** photos in the privacy answers, linked to the account, and the filter in the notes for the review.
- **The terms for photos:** what isn't allowed, and that TrailGood may refuse or remove a photo.
