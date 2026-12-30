"""Cuts the squares around one place out of the maps for the watch, for the tests.

Usage: python3 -I cut.py <folder with the watch's maps> <longitude> <latitude>
Writes around.pmtiles next to this file: one square for each zoom, just as it is in the maps. They are made from
OpenStreetMap data, (c) OpenStreetMap contributors, Open Database License 1.0.
"""

import gzip
import math
import pathlib
import struct
import sys


def numbers(data):
    value = shift = 0
    for byte in data:
        value |= (byte & 127) << shift
        shift += 7
        if byte < 128:
            yield value
            value = shift = 0


def packed(values):
    out = bytearray()
    for value in values:
        while value > 127:
            out.append(value & 127 | 128)
            value >>= 7
        out.append(value)
    return bytes(out)


def number(zoom, x, y):
    result, side = (4**zoom - 1) // 3, (1 << zoom) // 2
    while side:
        right, down = int(x & side > 0), int(y & side > 0)
        result += side * side * (3 * right ^ down)
        if not down:
            if right:
                x, y = side - 1 - x, side - 1 - y
            x, y = y, x
        side //= 2
    return result


def tiles(path):
    data = path.read_bytes()
    root, length, _, _, _, _, start, _ = struct.unpack("<8Q", data[8:72])
    values = list(numbers(gzip.decompress(data[root : root + length])))
    count, values = values[0], values[1:]
    ids, runs, lengths, offsets = (values[i * count : (i + 1) * count] for i in range(4))
    found, now, place = {}, 0, 0
    for i in range(count):
        now += ids[i]
        place = offsets[i] - 1 if offsets[i] else place + lengths[i - 1]
        for step in range(runs[i]):
            found[now + step] = data[start + place : start + place + lengths[i]]
    return found


folder, longitude, latitude = pathlib.Path(sys.argv[1]), float(sys.argv[2]), float(sys.argv[3])
sine = math.sin(math.radians(latitude))
x, y = longitude / 360 + 0.5, 0.5 - math.log((1 + sine) / (1 - sine)) / (4 * math.pi)
cut = {}
wanted = [number(zoom, int(x * 2**zoom), int(y * 2**zoom)) for zoom in range(8, 14)]
for path in sorted(folder.glob("watch-*.pmtiles")):
    cut |= {id: tile for id, tile in tiles(path).items() if id in wanted}
ids = sorted(cut)
steps = [now - before for before, now in zip([0] + ids, ids)]
root = gzip.compress(packed([len(ids), *steps, *[1] * len(ids), *[len(cut[i]) for i in ids], 1, *[0] * (len(ids) - 1)]), mtime=0)
about = gzip.compress(b'{"attribution":"(c) OpenStreetMap contributors, Open Database License 1.0"}', mtime=0)
body = b"".join(cut[id] for id in ids)
places = [127, len(root), 127 + len(root), len(about), 127 + len(root) + len(about), 0, 127 + len(root) + len(about), len(body)]
head = b"PMTiles\x03" + struct.pack("<11Q", *places, len(ids), len(ids), len(ids)) + bytes([1, 2, 2, 1, 8, 13])
target = pathlib.Path(__file__).with_name("around.pmtiles")
target.write_bytes(head.ljust(127, b"\0") + root + about + body)
print(target.stat().st_size, [len(cut[id]) for id in ids])
