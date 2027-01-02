# The website (trailgood.app)

Plain HTML and CSS in `site/public/`: the front page, `/trails`, `/trail` for a shared link, `/privacy`, `/support`, `/photos` and a page for wrong addresses. There is no
build step, no cookie and no statistics, and nothing is loaded from another origin. Only the front page and `/trail` have scripts: three plain
modules of our own. Cloudflare serves it as an
assets-only Worker, **`trailgood-site`** (`site/wrangler.jsonc`): no code, bindings, routes or account ID.
`site/public/_headers` sets the headers, with a Content Security Policy that lets in only the site's own scripts, data, styles,
images and fonts.

## Working on it

```sh
scripts/check-site        # the rules above, and every link, image and font. Needs only Python
scripts/test-check-site   # breaks a copy in many ways, to see that the check notices
cd site && pnpm install --ignore-scripts && pnpm dev   # a local server, without a Cloudflare account
```

Opening the files directly doesn't work, as links and styles use paths such as `/privacy`.

- Looks and words follow [DESIGN.md](../DESIGN.md#website).
- **The privacy policy has to stay exactly true.** Change `privacy.html`, and its date, in the same pull request as
  anything in the app that is kept, shared or sent, and compare it with `App/Resources/PrivacyInfo.xcprivacy` and the
  privacy answers in App Store Connect. A feature that sends anything needs the policy first. `support.html` uses the
  names of buttons in the app, so it changes with them too.
- The top and bottom are the same on each page and are changed by hand on all seven.
- **`photos.html` has the rules for photos from hikers, and how anybody gets one taken down.** They have to fit what the app asks
  before the first photo (`SentPhotoWords.swift`), what the check refuses (`share/photos/form.js`) and the privacy policy. Who changes
  what hikers agree to also gives `HikerPhotos.asked` another number.
- **What nobody knows yet stands in capital letters in square brackets**, such as `[NAME OF THE AGENT]`. `scripts/check-site` fails while
  there is one on any page, so the site isn't deployed with it. The address of the agent for copyright has to be the same as
  in the [directory of the Copyright Office](https://www.copyright.gov/dmca-directory/).
- `<!--email_off-->` around the mail address keeps Cloudflare from replacing it with a script, which the security policy
  would block.

### The scripts and the trails

| File | What it does |
|---|---|
| `map.js` | The map of Michigan, the search, and the line about airplane mode |
| `walk.js` | The walk along the Penosha Trail |
| `trail.js` | The trail of a shared link |
| `data/trails.json`, `data/walk.json` | All trails with simplified lines, and that one trail with its heights |
| `michigan.svg`, `walk.svg` | The same as pictures, for before the scripts have run and for browsers without them |

**What someone looks for never leaves the browser.** So the pages always get the same files and searches in them by
itself. Never ask a server for one trail, region or word, and never put one in an address. `scripts/check-site` allows only
these scripts, each on its page, and lets them get only these two files. It refuses storage, cookies, the location,
other code and inline scripts by name. The words count in comments too,
so write those without them. That stops mistakes. What it can't see is stopped by the security policy, or has to be
seen in review.

The lines are as fine as they need to be when their trail fills the map: off by no more than a 150th of its size, and by no
more than about 24 m next to other trails. That makes most of the size of `trails.json`, about 480 KB on its way. Finer ones,
or one file per region, are not worth it: the second would tell the server where someone looks.

The data and both pictures are from edition 1798466811 of trailgood-data, December 28, 2026, which is also in the files. To
make them from a newer one:

```sh
scripts/make-site-trails.py Pack/Trails   # the folder that scripts/get-pack.sh fills, which has checked the signature
```

It also puts the day, the number of trails and the regions into `index.html`, and every name into `trails.html`: the plain list
for browsers without scripts and for whoever would rather read one. Names in it come from OpenStreetMap, so the script escapes
all of them. `scripts/test-check-site` sees to it that both pages fit `trails.json`. Look at the length and climb of the walk in
the text there, and at the walk itself: the steps are at fixed parts of the trail. Then make `og.png` again.

The site says of a trail only whether a source reports closures for it, or that one was listed on that day. What is closed
today is for the app. The data is under the ODbL, so its credits stay on the map, at the walk and at the bottom.

### Links to a trail

The app shares `https://trailgood.app/trail#high-country-pathway`. An iPhone with TrailGood opens it in the app, and everyone else
gets `trail.html`. The id of the trail stands after the `#`, as a browser never sends that part, so nobody learns who looks
at which trail. It has to stay so: never put it into a request, a path or a query, and never into the page either. `trail.js` looks for it in
`trails.json` and shows only what stands there. `scripts/check-site` lets it read that part once, and nothing else of the address.

- `trails.json` has the id only where it doesn't follow from the name, which saves 22 KB. `usual_id` in `make-site-trails.py` and
  `usual` in `trail.js` have to make the same of a name.
- The page has no canonical address and no `og:url`: Safari may share that one instead, without the trail.
- `.well-known/apple-app-site-association` tells iPhones which links are for the app: only `/trail` with at least one character after
  the `#` (`?*`, see [Apple's description](https://developer.apple.com/documentation/bundleresources/applinks/details-swift.dictionary/components-swift.dictionary)).
  `_headers` serves it as JSON, and it may never redirect. The app ID in it begins with the Apple team ID,
  which every iPhone has to see. `scripts/check-site` fails without one, and then the site isn't deployed.
- Apple keeps a copy of that file, and an iPhone looks for a new one only about once a week.

### Pictures

`favicon.ico` (16, 32 and 48 pixels) and `apple-touch-icon.png` (180) are made from `favicon.svg` and
`Design/logo/icon-light.svg`. `mark.svg` is the arrow of the same icon without its ground, for the header. `fold.svg` is the
fold in it. `og.png`, the picture for shared links, is a screenshot of [`Design/site/og.html`](../Design/site/og.html) at 1200
by 630 pixels.

### Screenshots

They are from the app itself in a simulator, in light and dark, with made-up places on real trails: 780 by 1696 pixels,
WebP, without metadata. The credit on the map stays visible. Take them again when a screen changes.

## Deploying

`.github/workflows/site.yml` checks the site in pull requests that touch it. On `main` it then deploys it, and asks for
`/`, `/trails`, `/trail`, `/privacy`, `/support`, `/photos` and the file for iPhones on the Worker's `workers.dev` address. It can also be started by hand, on `main` only.

It needs a GitHub environment `production`, limited to the branch `main`, with these as **environment secrets**, never
repository secrets:

| Name | Value |
|---|---|
| `CLOUDFLARE_PRODUCTION_API_TOKEN` | A token that can edit this one Worker and nothing else |
| `CLOUDFLARE_PRODUCTION_ACCOUNT_ID` | The Cloudflare account |

The domain `trailgood.app` is attached to the Worker by hand, in Cloudflare. The config has no routes, so a deploy leaves
it alone. In Cloudflare, keep Web Analytics off for the domain: the policy says that the only scripts
are our own and that there are no statistics. Keep Network Error Logging off too, which would have browsers and phones report to another address. Both also
go for `data.trailgood.app`, from where the app gets its files (README.md of trailgood-data, "The app's own server"). `www.trailgood.app`, `trailgood.com` and `trailgood.org` forward to it with a redirect rule in each zone. Their
DNS records point nowhere on purpose, as the rule answers first.
