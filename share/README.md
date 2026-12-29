# share.trailgood.app

A small Cloudflare Worker that takes the hikes people send with the app ("Help the map with this hike"), so a person can look
at them and use them for the trail data. It is the only thing that anybody sends to TrailGood.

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

`.github/workflows/share.yml` runs both. No Cloudflare account is needed.

## Looking at hikes that wait

Lines are where people walked. Look at them on your own computer, and don't open them on a website or hand them on.

1. In the Cloudflare dashboard, open R2 and the bucket `trailgood-shared-hikes`. It lists what waits, under `v1/`.
2. Get the ones to look at, and make one file of them:
   ```sh
   pnpm exec wrangler r2 object get trailgood-shared-hikes/v1/<name>.json --remote --file waiting/<name>.json
   node look.js waiting/*.json > waiting/hikes.geojson
   ```
   One of about 30 bytes is the mark of a line that was taken back or looked at. `look.js` leaves those out, and whatever else ever reads the
   bucket has to do the same (`isMark` in `hike.js`). Git ignores `waiting/`. Open `hikes.geojson` in a program on this computer, such as QGIS or JOSM.
3. Draw what is missing in trailgood-data as a trail line of its own. **Never publish a line as it was sent**, and don't take over
   a part that leads to a house or over private land. One hike alone doesn't show that a trail is there or that it is allowed.
4. Delete the lines, here and on your computer. `looked.js` puts a mark in place of each. It leaves
   a mark alone that was there when it looked. If the hiker takes the line back in the second after that, the mark says "looked at"
   instead of "taken back". The line is gone either way:
   ```sh
   node looked.js waiting/*.json && rm -r waiting
   ```
   **Never delete a line or a mark by hand**, in the dashboard or with `wrangler`. The name would be free again, and a line that
   is still on its way could come back after the hiker was told that it is gone. Only the rule after 365 days removes marks.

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
