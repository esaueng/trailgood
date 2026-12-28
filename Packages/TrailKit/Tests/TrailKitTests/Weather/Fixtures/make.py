"""Cuts the fixtures out of real files, with the code of the data project: so the tests prove that both read the same.

In a checkout of trailgood-data, after `python -m trailgood.weather lay-out OUT`:
    python make.py OUT
"""

import base64
import gzip
import json
import math
import sys
from datetime import UTC, datetime
from pathlib import Path

import numpy as np
from trailgood import alerts, areas, forecast, grids, rain

HERE = Path(__file__).parent
# Hartwick Pines, the Porcupine Mountains, and a point off Sleeping Bear where two of the four values around it are missing.
PLACES = {"pines": (44.7432, -84.6655), "mountains": (46.7990, -89.7300), "shore": (44.8850, -86.1200)}


def cut_forecast(data: bytes) -> bytes:
    head, parts, tiles = grids.head(data), grids.Parts(), {}
    across = math.ceil(head["nx"] / head["tile"])
    for lat, lon in PLACES.values():
        x, y = (lon - head["west"]) / head["d_lon"], (lat - head["south"]) / head["d_lat"]
        tiles |= {(int(y) + j) // head["tile"] * across + (int(x) + i) // head["tile"]: None for i in (0, 1) for j in (0, 1)}
    new = [parts.add(grids.part(data, w)) if w and n in tiles else None for n, w in enumerate(head["tiles"])]
    return grids.pack(head | {"tiles": new}, parts)


def values(data: bytes) -> dict:
    head, fields = forecast.decode(data)
    found = {}
    for name, (lat, lon) in PLACES.items():
        x, y = (lon - head["west"]) / head["d_lon"], (lat - head["south"]) / head["d_lat"]
        i, j = int(x), int(y)
        u, v = x - i, y - j
        weights = np.array([[(1 - u) * (1 - v), u * (1 - v)], [(1 - u) * v, u * v]])
        window = {f: a[:, j : j + 2, i : i + 2] for f, a in fields.items()}
        here = ~np.isnan(window["temperature"][0])
        weights = np.where(here, weights, 0) / weights[here].sum()
        numbers = {f: np.nansum(a * weights, axis=(1, 2)).round(6).tolist() for f, a in window.items() if f not in ("kind", "fog")}
        most = np.unravel_index(weights.argmax(), weights.shape)
        found[name] = {"latitude": lat, "longitude": lon, "values": numbers, "fog": window["fog"][:, *most].tolist()}
    return {"run": head["run"], "fields": {f["name"]: [f["from"], f["to"]] for f in head["fields"]}, "places": found}


def main(folder: Path) -> None:
    index = json.loads(base64.b64decode(json.loads((folder / "weather-1.json").read_text())["payload"]))
    small = cut_forecast((folder / index["forecast"]["file"]["name"]).read_bytes())
    (HERE / "forecast.grid").write_bytes(small)
    picture = (folder / index["rain"]["file"]["name"]).read_bytes()
    (HERE / "rain.grid").write_bytes(picture)
    head, frames = rain.decode(picture)
    counts = [{"at": f["at"], "counts": {str(k): int(n) for k, n in zip(*np.unique(p, return_counts=True), strict=True)}} for f, p in zip(head["frames"], frames, strict=True)]
    (HERE / "expected.json").write_text(json.dumps(values(small) | {"rain": counts}, separators=(",", ":")) + "\n")
    answer = json.loads((Path(forecast.__file__).parent.parent / "tests/alerts.json").read_text())
    # All three at once, as if none had been over or cancelled yet.
    answer["features"] = [f for f in answer["features"] if f["properties"]["messageType"] != "Cancel"]
    found = alerts.collect(answer, areas.kept(), datetime(2026, 12, 24, 7, 30, tzinfo=UTC))
    (HERE / "alerts.json.gz").write_bytes(gzip.compress(json.dumps(found, ensure_ascii=False, separators=(",", ":")).encode(), 9, mtime=0))


if __name__ == "__main__":
    main(Path(sys.argv[1]))
