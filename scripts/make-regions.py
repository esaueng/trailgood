#!/usr/bin/env python3
"""Makes App/Resources/Regions/regions.geojson: the outlines of the regions whose maps can be downloaded, for the map in
Settings. A region is a list of counties, as trailgood-data has them, so the outlines are those of the counties, put
together. Neighbors keep one line between them.

    scripts/make-regions.py <checkout of trailgood-data>

Needs network access once: the outlines are the cartographic boundary files of the US Census Bureau, which are in the public
domain. Run it when trailgood-data changes its regions.
"""

import collections
import heapq
import io
import json
import math
import pathlib
import struct
import sys
import urllib.request
import zipfile

NAME = "cb_2023_us_county_500k"
SOURCE = f"https://www2.census.gov/geo/tiger/GENZ2023/shp/{NAME}.zip"
MICHIGAN = "26"
ROOT = pathlib.Path(__file__).resolve().parent.parent
OUT = ROOT / "App/Resources/Regions/regions.geojson"
# How far a line may be off, and the smallest island, in degrees north. On the map of the state 0.01 is less than a point.
OFF, LEAST = 0.004, 0.0004
# A degree east against a degree north, here.
EAST = math.cos(math.radians(44.5))


def counties(data):
    """The rings of each county of Michigan, by name."""
    files = zipfile.ZipFile(io.BytesIO(data))
    table, shapes = files.read(f"{NAME}.dbf"), files.read(f"{NAME}.shp")
    count, head, size = struct.unpack("<IHH", table[4:12])
    fields, at = {}, 1
    for i in range(32, head - 1, 32):
        name, length = table[i : i + 11].split(b"\0")[0].decode(), table[i + 16]
        fields[name], at = (at, length), at + length
    found, place = {}, 100
    for row in range(count):
        length = struct.unpack(">i", shapes[place + 4 : place + 8])[0] * 2
        shape, place = shapes[place + 8 : place + 8 + length], place + 8 + length

        def read(field):
            start = head + row * size + fields[field][0]
            return table[start : start + fields[field][1]].decode().strip()

        if read("STATEFP") != MICHIGAN:
            continue
        parts, points = struct.unpack("<ii", shape[36:44])
        starts = [*struct.unpack(f"<{parts}i", shape[44 : 44 + 4 * parts]), points]
        flat = struct.unpack(f"<{2 * points}d", shape[44 + 4 * parts :])
        all_points = [(round(x, 6), round(y, 6)) for x, y in zip(flat[::2], flat[1::2])]
        found[read("NAME").replace("St. ", "Saint ")] = [all_points[a:b] for a, b in zip(starts, starts[1:])]
    return found


def area(ring):
    return sum(a[0] * b[1] - b[0] * a[1] for a, b in zip(ring, ring[1:])) / 2 * EAST


def simple(line):
    """Without the points that are less than OFF from the line between those that stay (Douglas and Peucker)."""
    keep, todo = {0, len(line) - 1}, [(0, len(line) - 1)]
    while todo:
        a, b = todo.pop()
        far = max(((away(line[i], line[a], line[b]), i) for i in range(a + 1, b)), default=(0, 0))
        if far[0] > OFF:
            keep.add(far[1])
            todo += [(a, far[1]), (far[1], b)]
    return [line[i] for i in sorted(keep)]


def away(p, a, b):
    """From a point to the line between two others."""
    (px, ax, bx), (py, ay, by) = (q[0] * EAST for q in (p, a, b)), (q[1] for q in (p, a, b))
    dx, dy = bx - ax, by - ay
    along = max(0, min(1, ((px - ax) * dx + (py - ay) * dy) / (dx * dx + dy * dy))) if dx or dy else 0
    return math.hypot(px - ax - along * dx, py - ay - along * dy)


def inside(p, rings):
    odd = False
    for ring in rings:
        for (ax, ay), (bx, by) in zip(ring, ring[1:]):
            if (ay > p[1]) != (by > p[1]) and p[0] < (bx - ax) * (p[1] - ay) / (by - ay) + ax:
                odd = not odd
    return odd


def middle(rings):
    """The place that is the farthest from every edge, for the size or the tick: searched in ever smaller squares."""

    def depth(x, y):
        least = min(away((x, y), a, b) for ring in rings for a, b in zip(ring, ring[1:]))
        return least if inside((x, y), rings) else -least

    xs, ys = zip(*(p for ring in rings for p in ring))
    half = max(max(xs) - min(xs), max(ys) - min(ys)) / 12
    best, todo = (-math.inf, 0, 0), []

    def look(x, y, half):
        nonlocal best
        deep = depth(x, y)
        best = max(best, (deep, x, y))
        heapq.heappush(todo, (-(deep + half * math.sqrt(2)), x, y, half))

    for i in range(6):
        for j in range(6):
            look(min(xs) + half * (2 * i + 1), min(ys) + half * (2 * j + 1), half)
    while todo:
        most, x, y, half = heapq.heappop(todo)
        if -most - best[0] < 0.01:
            break
        for dx in (-half / 2, half / 2):
            for dy in (-half / 2, half / 2):
                look(x + dx, y + dy, half / 2)
    return [round(best[1], 3), round(best[2], 3)]


def main():
    regions = [json.loads(p.read_text()) for p in sorted(pathlib.Path(sys.argv[1], "regions").glob("*.json"))]
    with urllib.request.urlopen(SOURCE, timeout=60) as answer:
        outlines = counties(answer.read())
    # Every step from one point to the next, with the region on its side. Between two counties of one region both are left out.
    owner = {}
    for region in regions:
        west, south, east, north = region["bbox"]
        for county in region["counties"]:
            for ring in outlines[county]:
                x, y = (sum(p[i] for p in ring) / len(ring) for i in (0, 1))
                # Isle Royale is in Keweenaw County, and has a map of its own.
                if west <= x <= east and south <= y <= north:
                    for step in zip(ring, ring[1:]):
                        owner[step] = region["id"]
    owner = {(a, b): r for (a, b), r in owner.items() if owner.get((b, a)) != r}

    # A line goes from one place where more than two regions, or land and water, meet to the next.
    sides = collections.defaultdict(set)
    for (a, b), region in owner.items():
        pair = frozenset((region, owner.get((b, a))))
        sides[a].add((b, pair))
        sides[b].add((a, pair))
    ends = {p for p, next_to in sides.items() if len(next_to) != 2 or len({pair for _, pair in next_to}) != 1}
    after = collections.defaultdict(dict)
    for (a, b), region in owner.items():
        after[region].setdefault(a, []).append(b)

    made = {}

    def drawn(line):
        """The same points in both directions, so that neighbors fit."""
        if line[0] == line[-1]:
            half = len(line) // 2
            return simple(line[: half + 1]) + simple(line[half:])[1:]
        turned = line[::-1]
        first = min(tuple(line), tuple(turned))
        points = made.setdefault(first, simple(list(first)))
        return points if first == tuple(line) else points[::-1]

    features = []
    for region in regions:
        steps, rings = after[region["id"]], []
        while any(steps.values()):
            start = next((p for p in steps if steps[p] and p in ends), None) or next(p for p in steps if steps[p])
            ring, line = [], [start]
            while True:
                line.append(steps[line[-1]].pop())
                if line[-1] in ends or line[-1] == start:
                    ring += drawn(line)[1 if ring else 0 :]
                    line = [line[-1]]
                    if line[0] == start:
                        break
            if len(ring) > 3 and abs(area(ring)) >= LEAST:
                rings.append([(round(x, 3), round(y, 3)) for x, y in ring])
        # The Census has land clockwise, and what is cut out of it the other way.
        land = sorted((r for r in rings if area(r) < 0), key=area)
        holes = [r for r in rings if area(r) > 0]
        shapes = [[r[::-1]] + [h[::-1] for h in holes if inside(h[0], [r])] for r in land]
        features.append({
            "type": "Feature",
            "properties": {"id": region["id"], "at": middle(shapes[0])},
            "geometry": {"type": "MultiPolygon", "coordinates": shapes},
        })
    OUT.parent.mkdir(parents=True, exist_ok=True)
    text = json.dumps({"type": "FeatureCollection", "features": features}, separators=(",", ":"))
    OUT.write_text(text + "\n")
    print(f"{len(features)} regions, {sum(len(f['geometry']['coordinates']) for f in features)} areas, {len(text) // 1000} kB")


main()
