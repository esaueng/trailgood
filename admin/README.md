# admin.trailgood.app

The private site of TrailGood's owner: what waits, new trails, the state of the trail data, the servers and the app. It is a small
Cloudflare Worker with plain pages. Only one person gets in.

| Page | |
|---|---|
| Today | What waits, most important first, and a few numbers |
| New trails | [Lines that hikers sent](#lines-that-hikers-sent), drawing a trail from a public source, and where each drawn trail is |
| Trail data | Which edition is out, closures, how sure we are, regions, the daily check and the weather, open issues |
| Servers | Whether data., share. and trailgood.app answer, how old the files are, and [totals for each day](#keys) |
| App | TestFlight and the App Store, without names or addresses of testers |
| Photos, Routes | Nobody can send either yet. Each page says what comes before that |
| Dates | Keys, certificates and so on that run out. Today reminds you 30 days ahead |

## The lock

- **Cloudflare Access** stands before the address and lets in one account.
- **The Worker checks again** (`lock.js`), on every request, for pages and pictures too: the signed token of Access has to be there, signed with a
  key of the team (RS256 and nothing else), for this site, in force, and for the owner's address. So a wrong setting in Access alone
  opens nothing.
- **Without its three secrets it lets nobody in.** Whatever is wrong, the answer is 403 and says no more. There is no switch that turns this
  off: trying it out on your own computer uses [the same lock with invented keys](#trying-it-out).
- **Another website can't use your sign-in.** Changing anything takes a POST with JSON from our own page, and nothing allows another origin.
- **The pages load nothing from outside**, and set no cookie. Only Today and Trail data may ask one other address, GitHub's public API. The page with the lines
  may not.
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
page asks the Worker for pieces of a map, and the Worker gets them from data.trailgood.app. Which piece it is stands in the body of the
page's request, and in the `Range` header of the Worker's. Cloudflare keeps a list of some requests for about a month, with address, size and
status, but neither of these two. All pieces are 1 MB, so the size doesn't give it away either. What the list can show is that this site opened the map of one of
13 regions at some time, each of them several counties large, and not where in it. The same goes for the trails: they come as whole
files, and only those of the regions around the lines. The Worker has no binding to the storage of the maps, as a binding could also write there.
The index and all whole files are checked in the page, by our signature and their hash. A piece of a map can't be: the hash is for the whole
file. So a base map is as trustworthy as our own server, which is fine for looking at, and nothing of it goes into a drawing.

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
`CLOUDFLARE_ACCOUNT_ID`. New trails then shows each as taken, and as live once the published trails have a stretch from it.

A drawing that lines helped with says so, as a `field_report`. One from a public source alone says whose source it is, when it is from and which
terms let us use it, and nothing about hikers.

## Trying it out

```sh
pnpm install --ignore-scripts
pnpm try            # the whole site with invented data, on http://127.0.0.1:8790
pnpm try nothing    # nothing waits
pnpm try failing    # jobs fail, and keys aren't taken
pnpm try silent     # no service answers
pnpm try nokeys     # without the keys for Cloudflare and Apple
pnpm test
pnpm check          # what a deploy would do, without doing it
```

Lines, drawings, dates, issues, testers and totals are invented. No account is needed. Only the public trails and maps are real: they come from
data.trailgood.app, and the first start fetches about 16 MB into `../share/.maps/`.

It is the Worker as it would be deployed, with the settings of `wrangler.jsonc` and its lock. `try/try.js` stands where Access stands, and signs tokens with a key that it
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

**Apple's role.** Apple names "Account Holder, Admin, App Manager, Developer, or Marketing" for seeing [testers](https://developer.apple.com/help/app-store-connect/test-a-beta-version/view-tester-information/),
[the state and numbers of builds](https://developer.apple.com/help/app-store-connect/test-a-beta-version/view-builds-and-metrics/) and
[their feedback](https://developer.apple.com/help/app-store-connect/test-a-beta-version/view-tester-feedback/) (read on December 31, 2026). Of these, Marketing can do the least: it can't upload a build, as Developer can. This is from Apple's
pages and hasn't been tried with a key. If Apple refuses some of it, take Developer. A team key is for all apps of the account. Each token that the site makes of it is good for two minutes and for one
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
3. Deploy. Nobody gets in yet, as the secrets are missing:
   ```sh
   pnpm run packages && pnpm exec wrangler deploy
   ```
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
6. In the dashboard of the Worker, see that logs and traces are off and that it has no address besides `admin.trailgood.app`. Keep Web Analytics, Network Error Logging and Logpush for the zone off.
7. If you like, connect Cloudflare's totals and Apple:
   ```sh
   pnpm exec wrangler secret put CLOUDFLARE_ACCOUNT
   pnpm exec wrangler secret put CLOUDFLARE_ANALYTICS_TOKEN
   pnpm exec wrangler secret put APPLE_KEY_ID
   pnpm exec wrangler secret put APPLE_ISSUER
   pnpm exec wrangler secret put APPLE_KEY < AuthKey_XXXXXXXXXX.p8
   ```
   Then keep the `.p8` file somewhere safe, or delete it: Apple gives it out only once.

**Later deploys** are best done by hand too: `pnpm run packages && pnpm exec wrangler deploy`. Whoever can deploy this Worker can read the lines, so a token for that at GitHub is one more thing that could get
lost. The workflow can do it all the same, by hand and on `main` only. It needs a GitHub environment `admin` limited to `main`, with the
environment secrets `CLOUDFLARE_ADMIN_API_TOKEN` (may edit this Worker and its domain, and nothing else) and `CLOUDFLARE_ADMIN_ACCOUNT_ID`.

If the site ever has to go at once, `pnpm exec wrangler secret delete OWNER_EMAIL` shuts it for everyone.

## Adding a page

A line in `PAGES` of `answers.js` with what it may ask, one in `MENU` of `build.js`, a sign in `pages/signs/` and a script in `pages/`. What it shows comes from a route in `worker.js`.
Reviewing routes and photos belongs in the pages that are there for it. A page with anything that hikers sent never gets `github`.

The Worker stays small, as it may have only 10 ms for a request: it checks who asks, and passes on. Comparing lines, reading maps, checking signatures and counting trails all
happen in the browser.
