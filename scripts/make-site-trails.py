#!/usr/bin/env python3
"""Makes what the website shows of the trails, from one edition of trailgood-data:

- site/public/data/trails.json: every trail of the catalog with a simplified line, for the map and the search on the
  front page and the page of a shared trail. They load all of it, whatever someone looks for, so nobody learns what that was.
- site/public/data/walk.json: one trail with its heights, for the walk on the front page.
- site/public/michigan.svg and walk.svg: the same two as pictures, for browsers without scripts and until they have run.
- site/public/trails.html: the names of all trails by region and place, for browsers without scripts and for everyone who
  would rather read a list.
- The regions, the number of trails and the day in site/public/index.html, between the comments with those names.

    scripts/make-site-trails.py <folder with an edition>

The folder is Pack/Trails after scripts/get-pack.sh, or what `python -m trailgood.appfiles bundle <folder>` of
trailgood-data makes. Both have checked the signature. This checks again that each file is the one that the index names.
Needs only Python. The same edition gives the same files. The words follow Shared/Sources/Text.swift and
Packages/TrailKit/Sources/TrailKit/Walk.swift.
"""
from __future__ import annotations

import base64
from datetime import datetime
import gzip
import hashlib
from html import escape
import json
import math
from pathlib import Path
import re
import sys
import unicodedata
from zoneinfo import ZoneInfo

ROOT = Path(__file__).resolve().parents[1]
PUBLIC = ROOT / "site/public"
OUTLINES = ROOT / "App/Resources/Regions/regions.geojson"
WALK = "penosha-trail"
# The map is in Web Mercator, in steps of about 6 m on the ground, from this corner in the northwest.
WEST, NORTH = -90.5, 48.4
STEPS = 13000  # for each degree east
# How far a line may be off: this part of the size of its trail, as the map goes so close that a trail fills it. In steps
# no less than the GPS is off, and no more than looks right next to a short trail.
PART_OFF, LEAST_OFF, MOST_OFF = 1 / 150, 0.4, 4.0
# One step of the picture is this many of the map.
PICTURE = 40
# How the walk is looked at, as in site/public/walk.js: turned and tilted, in radians, and its heights this many times as tall.
TURN, TILT, TALL = 0.5, 0.62, 8
MILE = 1609.344


def mercator(lon: float, lat: float) -> tuple[float, float]:
    def down(degrees):
        return -math.degrees(math.log(math.tan(math.pi / 4 + math.radians(degrees) / 2)))

    return (lon - WEST) * STEPS, (down(lat) - down(NORTH)) * STEPS


def numbers(text: str) -> list[int]:
    """The whole numbers of a text in the Encoded Polyline Algorithm Format."""
    out, value, shift = [], 0, 0
    for character in text:
        code = ord(character) - 63
        value |= (code & 31) << shift
        shift += 5
        if code < 32:
            out.append(~(value >> 1) if value & 1 else value >> 1)
            value = shift = 0
    return out


def written(values) -> str:
    out = []
    for value in values:
        value = ~(value << 1) if value < 0 else value << 1
        while value >= 32:
            out.append(chr((32 | value & 31) + 63))
            value >>= 5
        out.append(chr(value + 63))
    return "".join(out)


def away(p, a, b) -> float:
    (px, py), (ax, ay), (bx, by) = p, a, b
    dx, dy = bx - ax, by - ay
    size = dx * dx + dy * dy
    t = max(0.0, min(1.0, ((px - ax) * dx + (py - ay) * dy) / size)) if size else 0.0
    return math.hypot(px - ax - t * dx, py - ay - t * dy)


def simple(line: list, off: float) -> list:
    """Without the points that are less than `off` from the line between those that stay (Douglas and Peucker)."""
    keep, todo = {0, len(line) - 1}, [(0, len(line) - 1)]
    while todo:
        a, b = todo.pop()
        far = max(((away(line[i], line[a], line[b]), i) for i in range(a + 1, b)), default=(0, 0))
        if far[0] > off:
            keep.add(far[1])
            todo += [(a, far[1]), (far[1], b)]
    return [line[i] for i in sorted(keep)]


def joined(lines: list[list]) -> list[list]:
    """The same lines, with those that go on from one another made into one."""
    ends: dict = {}
    for i, line in enumerate(lines):
        ends.setdefault(line[0], []).append(i)
        ends.setdefault(line[-1], []).append(i)
    left, out = set(range(len(lines))), []
    for i in range(len(lines)):
        if i not in left:
            continue
        left.discard(i)
        line = list(lines[i])
        for _ in range(2):
            while more := [j for j in ends[line[-1]] if j in left]:
                j = more[0]
                left.discard(j)
                line += (lines[j] if lines[j][0] == line[-1] else lines[j][::-1])[1:]
            line.reverse()
        out.append(line)
    return out


def extent(line: list) -> float:
    xs, ys = [x for x, _ in line], [y for _, y in line]
    return max(max(xs) - min(xs), max(ys) - min(ys))


def rounded(line: list, step: float = 1) -> list[tuple[int, int]]:
    out: list = []
    for x, y in line:
        point = (round(x / step), round(y / step))
        if not out or out[-1] != point:
            out.append(point)
    return out


def packed(lines: list[list[tuple[int, int]]]) -> str:
    """Each line as its differences, x before y. Every line starts from where the one before it started."""
    out, start = [], (0, 0)
    for line in lines:
        values, (x, y) = [], start
        for a, b in line:
            values += [a - x, b - y]
            x, y = a, b
        out.append(written(values))
        start = line[0]
    return " ".join(out)


def path(lines: list[list[tuple[int, int]]], close: str = "") -> str:
    out = []
    for line in lines:
        (x, y), rest = line[0], []
        for a, b in line[1:]:
            rest.append(f"{a - x} {b - y}")
            x, y = a, b
        # A line without a length is still a dot, as its ends are round.
        out.append(f"M{line[0][0]} {line[0][1]}l{' '.join(rest or ['0 0'])}{close}")
    return "".join(out).replace(" -", "-")


def duration(hours: float) -> str:
    if hours < 0.875:
        return f"{max(5, math.floor(hours * 12 + 0.5) * 5)} min"
    quarters = math.floor(hours * 4 + 0.5)
    number = f"{quarters // 4 or ''}{['', '¼', '½', '¾'][quarters % 4]}"
    return f"{number} hour{'s' if quarters > 4 else ''}"


def length(hike: dict, status: str) -> str:
    """How long it is. The total of a trail system never reads as the length of a hike."""
    miles, climb, kind = hike["walk_miles"], hike["climb_ft"], None
    if status in ("no_closure_listed", "unknown"):
        if hike["shape"] in ("loop", "lollipop"):
            kind = "loop"
        elif hike["shape"] == "near_loop":
            kind = "almost a loop"
        elif hike["shape"] == "one_way" and miles is not None:
            back = hike["climb_back_ft"]
            miles, kind = 2 * miles, "there and back"
            climb = None if climb is None else climb + (climb if back is None else back)
        elif hike["shape"] == "network":
            miles, kind = hike["circuit_miles"], "around"
            if miles is not None and miles < 0.25 * hike["trail_miles"]:
                miles = None
    if kind and miles is not None and miles <= 20:
        ground = " on level ground" if climb is None else ""
        up = "" if climb is None else ", hardly any climb" if climb < 30 else f", {round(climb / 10) * 10:,} ft up"
        return f"About {duration(miles / 2 + (climb or 0) / 2000)}{ground}, {miles:.1f} mi {kind}{up}"
    if hike["shape"] == "one_way":
        return f"{hike['trail_miles'] if hike['walk_miles'] is None else hike['walk_miles']:.1f} mi one way"
    return f"All trails here, {hike['trail_miles']:.1f} mi"


def edition(folder: Path) -> tuple[dict, dict]:
    body = json.loads(base64.b64decode(json.loads((folder / "index-1.json").read_text())["payload"]))
    files = {name: body[name] for name in ("catalog", "closures")}
    files |= {region["id"]: region["trails"] for region in body["regions"]}

    def read(what: str) -> dict:
        data = (folder / files[what]["name"]).read_bytes()
        if hashlib.sha256(data).hexdigest() != files[what]["sha256"]:
            raise SystemExit(f"{files[what]['name']} is damaged")
        return json.loads(gzip.decompress(data))

    return body, {"catalog": read("catalog")["hikes"], "closures": read("closures")["hikes"], "read": read}


def usual_id(name: str) -> str:
    """The id that most trails with this name have, as `usual` in site/public/trail.js makes it."""
    plain = re.sub("[\u0300-\u036f'’.]", "", unicodedata.normalize("NFD", name)).lower()
    return re.sub("[^a-z0-9]+", "-", plain).strip("-")


def outlines() -> dict[str, list]:
    out = {}
    for feature in json.loads(OUTLINES.read_text())["features"]:
        rings = [polygon[0] for polygon in feature["geometry"]["coordinates"]]
        out[feature["properties"]["id"]] = [rounded([mercator(*p) for p in ring], PICTURE) for ring in rings]
    return {name: [ring for ring in rings if len(ring) > 3] for name, rings in out.items()}


def trails(body: dict, data: dict, day: str) -> tuple[dict, str]:
    regions = {region["id"]: i for i, region in enumerate(body["regions"])}
    shapes, places, rows, drawn = outlines(), {}, [], []
    # The catalog has lines too, but only for a look from far away.
    whole = {f["properties"]["id"]: f["geometry"]["coordinates"] for region in regions for f in data["read"](region)["features"]}
    for hike in sorted(data["catalog"], key=lambda hike: (hike["name"].casefold(), hike["id"])):
        lines = joined([[mercator(*p) for p in line] for line in whole[hike["id"]]])
        xs, ys = [x for line in lines for x, _ in line], [y for line in lines for _, y in line]
        size = max(max(xs) - min(xs), max(ys) - min(ys))
        off = max(LEAST_OFF, min(MOST_OFF, size * PART_OFF))
        # The numbers of a line count halves, quarters and so on of a step, just fine enough for how far it may be off.
        finer = -math.floor(math.log2(off / 1.4))
        fine = [line for line in (rounded(simple(line, off), 2**-finer) for line in lines) if len(line) > 1]
        # Stubs that would only be a speck beside the rest.
        fine = [line for line in fine if extent(line) > 1.5 * off * 2**finer] or fine
        drawn += [rounded(simple(line, PICTURE * 1.1), PICTURE) for line in lines if len(line) > 1]
        access = data["closures"].get(hike["id"], {"access": {"status": "unknown"}})["access"]
        # 0: no source reports closures. 1: the agency does, and listed none that day. 2: one was listed.
        known = {"unknown": 0, "no_closure_listed": 1}.get(access["status"], 2)
        place = places.setdefault(hike["place"], len(places))
        rows.append([hike["name"], place, regions[hike["region"]], known, length(hike, access["status"]), finer, packed(fine)])
        # Only an id that doesn't follow from the name, as all of them would make the file 6% larger.
        rows[-1].append("" if hike["id"] == usual_id(hike["name"]) else hike["id"])
    site = {
        "edition": body["edition"],
        "day": day,
        "steps": PICTURE,
        "north": NORTH,
        "degree": STEPS,
        "regions": [
            [r["name"], r["hikes"], round((r["basemap"]["bytes"] + r["terrain"]["bytes"]) / 1e6), packed(shapes[r["id"]])]
            for r in body["regions"]
        ],
        "places": list(places),
        "trails": rows,
    }
    # Many small bits lie on top of each other at this size.
    seen, rest = set(), []
    for line in sorted(drawn, key=extent, reverse=True):
        if not seen.issuperset(line):
            rest.append(line)
        seen.update(line)
    rings = [ring for rings in shapes.values() for ring in rings]
    width = max(x for ring in rings for x, _ in ring) + 24
    height = max(y for ring in rings for _, y in ring) + 24
    picture = (
        f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {width} {height}" fill="none" stroke-linejoin="round" '
        f'stroke-linecap="round"><path fill="#0f5a62" stroke="#2b7f86" stroke-width="2" d="{path(rings, "z")}"/>'
        f'<path stroke="#ffdcae" stroke-width="3.4" d="{path(rest)}"/></svg>\n'
    )
    site["size"] = [width, height]
    return site, picture


def walk(body: dict, data: dict, day: str) -> dict:
    hike = next(hike for hike in data["catalog"] if hike["id"] == WALK)
    region = data["read"](hike["region"])
    feature = next(f for f in region["features"] if f["properties"]["id"] == WALK)
    lines = feature["geometry"]["coordinates"]
    middle = [sum(p[i] for line in lines for p in line) / sum(map(len, lines)) for i in (0, 1)]
    east = 111320 * math.cos(math.radians(middle[1]))
    parts = []
    for line, text in zip(lines, region["heights"][WALK].split(" "), strict=True):
        flat = [((lon - middle[0]) * east, (lat - middle[1]) * 111132) for lon, lat in line]
        heights, height = [], 0
        for step in numbers(text):
            height += step
            heights.append(height / 2)
        along, far = [0.0], 0.0
        for a, b in zip(flat, flat[1:]):
            far += math.dist(a, b)
            along.append(far)

        def at(d):
            place = d / far * (len(heights) - 1) if far else 0
            low = min(int(place), len(heights) - 2)
            return heights[low] + (heights[low + 1] - heights[low]) * (place - low)

        parts.append([(*point, at(d)) for point, d in zip(flat, along)])
    line = in_order(parts)
    # Even steps, about 25 m each.
    along = [0.0]
    for a, b in zip(line, line[1:]):
        along.append(along[-1] + math.dist(a[:2], b[:2]))
    count, even, i = round(along[-1] / 25), [], 0
    for n in range(count + 1):
        d = along[-1] * n / count
        while i < len(line) - 2 and along[i + 1] < d:
            i += 1
        t = (d - along[i]) / (along[i + 1] - along[i] or 1)
        even.append([a + (b - a) * t for a, b in zip(line[i], line[i + 1])])
    status = data["closures"][WALK]["access"]["status"]
    return {
        "edition": body["edition"],
        "day": day,
        "name": hike["name"],
        "place": hike["place"],
        "length": length(hike, status),
        "miles": round(along[-1] / MILE, 2),
        # Meters east and north of its middle, and above the sea.
        "line": [[round(x), round(y), round(z, 1)] for x, y, z in even],
    }


def mixed(a: str, b: str, t: float) -> str:
    pairs = [(int(a[i : i + 2], 16), int(b[i : i + 2], 16)) for i in (1, 3, 5)]
    return "#" + "".join(f"{round(x + (y - x) * t):02x}" for x, y in pairs)


def ribbon(line: list) -> str:
    """The trail as a folded ribbon, as site/public/walk.js draws it before the first step."""
    base = min(z for _, _, z in line) - 12
    turned = []
    for x, y, z in line:
        across = x * math.cos(TURN) - y * math.sin(TURN)
        deep = x * math.sin(TURN) + y * math.cos(TURN)
        turned.append((across, deep, -deep * math.sin(TILT) - (z - base) * TALL * math.cos(TILT), -deep * math.sin(TILT)))
    faces = []
    for a, b in zip(turned, turned[1:]):
        run, rise = b[0] - a[0], b[1] - a[1]
        front = abs(run) / (math.hypot(run, rise) or 1)
        color = mixed("#e3a96b", "#ffe3bd", front) if run < 0 else mixed("#0c5a61", "#35a6a7", front)
        shape = f"M{a[0]:.0f} {a[2]:.0f}L{b[0]:.0f} {b[2]:.0f}V{b[3]:.0f}L{a[0]:.0f} {a[3]:.0f}Z"
        faces.append((-(a[1] + b[1]), f'<path fill="{color}" stroke="{color}" d="{shape}"/>'))
    xs, ys = [x for x, *_ in turned], [y for *_, top, low in turned for y in (top, low)]
    box = f"{min(xs) - 40:.0f} {min(ys) - 40:.0f} {max(xs) - min(xs) + 80:.0f} {max(ys) - min(ys) + 80:.0f}"
    drawn = "".join(face for _, face in sorted(faces, key=lambda face: face[0]))
    return f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="{box}" stroke-width="3" stroke-linejoin="round">{drawn}</svg>\n'


def in_order(parts: list[list]) -> list:
    """One walk over all of it: from the end of the stem, once around the loop, and back."""

    def close(a, b):
        return math.dist(a[:2], b[:2]) < 3

    ends = [end for part in parts for end in (part[0], part[-1])]
    alone = [end for end in ends if sum(close(end, other) for other in ends) == 1]
    if len(alone) != 1:
        raise SystemExit(f"{WALK} is not a loop with one stem any more: pick another trail, or change this")
    line, left, stem = [alone[0]], list(parts), None
    while left:
        here = [part for part in left if close(part[0], line[-1]) or close(part[-1], line[-1])]
        if not here:
            raise SystemExit(f"{WALK} doesn't hang together")
        if len(here) > 1 and stem is None:
            stem = list(line)
        part = here[0]
        left.remove(part)
        line += (part if close(part[0], line[-1]) else part[::-1])[1:]
    return line + (stem or [])[::-1][1:]


def between(page: str, name: str, text: str) -> str:
    """The page with this text wherever it has <!-- name --> and <!-- /name -->."""
    page, count = re.subn(rf"(<!-- {name} -->).*?(<!-- /{name} -->)", lambda m: m[1] + text + m[2], page, flags=re.S)
    if not count:
        raise SystemExit(f"The page has no place for the {name}")
    return page


# Names come from OpenStreetMap, where anyone can write anything: escape every text that goes into a page.


def region_rows(site: dict) -> str:
    rows = "".join(
        f"\n            <li><span>{escape(name)}</span> <span>{count} trails</span> <span>{size} MB</span></li>"
        for name, count, size, _ in sorted(site["regions"])
    )
    return f"{rows}\n            "


def front_page(page: str, site: dict) -> str:
    page = between(page, "regions", region_rows(site))
    # A long trail is there once for each of its regions, with a name of its own.
    page = between(page, "count", f"{(len(site['trails']) - 50) // 1000 * 1000:,}")
    return between(page, "day", escape(site["day"]))


def list_page(page: str, site: dict) -> str:
    """trails.html with every trail under its region and place."""
    regions: dict[int, dict[str, list[str]]] = {i: {} for i in range(len(site["regions"]))}
    for name, place, region, *_ in site["trails"]:
        regions[region].setdefault(site["places"][place], []).append(name)
    jump, parts = [], []
    for i, places in sorted(regions.items(), key=lambda item: site["regions"][item[0]][0]):
        name, count = site["regions"][i][:2]
        anchor = re.sub(r"[^a-z0-9]+", "-", name.lower()).strip("-")
        jump.append(f'\n            <li><a href="#{anchor}">{escape(name)}</a></li>')
        parts.append(
            f'<h2 id="{anchor}">{escape(name)}</h2>\n<p>{count} trails. <a href="#regions">All regions</a></p>\n<div class="places">\n'
        )
        for place, names in sorted(places.items(), key=lambda item: item[0].casefold()):
            items = "".join(f"<li>{escape(trail)}</li>" for trail in names)
            parts.append(f"<h3>{escape(place)}</h3><ul>{items}</ul>\n")
        parts.append("</div>\n")
    page = between(page, "jump", "".join(jump) + "\n          ")
    page = between(page, "all", "\n" + "".join(parts))
    return between(page, "day", escape(site["day"]))


def main() -> None:
    if len(sys.argv) != 2:
        raise SystemExit(__doc__)
    body, data = edition(Path(sys.argv[1]))
    # The day in Michigan.
    day = datetime.fromtimestamp(body["edition"], ZoneInfo("America/Detroit")).strftime("%B %-d, %Y")
    site, picture = trails(body, data, day)
    (PUBLIC / "data").mkdir(exist_ok=True)

    def save(name: str, text: str) -> None:
        (PUBLIC / name).write_text(text, encoding="utf-8")
        print(f"{name}: {len(text.encode()) / 1000:.0f} KB, {len(gzip.compress(text.encode())) / 1000:.0f} KB gzipped")

    save("data/trails.json", json.dumps(site, ensure_ascii=False, separators=(",", ":")) + "\n")
    way = walk(body, data, day)
    save("data/walk.json", json.dumps(way, ensure_ascii=False, separators=(",", ":")) + "\n")
    save("walk.svg", ribbon(way["line"]))
    save("michigan.svg", picture)
    for name, made in (("index.html", front_page), ("trails.html", list_page)):
        save(name, made((PUBLIC / name).read_text(encoding="utf-8"), site))
    print(f"{len(site['trails'])} trails, edition {body['edition']}, {day}")


if __name__ == "__main__":
    main()
