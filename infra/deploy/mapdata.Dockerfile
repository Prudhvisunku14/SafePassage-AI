# Map preparation for start_local: curl and osmium, so nobody installs them on their own machine. Build from the repo root.
FROM debian:bookworm-slim
RUN apt-get update \
    && apt-get install -y --no-install-recommends bash ca-certificates curl osmium-tool \
    && rm -rf /var/lib/apt/lists/*
WORKDIR /opt/safepassage
COPY infra/valhalla/build.sh infra/osm/extract_facilities.sh infra/osm/extract_places_admin.sh infra/local/prepare-mapdata.sh ./
# A checkout made before .gitattributes may still have CRLF endings.
RUN sed -i 's/\r$//' ./*.sh
CMD ["bash", "/opt/safepassage/prepare-mapdata.sh"]
