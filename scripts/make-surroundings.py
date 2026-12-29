#!/usr/bin/env python3
"""Makes App/Resources/MapAssets/surroundings.pmtiles: the land, water, roads and towns around the coarse map of the state,
so that the map goes on where Michigan ends. It has only the tiles that Pack/Trails/overview-*.pmtiles lacks, and the app
joins the two (`TileArchive.join`).

    pip install pmtiles && scripts/make-surroundings.py

Needs network access, and the trails from scripts/get-pack.sh. Run it when the coarse map covers another area or shows other
things. SOURCE is the same day of the map as the overview, so that lines meet at its edge.
"""

import glob
import gzip
import pathlib
import urllib.request

from pmtiles.reader import MmapSource, Reader, all_tiles
from pmtiles.tile import Compression, TileType, zxy_to_tileid
from pmtiles.writer import Writer

SOURCE = "https://build.protomaps.com/20261228.pmtiles"
ROOT = pathlib.Path(__file__).resolve().parent.parent
OUT = ROOT / "App/Resources/MapAssets/surroundings.pmtiles"
# The tiles to look at in each zoom, from west to east and from north to south. More than a phone or its largest sibling
# shows when all of Michigan is on it.
AREA = {
    4: (2, 5, 3, 6), 5: (6, 9, 9, 13), 6: (14, 18, 21, 24), 7: (30, 35, 43, 48), 8: (62, 70, 87, 96), 9: (126, 139, 176, 191),
}
# From this zoom on only the tiles right next to the state: farther away nobody gets so close.
RING = 7
# From this zoom on there are roads.
ROADS = 6
# What is smaller than this is left out, in square units of a tile, 4,096 across.
LEAST = {"landuse": 40000, "water": 4000, "landcover": 700}
LEAST_WOODS = {8: 12000, 9: 2500}
# What the style of the map uses.
PROPERTIES = {"kind", "name", "name:en", "population"}
POLYGON = 3
KINDS = {
    "landcover": ("forest",), "landuse": ("wood", "forest"), "places": ("locality",),
    "roads": ("highway", "major_road", "medium_road"),
}


def is_wanted(layer, kind, shape, properties):
    if layer == "water":
        return shape == POLYGON or ("name" in properties and kind in ("lake", "water", "ocean", "bay"))
    return kind in KINDS.get(layer, ())


# Vector tiles are protocol buffers: https://github.com/mapbox/vector-tile-spec/tree/master/2.1


def number(data, i):
    value = shift = 0
    while True:
        byte = data[i]
        i += 1
        value |= (byte & 127) << shift
        shift += 7
        if byte < 128:
            return value, i


def numbers(data):
    i, values = 0, []
    while i < len(data):
        value, i = number(data, i)
        values.append(value)
    return values


def fields(data):
    """Each field with its number, its type and what is in it."""
    i = 0
    while i < len(data):
        key, i = number(data, i)
        kind = key & 7
        if kind == 0:
            value, i = number(data, i)
        else:
            length, i = number(data, i) if kind == 2 else ({5: 4, 1: 8}[kind], i)
            value = data[i : i + length]
            i += length
        yield key >> 3, kind, value


def packed(value):
    out = bytearray()
    while value > 127:
        out.append(value & 127 | 128)
        value >>= 7
    out.append(value)
    return bytes(out)


def field(index, kind, value):
    if kind == 0:
        body = packed(value)
    else:
        body = packed(len(value)) + value if kind == 2 else value
    return packed(index << 3 | kind) + body


def signed(value):
    return (value >> 1) ^ -(value & 1)


def unsigned(value):
    return value << 1 if value >= 0 else (-value << 1) - 1


def larger(shape, least):
    """The commands of a polygon without the rings that are smaller than `least`, and without their holes."""
    i = x = y = 0
    rings = []
    while i < len(shape):
        command, count = shape[i] & 7, shape[i] >> 3
        i += 1
        if command == 7:
            continue
        for _ in range(count):
            x, y = x + signed(shape[i]), y + signed(shape[i + 1])
            i += 2
            if command == 1:
                rings.append([(x, y)])
            else:
                rings[-1].append((x, y))
    out, last, is_in = [], (0, 0), False
    for ring in rings:
        area = sum(a[0] * b[1] - b[0] * a[1] for a, b in zip([ring[-1], *ring], ring)) / 2
        if area > 0:
            is_in = area >= least
        elif not is_in:
            continue
        if abs(area) < least:
            continue
        out += [9, unsigned(ring[0][0] - last[0]), unsigned(ring[0][1] - last[1]), (len(ring) - 1) << 3 | 2]
        last = ring[0]
        for point in ring[1:]:
            out += [unsigned(point[0] - last[0]), unsigned(point[1] - last[1])]
            last = point
        out.append(15)
    return out


def thin_layer(data, zoom, least):
    name, keys, values, features, rest = None, [], [], [], b""
    for index, kind, value in fields(data):
        if index == 1:
            name = value.decode()
        elif index == 2:
            features.append(value)
        elif index == 3:
            keys.append(value.decode())
        elif index == 4:
            values.append(value)
        else:
            rest += field(index, kind, value)
    if name == "roads" and zoom < ROADS:
        return b""
    new_keys, new_values, body = {}, {}, b""
    for feature in features:
        tags, shape, commands, other = [], 0, b"", b""
        for index, kind, value in fields(feature):
            if index == 2:
                tags = numbers(value)
                continue
            if index == 3:
                shape = value
            if index == 4:
                commands = value
            # Nobody asks for its id.
            if index != 1:
                other += field(index, kind, value)
        properties = {keys[a]: values[b] for a, b in zip(tags[::2], tags[1::2])}
        kind = next((v.decode() for i, _, v in fields(properties.get("kind", b"")) if i == 1), "")
        if not is_wanted(name, kind, shape, properties):
            continue
        if shape == POLYGON and least.get(name):
            commands = larger(numbers(commands), least[name])
            if not commands:
                continue
            other = field(3, 0, POLYGON) + field(4, 2, b"".join(map(packed, commands)))
        new_tags = []
        for key, value in properties.items():
            if key in PROPERTIES:
                new_tags += [new_keys.setdefault(key, len(new_keys)), new_values.setdefault(value, len(new_values))]
        body += field(2, 2, field(2, 2, b"".join(map(packed, new_tags))) + other)
    if not body:
        return b""
    body += b"".join(field(3, 2, key.encode()) for key in new_keys) + b"".join(field(4, 2, v) for v in new_values)
    return field(3, 2, field(1, 2, name.encode()) + body + rest)


def thin(tile, zoom):
    least = {**LEAST, "landuse": LEAST_WOODS.get(zoom, LEAST["landuse"])}
    return b"".join(thin_layer(value, zoom, least) for index, _, value in fields(tile) if index == 3)


def read(offset, length):
    request = urllib.request.Request(
        SOURCE, headers={"Range": f"bytes={offset}-{offset + length - 1}", "User-Agent": "pmtiles"}
    )
    return urllib.request.urlopen(request).read()


def main():
    [overview] = glob.glob(str(ROOT / "Pack/Trails/overview-*.pmtiles"))
    with open(overview, "rb") as file:
        inside = {place for place, _ in all_tiles(MmapSource(file))}
    source, tiles = Reader(read), []
    for zoom, (west, east, north, south) in AREA.items():
        for x in range(west, east + 1):
            for y in range(north, south + 1):
                is_next = any((zoom, x + i, y + j) in inside for i in (-1, 0, 1) for j in (-1, 0, 1))
                if (zoom, x, y) in inside or (zoom >= RING and not is_next):
                    continue
                tile = source.get(zoom, x, y)
                if tile:
                    small = gzip.compress(thin(gzip.decompress(tile), zoom), 9, mtime=0)
                    tiles.append((zxy_to_tileid(zoom, x, y), small))
        print(f"zoom {zoom}: {len(tiles)} tiles so far")
    with open(OUT, "wb") as file:
        writer = Writer(file)
        for place, tile in sorted(tiles):
            writer.write_tile(place, tile)
        writer.finalize(
            {
                "tile_type": TileType.MVT, "tile_compression": Compression.GZIP,
                "min_zoom": min(AREA), "max_zoom": max(AREA),
                "min_lon_e7": -1125000000, "min_lat_e7": 219000000, "max_lon_e7": -450000000, "max_lat_e7": 660000000,
                "center_zoom": 5, "center_lon_e7": -860000000, "center_lat_e7": 450000000,
            },
            {"attribution": "© OpenStreetMap contributors", "vector_layers": []},
        )
    print(f"{OUT.stat().st_size:,} bytes")


if __name__ == "__main__":
    main()
