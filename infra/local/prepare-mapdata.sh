#!/usr/bin/env bash
# Run by start_local in the `mapdata` container: download and verify the OSM extract, cut the facility, place and
# boundary files the ingestion worker reads, and hand the road clip to the router's volume (/tiles).
# Every step is skipped when its output is already there and matches the current source.
set -euo pipefail
export DATA_DIR=/data

NEXT_STEPS=0 bash /opt/safepassage/build.sh
stamp="$(cat "$DATA_DIR/valhalla/andhra-pradesh.osm.pbf.stamp")"

ready=1
for file in facilities.geojsonseq places.geojsonseq admin.geojsonseq; do [ -s "$DATA_DIR/osm/$file" ] || ready=0; done
if [ "$ready" = 1 ] && [ "$(cat "$DATA_DIR/osm/extracts.stamp" 2>/dev/null || true)" = "$stamp" ]; then
  echo "facility, place and boundary files are up to date"
else
  rm -f "$DATA_DIR/osm/extracts.stamp"
  bash /opt/safepassage/extract_facilities.sh
  bash /opt/safepassage/extract_places_admin.sh
  echo "$stamp" > "$DATA_DIR/osm/extracts.stamp"
fi

# The router serves whatever tiles it finds, so half-built ones (a closed window, a power cut) must go. tiles.ok is
# written by start_local only after a real route came back.
clear_tiles() {
  rm -rf /tiles/valhalla_tiles /tiles/valhalla_tiles.tar /tiles/valhalla.json /tiles/admins.sqlite \
         /tiles/timezones.sqlite /tiles/file_hashes.txt /tiles/tiles.ok
}
if [ "$(cat /tiles/source.stamp 2>/dev/null || true)" != "$stamp" ]; then
  echo "preparing the router's copy of the map"
  clear_tiles
  rm -f /tiles/source.stamp
  cp "$DATA_DIR/valhalla/andhra-pradesh.osm.pbf" /tiles/andhra-pradesh.osm.pbf
  echo "$stamp" > /tiles/source.stamp
elif [ ! -f /tiles/tiles.ok ] && [ "${ROUTER_RUNNING:-0}" != "1" ]; then
  echo "removing routing tiles that were never verified; they will be rebuilt"
  clear_tiles
fi
echo "map data ready"
