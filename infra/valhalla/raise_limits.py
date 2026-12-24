#!/usr/bin/env python3
"""Raise Valhalla's exclude_polygons limits so real hazard zones are accepted.

The defaults (10 km total perimeter, 100 vertices) reject even one mandal-sized polygon.
Prints "changed" (restart Valhalla) or "unchanged".
"""

import json
import os
import sys
from pathlib import Path

# VALHALLA_CONFIG points straight at the file, for running inside the router's own container.
data_dir = Path(os.environ.get("DATA_DIR", Path.home() / "reliefroute-data"))
config = Path(os.environ.get("VALHALLA_CONFIG") or data_dir / "valhalla" / "valhalla.json")
if not config.exists():
    sys.exit(f"{config} not found; start the valhalla service once first")
data = json.loads(config.read_text())
limits = data["service_limits"]
wanted = {"max_exclude_polygons_length": 5_000_000, "max_exclude_polygons_vertices": 10_000}  # length in metres
if all(limits.get(name) == value for name, value in wanted.items()):
    print("unchanged")
else:
    limits.update(wanted)
    config.write_text(json.dumps(data, indent=2))
    print("changed")
