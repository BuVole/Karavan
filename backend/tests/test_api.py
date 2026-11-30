"""Testy API proti skutečné PostGIS databázi s DEMO daty.

Potřebují běžící PostgreSQL + PostGIS (docker compose up db) a DATABASE_URL.
Fixture před během smaže databázi a nahraje DEMO data (scripts/reset_db.sh).
"""
import subprocess
from pathlib import Path

import pytest
from fastapi.testclient import TestClient

ROOT = Path(__file__).resolve().parents[2]
NEAR = {"lat": 48.85, "lon": 14.3, "radius_km": 60}


@pytest.fixture(scope="session")
def client():
    subprocess.run([str(ROOT / "scripts" / "reset_db.sh")], check=True, capture_output=True)
    from app.main import app
    with TestClient(app) as c:
        yield c


def names(resp):
    assert resp.status_code == 200, resp.text
    return {i["name"] for i in resp.json()["items"]}


def spot_id(client, name):
    items = client.get("/v1/spots", params={"bbox": "12.5,48.5,16.5,51", "legality": "all",
                                            "show_forbidden": True}).json()["items"]
    return next(i["id"] for i in items if i["name"] == name)


def test_requires_area(client):
    assert client.get("/v1/spots").status_code == 400


def test_bbox_too_big_rejected(client):
    # nejde stáhnout celou databázi jedním voláním (4.2)
    r = client.get("/v1/spots", params={"bbox": "5,45,20,55"})
    assert r.status_code == 400


def test_radius_limit(client):
    assert client.get("/v1/spots", params={"lat": 49, "lon": 14, "radius_km": 1000}).status_code == 400


def test_forbidden_hidden_by_default(client):
    n = names(client.get("/v1/spots", params={**NEAR, "legality": "all"}))
    assert "DEMO Parkoviště obytné vozy 4" not in n
    n = names(client.get("/v1/spots", params={**NEAR, "legality": "all", "show_forbidden": True}))
    assert "DEMO Parkoviště obytné vozy 4" in n


def test_default_shows_unknown_but_not_day_only(client):
    items = client.get("/v1/spots", params=NEAR).json()["items"]
    states = {i["legality_display"] for i in items}
    assert "unknown" in states and "day_only" not in states and "forbidden" not in states


def test_allowed_only(client):
    items = client.get("/v1/spots", params={**NEAR, "legality": "allowed"}).json()["items"]
    assert items and {i["legality_display"] for i in items} <= {"overnight_allowed", "osm_hint"}


def test_disused_and_archived_not_shown(client):
    assert "DEMO Zrušený kemp" not in names(client.get("/v1/spots", params={**NEAR, "legality": "all"}))


def test_plain_parking_not_imported(client):
    assert "DEMO Obyčejné parkoviště" not in names(client.get("/v1/spots", params={**NEAR, "legality": "all"}))


@pytest.mark.parametrize("service", ["water", "dump_station", "electricity", "laundry", "sanitary"])
def test_service_filters(client, service):
    items = client.get("/v1/spots", params={**NEAR, "services": service, "legality": "all"}).json()["items"]
    assert items
    for i in items:
        cols = ["toilets", "showers"] if service == "sanitary" else [service]
        assert any(i[c] in ("yes", "customers_only") for c in cols)


def test_unknown_service_rejected(client):
    assert client.get("/v1/spots", params={**NEAR, "services": "sauna"}).status_code == 400


def test_trailer_combined_length(client):
    # souprava 4,8 + 5,4 = 10,2 m: stání s limitem 10 m nesmí projít
    base = {**NEAR, "veh_type": "car_trailer", "veh_length": 4.8, "trailer_length": 5.4}
    n = names(client.get("/v1/spots", params=base))
    assert not any(x.startswith("DEMO Stání ") and x[-1].isdigit() for x in n)
    # tábořiště s caravans=no nesmí projít nikdy
    assert not any("Tábořiště" in x for x in n)


def test_strict_excludes_unknown_limits(client):
    p = {**NEAR, "veh_type": "car_trailer", "combined_length": 9.5}
    soft = client.get("/v1/spots", params=p).json()["items"]
    strict = client.get("/v1/spots", params={**p, "fit": "strict"}).json()["items"]
    assert len(strict) < len(soft)
    assert all(i["vehicle_fit"] == 2 for i in strict)
    # v měkkém režimu jsou nejisté limity řazené níž
    fits = [i["vehicle_fit"] for i in soft]
    assert fits == sorted(fits, reverse=True)


def test_height_limit(client):
    n = names(client.get("/v1/spots", params={**NEAR, "veh_height": 3.5, "fit": "strict"}))
    assert not any("Parkoviště obytné vozy" in x for x in n)  # maxheight 3.2


def test_detail_has_provenance_and_disclaimer(client):
    d = client.get(f"/v1/spots/{spot_id(client, 'DEMO Stání 0')}", params={"veh_type": "car_trailer", "combined_length": 10.2}).json()
    assert d["legality_display"] == "overnight_allowed" and d["legality_verified_at"]
    assert d["field_sources"]["water"] == "osm"
    assert "není úřední povolení" in d["disclaimer"]
    assert "OpenStreetMap" in d["attribution"]["text"]
    assert any("pravděpodobně se nevejde" in m for m in d["vehicle_check"])
    assert d["occupancy_24h"][0]["state"] == "full"


def test_unknown_spot_404(client):
    assert client.get("/v1/spots/00000000-0000-0000-0000-000000000000").status_code == 404


def test_plan_b(client):
    sid = spot_id(client, "DEMO Stání 0")
    d = client.get(f"/v1/spots/{sid}/alternatives").json()
    assert 3 <= len(d["items"]) <= 5
    assert all(i["legality_display"] != "forbidden" and i["id"] != sid for i in d["items"])
    assert all(i["difference"] for i in d["items"])


def test_plan_b_empty_message(client):
    d = client.get(f"/v1/spots/{spot_id(client, 'DEMO Praha stání')}/alternatives", params={"radius_km": 5}).json()
    assert d["items"] == [] and "rozšířit" in d["message"]


def test_osm_export_only_osm_layer(client):
    r = client.get("/v1/export/osm-derivative")
    d = r.json()
    assert d["license"] == "ODbL-1.0" and d["features"]
    assert all("/" in f["id"] for f in d["features"])
    # žádná pole z vlastní vrstvy v exportu
    assert not any("legality" in f["properties"] for f in d["features"])


def test_no_competitor_import_code():
    # akceptační kritérium MVP: neexistuje kód importu z Park4night apod.
    banned = ("park4night", "campercontact", "caramaps", "searchforsites", "ioverlander")
    for f in (ROOT / "backend" / "app").rglob("*.py"):
        text = f.read_text().lower()
        hits = [b for b in banned if b in text and "nikdy" not in text]
        assert not hits, f"{f}: {hits}"
