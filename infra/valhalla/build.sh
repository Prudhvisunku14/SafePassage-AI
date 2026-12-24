#!/usr/bin/env bash
# Build the Valhalla routing graph for the demo region (Andhra Pradesh) from the official
# Geofabrik OSM extract. Re-runnable; skips steps whose outputs exist and are still valid.
#   DATA_DIR      where extracts and tiles live (default ~/reliefroute-data)
#   REGION_BBOX   osmium bbox min_lon,min_lat,max_lon,max_lat for the clip (default: Andhra Pradesh + margin)
#   REFRESH_MAP   1 to download today's map instead of keeping the cached one
set -euo pipefail

DATA_DIR="${DATA_DIR:-$HOME/reliefroute-data}"
REGION_BBOX="${REGION_BBOX:-76.6,12.5,84.9,20.1}"
SOURCE_URL="https://download.geofabrik.de/asia/india/southern-zone-latest.osm.pbf"
mkdir -p "$DATA_DIR/valhalla"
cd "$DATA_DIR"

# Geofabrik replaces "latest" every day, so a cached file is checked against the checksum saved when it was
# downloaded, never against today's.
PBF=southern-zone-latest.osm.pbf
CLIP=valhalla/andhra-pradesh.osm.pbf
md5_of() { md5 -q "$1" 2>/dev/null || md5sum "$1" | awk '{print $1}'; }

# A cache from before the checksum was saved: it was verified when the clip was made from it.
if [ -f "$PBF" ] && [ ! -f "$PBF.md5" ] && [ -f "$CLIP" ]; then md5_of "$PBF" > "$PBF.md5"; fi

if [ "${REFRESH_MAP:-0}" != "1" ] && [ -f "$PBF" ] && [ -f "$PBF.md5" ] && [ "$(md5_of "$PBF")" = "$(cat "$PBF.md5")" ]; then
  echo "using the cached map download (checksum verified)"
else
  # Resolve the redirect once, so the file and its checksum are the same day's.
  url="$(curl -fsSIL --retry 3 -o /dev/null -w '%{url_effective}' "$SOURCE_URL")"
  echo "downloading $url (about 560 MB)"
  # -C - resumes an interrupted download of the same day's file; another day's partial file is discarded.
  [ "$(cat "$PBF.part.url" 2>/dev/null || true)" = "$url" ] || rm -f "$PBF.part"
  echo "$url" > "$PBF.part.url"
  curl -fL --retry 5 --retry-delay 5 -C - -o "$PBF.part" "$url"
  expected="$(curl -fsSL --retry 3 "$url.md5" | awk '{print $1}')"
  actual="$(md5_of "$PBF.part")"
  if [ "$expected" != "$actual" ]; then
    rm -f "$PBF.part"
    echo "checksum mismatch: $expected != $actual (the partial file was removed; run again)" >&2
    exit 1
  fi
  mv "$PBF.part" "$PBF"
  echo "$actual" > "$PBF.md5"
  rm -f "$PBF.part.url" "$CLIP"
fi

# The clip is redone when the source or the region changes. Written aside first, so an interrupted run leaves none.
stamp="$(cat "$PBF.md5") $REGION_BBOX"
if [ ! -f "$CLIP" ] || [ "$(cat "$CLIP.stamp" 2>/dev/null || echo "$stamp")" != "$stamp" ]; then
  osmium extract --overwrite --bbox "$REGION_BBOX" --strategy complete_ways -o valhalla/clip.part.osm.pbf "$PBF"
  mv valhalla/clip.part.osm.pbf "$CLIP"
fi
echo "$stamp" > "$CLIP.stamp"
echo "extract ready: $DATA_DIR/valhalla/andhra-pradesh.osm.pbf"
# start_local runs the next steps itself; by hand they are:
if [ "${NEXT_STEPS:-1}" = 1 ]; then
  echo "now: docker compose --profile routing up -d valhalla   (first start builds tiles, ~5 min)"
  echo "then: python3 infra/valhalla/raise_limits.py && docker compose restart valhalla"
fi
