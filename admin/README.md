# admin.trailgood.app

The private site of TrailGood's owner: what waits, new trails, the state of the trail data, the servers and the app. It is a small
Cloudflare Worker with plain pages, and [a helper](#lines-that-hikers-sent) that reads maps. Only one person gets in.

| Page | |
|---|---|
| Today | What waits, most important first, and a few numbers |
| New trails | [Lines that hikers sent](#lines-that-hikers-sent), drawing a trail from a public source, and where each drawn trail is |
| Trail data | Which edition is out, closures, how sure we are, regions, the daily check and the weather, open issues |
| Servers | Whether data., share. and trailgood.app answer, how old the files are, and [totals for each day](#keys) |
| App | TestFlight and the App Store, without names or addresses of testers |
| Photos | [Photos that hikers sent](#photos-that-hikers-sent): those that were reported, and those that wait for a yes. It isn't switched on yet |
| Routes | The page says what comes before the first one |
| Dates | Keys, certificates and so on that run out. Today reminds you 30 days ahead |

## The lock

- **Cloudflare Access** stands before the address and lets in one account.
- **The Worker checks again** (`lock.js`), on every request, for pages and pictures too: the signed token of Access has to be there, signed with a
  key of the team (RS256 and nothing else), for this site, in force with a beginning and an end, and for the owner's address. So a wrong setting in Access alone
  opens nothing.
- **Without its three secrets it lets nobody in.** Whatever is wrong, the answer is 403 and says no more. There is no switch that turns this
  off: trying it out on your own computer uses [the same lock with invented keys](#trying-it-out).
- **Another website can't use your sign-in.** Changing anything takes a POST with JSON from our own page, and nothing allows another origin.
- **The pages load nothing from outside**, and set no cookie. Only Today and Trail data may ask one other address, GitHub's public API. The pages with lines
  and photos may not.
- **No log, no trace, no preview address, no workers.dev address.**

What is from hikers, testers or another service goes into the pages as text, never as HTML.

## Lines that hikers sent

It is the page of [`pnpm review`](../share/README.md#looking-at-hikes-that-wait), with the same modules and the same rules. That README says how
lines are compared, what you can do with a place, and why a line is never deleted by hand.

- **A line is only in memory**: of the Worker while it passes through, and of the page until you close it. It is never in an address, a log, an error, a cache
  or the storage of the browser. Its random name is only ever in the body of a request. Today gets nothing but how many there are.
- **They come only when you tap "Look at the lines".** Don't take pictures of the page with real ones.
- **Finishing puts the mark in place of the line** if it is still the one you looked at. The storage checks that in the moment in which it writes. So
  a hiker who takes the line back in that very second keeps their own mark. There is no way to delete a line here.
- **A drawing** has nothing of the lines in it. It is kept in this site's own storage until it is [taken](#taking-drawings-into-the-trail-data).

**Maps.** `pnpm review` fetches whole maps, so that nobody can tell from a request where a line is. That is up to 162 MB, too much for a phone. Here the
page asks the Worker for pieces of a map. Which piece stands in the body of the request. Every piece has 1 MB. The last one of a map begins earlier and has some
of the one before, as its size would give it away else.

The pieces don't come from data.trailgood.app. Cloudflare keeps a list of some of the requests for it, with [the size of the headers in it](https://developers.cloudflare.com/cache/troubleshooting/edge-vs-cache-response-bytes/), and
one of those headers says where a piece begins and ends. So a small Worker of its own, `trailgood-maps` (`maps/`), reads them from the storage. It has no address. Only
another Worker of the same account can call it, [without going over the internet](https://developers.cloudflare.com/workers/runtime-apis/bindings/service-bindings/), and that is the one of this site. Its one method gives one piece of one base map. A binding to a storage could also write there, and we found
no setting for one that only reads. So the Worker of this site has no binding to the public files, and in the helper a test looks for anything that would write.

What Cloudflare still keeps (its pages were read on January 1, 2027):

- **Which region, about how many pieces, and when.** [For the storage](https://developers.cloudflare.com/r2/platform/metrics-analytics/) that is the name of the file, the operation, whether it worked, and the time, for 31 days. The name is that of the map of one of 13
  regions, each of them several counties large. Each piece is one operation, and is asked for once while it is in the memory of the page. The trails of a region come as a whole file over data.trailgood.app, and say the same.
- **That pieces were fetched.** The page's own requests to this site are in Cloudflare's list with an address that is the same for all, the time, and one size. [For both Workers](https://developers.cloudflare.com/workers/observability/metrics-and-analytics/) there is how often and when they
  ran, whether it worked, and how long it took.
- **How many bytes were read.** Always the same number. Cloudflare's "retrieved bytes" stand beside the name of the file, and neither of its pages says whether only the content
  counts. So we measured it on January 1, 2027, with a file of random data of 20,983,865 bytes: each piece counted as 1,048,576 bytes, at the very beginning, in the middle and at the very end.

We found no other field that differs from piece to piece, besides how long each took. That wasn't measured.

The index and all whole files are checked in the page, by our signature and their hash. A piece of a map can't be: the hash is for the whole
file. So a base map is as trustworthy as our own server, which is fine for looking at, and nothing of it goes into a drawing.

## Photos that hikers sent

One photo at a time, large, with its month, its trail and the spot on the map. Those that were reported come first, then those that wait, the oldest first. What
each answer does is in [the contract](../share/README.md#photos-for-other-hikers). The page uses the modules of `share/photos/` that it names, and says so when one of
them says no.

- **It is off until this Worker has both storages**, `PHOTOS_STORE` for the photos and `ROUTES` for the accounts. `wrangler.jsonc` has the lines as comments, as a deploy
  fails while a storage isn't there. Once both are, take the slashes away and deploy. The third line, `HELD`, is for [the alerts](#alerts).
  Without it nothing is said about them.
- **It never asks the service whether that is on.** So it goes on working when `PHOTOS` is `"closed"`.
- **A picture comes when it is its turn, and not before you tap "Look at the photos".** "Show it to hikers" and "Keep it" work only once it was there for a moment, so a
  second tap that was meant for the last photo does nothing. "Don't use it" and "Take it down" ask for a reason first. That can't be undone. A wrong yes can: "Look at it again", then take it down.
- **If a report comes while you look**, your answer isn't done. The page says so, shows the photo again with what is new, and waits for another answer. The same when another picture came under the same ID.
- **"Find a photo"** is for somebody who writes to us and wants one taken down. They can say which trail, perhaps the month, and what is in it. So it lists the trails of all photos that hikers get now, as
  on their own list, and shows those of one trail one after the other. The names of the trails are found in the browser, so what you type goes nowhere. One that is reported isn't there, but at the top of Photos.
  An intimate picture has to be gone within 48 hours of such a message, by law.
- **A damaged photo that hikers could get** can't be shown, but it can be taken down, or made an alert when it may be evidence. One that only waits is left alone.
- **Keys** stand on the buttons where there is a keyboard. They can be switched off.
- **Blocking** is for all photos and all routes of an account. The page says which photos you decided about just now are from the same account, and never what the
  account is called. It can be unblocked there until you leave the page, and later with `unblock` of `share/routes/review.js`.

**What may not be opened.** `pages/photo-rules.js` decides that, for the page and for the Worker:

| | |
|---|---|
| "sexual" or "violence" is open, or it was reported as `intimate`, `child` or `violence` | Blurred until a tap. What is on the page before that are about 14 by 10 dots, and not the picture |
| A child **and** something sexual are both open or reported | Never. The Worker gives out no picture, and takes no answer but "Make it an alert", as it may be evidence. A report that you left before counts too |

The last one is `isLocked` in `share/photos/review.js`, for the service as well. What the page says then is `LOCKED` in `pages/photo-rules.js`.

**What is kept where**

- **The picture** is only in memory: of the Worker while it passes through, and of the page until the next one comes. The page checks it against the length and SHA-256 that were announced, and
  draws it on a canvas. So it has no address in the browser, and can't be a page or a script. It is never in a log, an error, a cache or the storage of the browser. As with any page, the
  browser or the system could write memory to the disk, or show the window in the list of open apps.
- **The ID of a photo and the name of an account** are only ever in the body of a request or an answer.
- **What you decide** is in the storage of the photos (`approved/`, `refused/`, `kept/`), and who is blocked in the one of the routes. This site writes nothing else there. The service
  carries it out, and deletes the photo.
- **Alerts** are in a storage of their own, `HELD`. This site deletes there, and notes that somebody looked and the number of a report.
- **Today** gets the numbers, and since when the oldest alert waits, and no photo is read for them.

**What Cloudflare can see**

- It has the storages, so it could read all that is in them, as with everything here.
- Of [each operation in a storage](https://developers.cloudflare.com/r2/platform/metrics-analytics/) it keeps the name of the file, whether it worked and the time, for 31 days. So there is which photo was looked at and
  decided about, by its ID, and when. Which account it is from isn't in that name, but the names of the files of accounts are in the same list, at the same time.
- Of the page's own requests, [the address](#lines-that-hikers-sent), the time and the size. The address is the same for every photo, such as `/api/photos/picture`. **The size is close to that of the picture**, and the public list will have the
  exact size of each. So whoever has both could tell which photo was looked at. That is less than the names above say, so it isn't hidden.
- For the map: which region, as for lines. The spot itself is in no request.

### Alerts

A photo that may show abuse of a child is held by the service, and so is one that the model refused to look at. Each is an alert, and you have to settle it: delete it, or report it.
Alerts come first on Today and on Photos. **Once one has waited for 72 hours, the service takes no photos any more.** What each step does is in
`share/photos/held.js`. The page is `pages/alert.js`, what it says is in `pages/alert-words.js`, and the Worker's part is `held.js`.

- **An alert has a page of its own**, and is never in the row of the other photos. It says what led to it, and asks for no picture.
- **"Look once"** comes with a warning. The picture is small, gray and blurred, and clear only while you hold the button. It goes when you leave the window, and the
  page then asks for it anew. That somebody looked, and when first, is noted once it was clear, as a report has to be true about that. There is no menu on it, no dragging, and it isn't printed. A
  picture of the screen can't be prevented.
- **"Nothing of that kind. Delete it"** works only after you have seen it clearly, or somebody had looked before. It asks once more. One
  without any picture can be deleted too, after that question.
- **"I have to report this"** works without looking too. It has the steps, the facts to copy, and a field for the number of the report. With that number, everything is kept for a
  year, with the account and its other photos, and the account is blocked. Only after that year "Delete now" is there.
- **"Destroy the picture"** is on the page of a report, for when the police ask for that. It deletes each copy of that one picture. What is known about it stays for its year. It says so when it is too early,
  as the service needs about half an hour after a report to delete the photo itself.
- **A report that broke off** after its number was noted still waits, and says so. It can only be finished then, with that number, and not be deleted.
- **"This has to be reported"** is under each photo in the review, and makes it an alert. It passes on whether the picture was ever there clearly, as a report has to be true about that.
- **Only the name of an alert is in an address**, behind the `#`, which the browser sends to nobody. It is made of the ID and the SHA-256 of the photo. It does stay in the history of the
  browser. The account, the trail and the spot are only in the answer for that one alert.
- **The facts that you copy** are in the clipboard of your device, until something else is. Some devices share it with others of yours.

## Taking drawings into the trail data

This site holds no key for GitHub and can't publish anything. Drawings wait in the bucket `trailgood-admin`, as the files that `surveys/` in
trailgood-data takes. On your own computer:

```sh
pnpm install --ignore-scripts
pnpm exec wrangler login                 # once
pnpm take ~/trailgood-data --look        # what is ready
pnpm take ~/trailgood-data               # writes the files into surveys/, and marks the drawings as taken
```

It makes no commit. Look at the files, commit them on a new branch there, and open a pull request. When more than one account has the storage, set
`CLOUDFLARE_ACCOUNT_ID`. New trails then shows each as taken.

**The command never writes a drawing.** What it took stands beside it (`taken/`), with the hash of exactly the text that it took. So a change that you save in
that very moment is never lost: the newer drawing is simply ready again, and the next run says which file is left of the older one.

**Removing** puts a small mark in place of the drawing, only if it is still the one you saw, as the storage can't delete with such a condition. The mark has nothing of
the drawing in it, shows up nowhere and stays. A thousand of them are 30 KB. To clear them out, delete whatever in `drawings/` has 27 bytes.

**Live** is what the page says when the published trails have at least 80% of the line just as it was drawn (within 1 m), in stretches from its
source. It goes by length, over all parts of the drawing. They don't name the drawing itself. When only some trail runs there, the page says that and no more.

**trailgood-data's rules** for links, names and files of drawings that lines helped with are in `share/review/data-rules.js` too, so that you hear of a problem
while you draw. `share/test/data-rules.json` has examples that both were run with.

A drawing that lines helped with says so, as a `field_report`. One from a public source alone says whose source it is, when it is from and which
terms let us use it, and nothing about hikers.

## Trying it out

```sh
pnpm install --ignore-scripts
pnpm try            # the whole site with invented data, on http://127.0.0.1:8790
pnpm try nothing    # nothing waits, and there are only 4 testers
pnpm try failing    # jobs fail, and keys aren't taken
pnpm try silent     # no service answers
pnpm try nokeys     # without the keys for Cloudflare and Apple, and photos aren't switched on
pnpm test
pnpm check          # what a deploy would do, without doing it
```

Lines, photos, drawings, dates, issues, testers and totals are invented. The photos are drawn in code (`try/pictures.js`). No account is needed. Only the public trails and maps are real: they come from
data.trailgood.app, and the first start fetches about 16 MB into `../share/.maps/`. The map of another region is fetched whole when you open it, up to 162 MB.

It is the Worker and its helper as they would be deployed, with the settings of both `wrangler.jsonc` and the lock. `try/try.js` stands where Access stands, and signs tokens with a key that it
makes for each run, for a team, a site and an owner that don't exist. None of that is in the Worker, so it can't be deployed by accident.

`.github/workflows/admin.yml` runs the tests and the check.

## Keys

| Secret | What for | The weakest that is enough |
|---|---|---|
| `ACCESS_TEAM`, `ACCESS_AUDIENCE`, `OWNER_EMAIL` | The lock. Without them nobody gets in | No keys, but they belong in no file, commit or pull request |
| `CLOUDFLARE_ACCOUNT`, `CLOUDFLARE_ANALYTICS_TOKEN` | Files fetched a day and how much is stored | A token with only **Account Analytics: Read**, for this one account |
| `APPLE_KEY_ID`, `APPLE_ISSUER`, `APPLE_KEY` | TestFlight and the App Store | A team key with the role **Marketing** |

The last two are optional. Without them the page says that it isn't connected.

**The totals** are of R2, which counts how many files were fetched from a bucket and knows no address of anybody. The site asks for one number for
each day that is over. A day with fewer than 10 is never sent as a number. It never asks for addresses, countries, devices, single requests, or which files. There are
no numbers by region on purpose: a region with few hikers would come close to telling about one of them.

**Few testers.** With fewer than 10 testers, or when Apple doesn't say how many there are, a number can be about one person. Then the Worker holds back the installs, and says only "iPhone" or "Apple Watch" instead of the
model. Crashes of a build are always shown, as they are there to be fixed, and never with anything that says whose they are. How often somebody opened the app is never
shown: Apple sends it along, and it ends in the Worker.

**Apple's role.** Apple names "Account Holder, Admin, App Manager, Developer, or Marketing" for seeing [testers](https://developer.apple.com/help/app-store-connect/test-a-beta-version/view-tester-information/),
[the state and numbers of builds](https://developer.apple.com/help/app-store-connect/test-a-beta-version/view-builds-and-metrics/) and
[their feedback](https://developer.apple.com/help/app-store-connect/test-a-beta-version/view-tester-feedback/) (read on December 31, 2026). Of these, Marketing can do the least: it can't upload a build, as Developer can. With a key of
that role all seven questions of the site were answered on January 1, 2027. A team key is for all apps of the account. Each token that the site makes of it is good for two minutes and for one
question, and no question asks for names or email addresses.

Put the day on which a token runs out into Dates.

## Going live

Each step needs the owner's go. Do them in this order, in `admin/`:

1. Make the private storage, and see that it has no public address. Both answers have to say so:
   ```sh
   pnpm install --ignore-scripts
   pnpm exec wrangler r2 bucket create trailgood-admin
   pnpm exec wrangler r2 bucket dev-url get trailgood-admin
   pnpm exec wrangler r2 bucket domain list trailgood-admin
   ```
2. In Cloudflare, under Zero Trust, look at the Access application of `admin.trailgood.app`: one policy, "Allow", with only the owner's address, no "Bypass" and no "Service Auth". It has to
   cover the whole address, without a path. Copy its "Application Audience (AUD) Tag".
3. Deploy the helper first, as the site is bound to it. Then the site. Nobody gets in yet, as the secrets are missing:
   ```sh
   pnpm exec wrangler deploy --config maps/wrangler.jsonc
   pnpm run packages && pnpm exec wrangler deploy --config wrangler.jsonc
   ```
   The first command may not name any address. In the dashboard, `trailgood-maps` has no domain and no route, and `workers.dev` and preview addresses are off.
4. Give it the three secrets. Each command asks for the value, so that it isn't in the history of the Terminal:
   ```sh
   pnpm exec wrangler secret put ACCESS_TEAM       # something.cloudflareaccess.com, without https://
   pnpm exec wrangler secret put ACCESS_AUDIENCE   # the 64 letters and digits of step 2
   pnpm exec wrangler secret put OWNER_EMAIL       # the address in the policy
   ```
5. Check from outside. The first two have to lead to the sign-in of Access (302) or say 403, and none may show anything of the site:
   ```sh
   curl -sS -o /dev/null -w '%{http_code}\n' https://admin.trailgood.app/
   curl -sS -o /dev/null -w '%{http_code}\n' https://admin.trailgood.app/look.css
   curl -sS -o /dev/null -w '%{http_code}\n' -H 'Cf-Access-Jwt-Assertion: a.b.c' https://admin.trailgood.app/api/lines
   ```
   Then sign in with the owner's account, and try another account: it may not get in.
6. In the dashboard, see that logs and traces are off for both Workers, and that the site has no address besides `admin.trailgood.app`. Keep Web Analytics, Network Error Logging and Logpush for the zone off.
7. If you like, connect Cloudflare's totals and Apple:
   ```sh
   pnpm exec wrangler secret put CLOUDFLARE_ACCOUNT
   pnpm exec wrangler secret put CLOUDFLARE_ANALYTICS_TOKEN
   pnpm exec wrangler secret put APPLE_KEY_ID
   pnpm exec wrangler secret put APPLE_ISSUER
   pnpm exec wrangler secret put APPLE_KEY < AuthKey_XXXXXXXXXX.p8
   ```
   Then keep the `.p8` file somewhere safe, or delete it: Apple gives it out only once.

**Later deploys** are best done by hand too, both commands of step 3 in that order. Whoever can deploy these Workers can read the lines and change the public files, so a token for that at GitHub is one more thing that could get
lost. The workflow can do it all the same, by hand and on `main` only. It needs a GitHub environment `admin` limited to `main`, with the
environment secrets `CLOUDFLARE_ADMIN_API_TOKEN` (may edit these two Workers and the domain, and nothing else) and `CLOUDFLARE_ADMIN_ACCOUNT_ID`.

If the site ever has to go at once, `pnpm exec wrangler secret delete OWNER_EMAIL` shuts it for everyone.

## Adding a page

A line in `PAGES` of `answers.js` with what it may ask, one in `MENU` of `build.js`, a sign in `pages/signs/` and a script in `pages/`. What it shows comes from a route in `worker.js`.
Reviewing routes belongs in the page that is there for it. A page with anything that hikers sent never gets `github`.

The Worker stays small, as it may have only 10 ms for a request: it checks who asks, and passes on. Comparing lines, reading maps, checking signatures and counting trails all
happen in the browser.
