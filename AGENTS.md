# Working on TrailGood

- Run `swift test --package-path Packages/TrailKit` and the UI tests before finishing. See README.md.
- The app must work in airplane mode. Nothing may need a connection, and `NetworkBlock` must stay on.
- Never word a trail fact more strongly than the data does. A trail system's total is not the length of a hike, and "no
  closure listed" does not mean open.
- New screens and texts follow DESIGN.md.
- Hike data is fixed in the trailgood-data project, never here.
- Do not edit `Vendor/madegood`. Change MadeGood in its own repository, then move the pin.
- `HikeTracker` must give the same result for the same fixes: saved hikes are replayed through it.
