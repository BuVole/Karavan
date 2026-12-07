"""Testy API funkcí (Supabase RPC) proti PostGIS s DEMO daty.

Každé volání běží pod rolí `anon` – stejně jako nepřihlášený návštěvník appky přes Supabase.
Fixture smaže lokální databázi a nahraje DEMO data (scripts/reset_db.sh). Nikdy nespouštět proti Supabase.
"""
import json
import os
import subprocess
from pathlib import Path

import psycopg
import pytest
from psycopg.types.json import Jsonb

ROOT = Path(__file__).resolve().parents[2]
DSN = os.environ.get("DATABASE_URL", "postgresql://stani:stani@localhost:5432/stani")
NEAR = {"p_lat": 48.85, "p_lon": 14.3, "p_radius_km": 60}
BBOX = [12.5, 48.5, 16.5, 51.0]


@pytest.fixture(scope="session")
def db():
    assert "supabase" not in DSN, "testy mažou databázi – nikdy proti Supabase"
    subprocess.run([str(ROOT / "scripts" / "reset_db.sh")], check=True, capture_output=True)
    with psycopg.connect(DSN, autocommit=True) as conn:
        yield conn


class Anon:
    def __init__(self, conn):
        self.conn = conn

    def rpc(self, fn: str, **params):
        """Zavolá funkci jako role anon (jako supabase.rpc z prohlížeče)."""
        args = ", ".join(f"{k} := %({k})s" for k in params)
        vals = {k: Jsonb(v) if isinstance(v, dict) else v for k, v in params.items()}
        with self.conn.transaction():
            with self.conn.cursor() as cur:
                cur.execute("set local role anon")
                cur.execute(f"select {fn}({args})", vals)
                return cur.fetchone()[0]

    def sql(self, q: str):
        with self.conn.transaction():
            with self.conn.cursor() as cur:
                cur.execute("set local role anon")
                cur.execute(q)
                return cur.fetchall()


@pytest.fixture(scope="session")
def anon(db):
    return Anon(db)


def names(res):
    return {i["name"] for i in res["items"]}


def spot_id(anon, name):
    items = anon.rpc("api_search_spots", p_bbox=BBOX, p_legality="all", p_show_forbidden=True)["items"]
    return next(i["id"] for i in items if i["name"] == name)


# ---------------------------------------------------------------- bezpečnost
@pytest.mark.parametrize("q", [
    "select * from spots", "select * from spot_effective", "select * from app.reviews",
    "select * from osm.objects", "select * from audit_log", "select * from vehicles",
])
def test_anon_cannot_read_tables(anon, q):
    with pytest.raises(psycopg.errors.InsufficientPrivilege):
        anon.sql(q)


def test_anon_cannot_call_internal_functions(anon):
    with pytest.raises(psycopg.errors.InsufficientPrivilege):
        anon.sql("select vehicle_fit(1,1,1,1,'yes','yes',null)")


def test_bbox_too_big_rejected(anon):
    # nejde stáhnout celou databázi jedním voláním (4.2)
    with pytest.raises(psycopg.errors.InvalidParameterValue, match="příliš velký"):
        anon.rpc("api_search_spots", p_bbox=[5, 45, 20, 55])


def test_requires_area(anon):
    with pytest.raises(psycopg.errors.InvalidParameterValue):
        anon.rpc("api_search_spots")


def test_radius_limit(anon):
    with pytest.raises(psycopg.errors.InvalidParameterValue):
        anon.rpc("api_search_spots", p_lat=49.0, p_lon=14.0, p_radius_km=1000)


def test_limit_capped(anon):
    with pytest.raises(psycopg.errors.InvalidParameterValue):
        anon.rpc("api_search_spots", p_bbox=BBOX, p_limit=100000)


# ---------------------------------------------------------------- legalita
def test_forbidden_hidden_by_default(anon):
    assert "DEMO Parkoviště obytné vozy 4" not in names(anon.rpc("api_search_spots", **NEAR, p_legality="all"))
    assert "DEMO Parkoviště obytné vozy 4" in names(
        anon.rpc("api_search_spots", **NEAR, p_legality="all", p_show_forbidden=True))


def test_default_shows_unknown_but_not_day_only(anon):
    states = {i["legality_display"] for i in anon.rpc("api_search_spots", **NEAR)["items"]}
    assert "unknown" in states and "day_only" not in states and "forbidden" not in states


def test_allowed_only(anon):
    items = anon.rpc("api_search_spots", **NEAR, p_legality="allowed")["items"]
    assert items and {i["legality_display"] for i in items} <= {"overnight_allowed", "osm_hint"}


def test_disused_and_plain_parking_not_shown(anon):
    n = names(anon.rpc("api_search_spots", **NEAR, p_legality="all"))
    assert "DEMO Zrušený kemp" not in n and "DEMO Obyčejné parkoviště" not in n


# ---------------------------------------------------------------- služby a vozidlo
@pytest.mark.parametrize("service", ["water", "dump_station", "electricity", "laundry", "sanitary"])
def test_service_filters(anon, service):
    items = anon.rpc("api_search_spots", **NEAR, p_services=[service], p_legality="all")["items"]
    assert items
    cols = ["toilets", "showers"] if service == "sanitary" else [service]
    for i in items:
        assert any(i[c] in ("yes", "customers_only") for c in cols)


def test_unknown_service_rejected(anon):
    with pytest.raises(psycopg.errors.InvalidParameterValue, match="Neznámá služba"):
        anon.rpc("api_search_spots", **NEAR, p_services=["sauna"])


def test_trailer_combined_length(anon):
    # souprava 4,8 + 5,4 = 10,2 m: stání s limitem 10 m ani tábořiště s caravans=no nesmí projít
    n = names(anon.rpc("api_search_spots", **NEAR,
                       p_vehicle={"type": "car_trailer", "length": 4.8, "trailer_length": 5.4}))
    assert n
    assert not any(x.startswith("DEMO Stání ") and x[-1].isdigit() for x in n)
    assert not any("Tábořiště" in x for x in n)


def test_strict_excludes_unknown_limits(anon):
    v = {"type": "car_trailer", "combined_length": 9.5}
    soft = anon.rpc("api_search_spots", **NEAR, p_vehicle=v)["items"]
    strict = anon.rpc("api_search_spots", **NEAR, p_vehicle=v, p_fit="strict")["items"]
    assert 0 < len(strict) < len(soft)
    assert all(i["vehicle_fit"] == 2 for i in strict)
    fits = [i["vehicle_fit"] for i in soft]
    assert fits == sorted(fits, reverse=True)  # nejisté limity níž


def test_height_limit(anon):
    n = names(anon.rpc("api_search_spots", **NEAR, p_vehicle={"type": "motorhome", "height": 3.5}, p_fit="strict"))
    assert not any("Parkoviště obytné vozy" in x for x in n)  # maxheight 3.2


def test_pagination(anon):
    a = anon.rpc("api_search_spots", **NEAR, p_limit=3)
    b = anon.rpc("api_search_spots", **NEAR, p_limit=3, p_offset=3)
    assert len(a["items"]) == 3 and a["has_more"]
    assert not {i["id"] for i in a["items"]} & {i["id"] for i in b["items"]}


# ---------------------------------------------------------------- detail, plán B, export
def test_detail(anon):
    d = anon.rpc("api_spot_detail", p_id=spot_id(anon, "DEMO Stání 0"))
    assert d["legality_display"] == "overnight_allowed" and d["legality_verified_at"]
    assert d["field_sources"]["water"] == "osm" and "water_src" not in d
    assert d["max_length_m"] == 10
    assert "není úřední povolení" in d["disclaimer"]
    assert "OpenStreetMap" in d["attribution"]["text"]
    assert d["occupancy_24h"][0]["state"] == "full"
    assert d["reviews"][0]["author"] == "Demo karavanista"


def test_unknown_spot(anon):
    with pytest.raises(psycopg.errors.NoDataFound):
        anon.rpc("api_spot_detail", p_id="00000000-0000-0000-0000-000000000000")


def test_plan_b(anon):
    sid = spot_id(anon, "DEMO Stání 0")
    d = anon.rpc("api_plan_b", p_id=sid)
    assert 3 <= len(d["items"]) <= 5
    assert all(i["legality_display"] not in ("forbidden", "day_only") and i["id"] != sid for i in d["items"])
    assert d["origin"]["id"] == sid


def test_plan_b_empty_message(anon):
    d = anon.rpc("api_plan_b", p_id=spot_id(anon, "DEMO Praha stání"), p_radius_km=5)
    assert d["items"] == [] and "rozšířit" in d["message"]


def test_rules(anon):
    assert anon.rpc("api_rules", p_country="cz")["items"]


def test_osm_export_only_osm_layer(anon):
    d = anon.rpc("api_osm_export")
    assert d["license"] == "ODbL-1.0" and d["features"]
    assert not any("legality" in json.dumps(f["properties"]) for f in d["features"])


def test_no_competitor_import_code():
    # akceptační kritérium MVP: neexistuje kód importu z Park4night apod.
    banned = ("park4night", "campercontact", "caramaps", "searchforsites", "ioverlander")
    for f in list((ROOT / "pipeline" / "app").rglob("*.py")) + list((ROOT / "supabase").rglob("*.sql")):
        text = f.read_text().lower()
        assert not [b for b in banned if b in text], f


# ---------------------------------------------------------------- import v databázi (osm.import_elements)
def _q(db, sql, *args):
    with db.cursor() as cur:
        cur.execute(sql, args)
        return cur.fetchone()[0]


@pytest.mark.parametrize("fn,val,expected", [
    ("osm.parse_length_m", "7,5 m", 7.5), ("osm.parse_length_m", "12'6\"", 3.81),
    ("osm.parse_length_m", "nesmysl", None), ("osm.parse_weight_t", "3500 kg", 3.5),
    ("osm.parse_maxstay_hours", "2 days", 48), ("osm.parse_maxstay_hours", "unlimited", None),
])
def test_sql_tag_parsing_matches_python(db, fn, val, expected):
    got = _q(db, f"select {fn}(%s)", val)
    assert (float(got) if got is not None else None) == expected


def test_sql_import_is_idempotent(db):
    # DEMO data už importoval Python importér; SQL import téhož nesmí nic zdvojit
    els = json.loads((ROOT / "importer" / "fixtures" / "demo_overpass.json").read_text())["elements"]
    before = _q(db, "select count(*) from spots")
    st = _q(db, "select osm.import_elements(%s::jsonb, 'cz', true)", json.dumps(els))
    assert st["seen"] == 21 and st["new_spots"] == 0
    assert _q(db, "select count(*) from spots") == before


def test_sql_import_not_callable_by_anon(anon):
    with pytest.raises(psycopg.errors.InsufficientPrivilege):
        anon.sql("select osm.import_elements('[]'::jsonb, 'cz')")
