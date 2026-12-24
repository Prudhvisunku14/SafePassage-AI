# Road router for a host with 512 MB of memory and no disk (render-free.yaml). The tiles are built into the
# image, because building them when it starts takes more memory and time than such a host has.
# Build from the repo root.
FROM debian:bookworm-slim AS mapdata
RUN apt-get update \
    && apt-get install -y --no-install-recommends bash ca-certificates curl osmium-tool \
    && rm -rf /var/lib/apt/lists/*
WORKDIR /work
COPY infra/valhalla/build.sh ./build.sh
RUN DATA_DIR=/data bash ./build.sh

FROM ghcr.io/valhalla/valhalla-scripted@sha256:f0556eec9720432337024ef3f29a9cb1ccd752f47ac057c58d3122209989d8da AS tiles
COPY --from=mapdata /data/valhalla/andhra-pradesh.osm.pbf /custom_files/andhra-pradesh.osm.pbf
# The image's own script builds, as it would at a first start; serve_tiles=False makes it stop afterwards.
ENV serve_tiles=False \
    build_tar=True \
    build_admins=True \
    build_time_zones=True \
    server_threads=2
RUN valhalla_build_config --mjolnir-tile-extract /custom_files/valhalla_tiles.tar \
        --mjolnir-tile-dir /custom_files/valhalla_tiles --mjolnir-max-cache-size 134217728 \
        --service-limits-max-exclude-polygons-length 5000000 --service-limits-max-exclude-polygons-vertices 10000 \
        > /custom_files/valhalla.json \
    && /valhalla/scripts/docker-entrypoint.sh build_tiles \
    && test -s /custom_files/valhalla_tiles.tar

# Only what serving needs.
FROM ghcr.io/valhalla/valhalla-scripted@sha256:f0556eec9720432337024ef3f29a9cb1ccd752f47ac057c58d3122209989d8da
COPY --from=tiles /custom_files/valhalla.json /custom_files/valhalla_tiles.tar /custom_files/
RUN useradd --system --no-create-home valhalla
USER valhalla
EXPOSE 8002
ENTRYPOINT []
CMD ["valhalla_service", "/custom_files/valhalla.json", "1"]
