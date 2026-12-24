import httpx
import pytest
from shapely.ops import unary_union

from app.core.resilience import SourceUnavailable
from app.ingestion.runner import poll_once
from app.ingestion.sources.sachet import (
    SachetSource, classify_event, listed_guids, parse_cap, parse_polygon_file, parse_polygon_text, to_hazard,
)

from .conftest import NoKnownRows, fixture_text


def test_parse_real_cap_picks_english_block():
    cap = parse_cap(fixture_text("sachet_cap_lightning_ap.xml"))
    assert cap["event"] == "Lightning" and cap["severity"] == "severe"
    assert cap["headline"].startswith("There is a possibility of lightning")
    assert "kkd-sankhavaram" in cap["area_desc"]
    assert cap["polygon_url"].endswith("identifier=1793373193098008")
    assert cap["expires"] > cap["effective"]


def test_parse_real_polygon_file():
    polys = parse_polygon_file(fixture_text("sachet_polygon_ap.xml"))
    assert len(polys) == 8
    lon, lat = polys[0].exterior.coords[0]
    assert 76 < lon < 85 and 12 < lat < 20  # CAP is lat,lon; we store lon,lat


def test_hazard_from_real_alert():
    cap = parse_cap(fixture_text("sachet_cap_lightning_ap.xml"))
    polys = parse_polygon_file(fixture_text("sachet_polygon_ap.xml"))
    h = to_hazard("1793373193098008", cap, polys)
    assert h.hazard_type == "storm" and h.severity == "severe" and h.status == "active"
    assert h.source_ref == "1793373193098008"
    # 8 mandal rings that share borders merge into their union; no area is lost
    assert h.geom.area == pytest.approx(unary_union(polys).area, rel=1e-9)


def test_reissued_alert_dedupes_but_cancel_changes_content():
    cap = parse_cap(fixture_text("sachet_cap_lightning_ap.xml"))
    polys = parse_polygon_file(fixture_text("sachet_polygon_ap.xml"))
    a, b = to_hazard("guid-1", cap, polys), to_hazard("guid-2", cap, polys)
    assert a.dedupe_key == b.dedupe_key and a.content_hash() == b.content_hash()
    cancelled = to_hazard("guid-3", cap | {"msg_type": "Cancel"}, polys)
    assert cancelled.dedupe_key == a.dedupe_key and cancelled.status == "cancelled"
    assert cancelled.content_hash() != a.content_hash()


@pytest.mark.parametrize("event,expected", [
    ("Lightning", "storm"), ("Heavy Rain", "heavy_rain"), ("Flood Situation", "flood"),
    ("Cyclonic Storm", "cyclone"), ("Heat Wave", "heatwave"), ("Landslide", "landslide"), ("Dust", "other"),
])
def test_classify_event(event, expected):
    assert classify_event(event) == expected


@pytest.mark.parametrize("text", ["", "17.3,82.4 17.4,82.5", "a,b c,d e,f g,h", "1,2,3 4,5,6 7,8,9 1,2,3"])
def test_malformed_polygon_text_is_rejected(text):
    assert parse_polygon_text(text) is None


def _transport(polygon_status=200, rss_status=200):
    def handler(request: httpx.Request):
        url = str(request.url)
        if url.endswith(".xml"):
            return httpx.Response(rss_status, text=fixture_text("sachet_rss.xml"))
        if "FetchPolygonXMLFile" in url:
            return httpx.Response(polygon_status, text=fixture_text("sachet_polygon_ap.xml") if polygon_status == 200 else "Error Code: 403")
        return httpx.Response(200, text=fixture_text("sachet_cap_lightning_ap.xml"))
    return httpx.MockTransport(handler)


async def test_fetch_is_bounded_and_dedupes():
    source = SachetSource("https://sachet.example/rss.xml", poll_s=60, max_new_per_poll=5, pause_s=0)
    async with httpx.AsyncClient(transport=_transport()) as http:
        result = await source.fetch(http, NoKnownRows())
    # 5 fetched; every CAP fixture is the same alert, so all share one dedupe key
    assert len(result.hazards) == 5 and len({h.dedupe_key for h in result.hazards}) == 1


async def test_rate_limited_and_unplaceable_alerts_use_fallback_not_failure():
    """SACHET refuses polygons and no area name matches: alerts are skipped, health shows the fallback."""
    source = SachetSource("https://sachet.example/rss.xml", poll_s=60, max_new_per_poll=3, pause_s=0)
    async with httpx.AsyncClient(transport=_transport(polygon_status=403)) as http:
        result = await source.fetch(http, NoKnownRows())
    assert result.hazards == [] and result.skipped == 0 and result.used_fallback == "areaDesc_osm_admin"


async def test_cap_server_errors_still_mark_source_degraded():
    def handler(request: httpx.Request):
        if str(request.url).endswith(".xml"):
            return httpx.Response(200, text=fixture_text("sachet_rss.xml"))
        return httpx.Response(404, text="gone")

    source = SachetSource("https://sachet.example/rss.xml", poll_s=60, max_new_per_poll=3, pause_s=0)
    async with httpx.AsyncClient(transport=httpx.MockTransport(handler)) as http:
        with pytest.raises(SourceUnavailable, match="all 3 alert downloads failed"):
            await source.fetch(http, NoKnownRows())


async def test_rss_down_raises_source_unavailable():
    source = SachetSource("https://sachet.example/rss.xml", poll_s=60, pause_s=0)
    async with httpx.AsyncClient(transport=_transport(rss_status=404)) as http:
        with pytest.raises(SourceUnavailable):
            await source.fetch(http, NoKnownRows())

# The live feed has answered with this shape: not well-formed XML, one link per alert.
HTML_LISTING = """<html><head><META http-equiv="Content-Type" content="text/html; charset=UTF-8">
<link href="feed.css" rel="stylesheet" type="text/css"></head><body><dl>
<dd><a href="https://sachet.ndma.gov.in/cap_public_website/FetchXMLFile?identifier=1793373709267009">first</a></dd>
<dd><a href="https://sachet.ndma.gov.in/cap_public_website/FetchXMLFile?identifier=1793373193098008">second</a></dd>
<dd><a href="https://sachet.ndma.gov.in/cap_public_website/FetchXMLFile?identifier=1793373709267009">again</a></dd>
</dl></body></html>"""


def test_html_listing_gives_the_same_ids_as_rss():
    from_rss = listed_guids(fixture_text("sachet_rss.xml").encode())
    assert from_rss[:2] == ["1793373709267009", "1793373193098008"]
    assert listed_guids(HTML_LISTING.encode()) == from_rss[:2]


async def test_alerts_are_fetched_from_an_html_listing():
    def handler(request: httpx.Request):
        url = str(request.url)
        if url.endswith(".xml"):
            return httpx.Response(200, text=HTML_LISTING)
        if "FetchPolygonXMLFile" in url:
            return httpx.Response(200, text=fixture_text("sachet_polygon_ap.xml"))
        return httpx.Response(200, text=fixture_text("sachet_cap_lightning_ap.xml"))

    source = SachetSource("https://sachet.example/rss.xml", poll_s=60, pause_s=0)
    async with httpx.AsyncClient(transport=httpx.MockTransport(handler)) as http:
        result = await source.fetch(http, NoKnownRows())
    assert [h.source_ref for h in result.hazards] == ["1793373709267009", "1793373193098008"]


class HealthWrites:
    def __init__(self):
        self.rows = []

    async def execute(self, _query, *args):
        self.rows.append(args)


@pytest.mark.parametrize("body", ["<html><body>Down for maintenance</body></html>", "<html><br></html>", ""])
async def test_unreadable_feed_is_recorded_as_a_failed_source(body):
    source = SachetSource("https://sachet.example/rss.xml", poll_s=60, pause_s=0)
    health = HealthWrites()
    transport = httpx.MockTransport(lambda request: httpx.Response(200, text=body))
    async with httpx.AsyncClient(transport=transport) as http:
        outcome = await poll_once(source, http, health)
    assert not outcome.ok and "neither RSS XML" in outcome.error
    name, _state, last_success, last_failure, error = health.rows[0][:5]
    assert name == "sachet" and last_success is None and last_failure and "neither RSS XML" in error
