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
    ("osm.parse_maxstay_hours", "180", None),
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


# ---------------------------------------------------------------- fáze 1: zápisy přihlášených
USER = "00000000-0000-4000-8000-000000000002"   # Demo karavanista (scripts/demo_app_data.sql)


class Authed(Anon):
    """Volání jako přihlášený uživatel (role authenticated + JWT sub), jako supabase.rpc po přihlášení."""

    def __init__(self, conn, uid):
        super().__init__(conn)
        self.uid = uid

    def rpc(self, fn: str, **params):
        args = ", ".join(f"{k} := %({k})s" for k in params)
        with self.conn.transaction():
            with self.conn.cursor() as cur:
                cur.execute("select set_config('request.jwt.claim.sub', %s, true)", (self.uid,))
                cur.execute("set local role authenticated")
                cur.execute(f"select {fn}({args})", params)
                return cur.fetchone()[0]


@pytest.fixture(scope="session")
def user(db):
    return Authed(db, USER)


def test_writes_require_login(anon):
    sid = spot_id(anon, "DEMO Kemp 1")
    for fn, kw in [("api_report_occupancy", {"p_state": "full"}),
                   ("api_add_verification", {"p_outcome": "confirmed_overnight"}),
                   ("api_upsert_review", {"p_rating": 5})]:
        with pytest.raises(psycopg.errors.InsufficientPrivilege):
            anon.rpc(fn, p_spot_id=sid, **kw)


def test_occupancy_report_and_dedupe(user, anon, db):
    sid = spot_id(anon, "DEMO Kemp 7")
    user.rpc("api_report_occupancy", p_spot_id=sid, p_state="full")
    user.rpc("api_report_occupancy", p_spot_id=sid, p_state="some_free")   # oprava do 30 min, ne nové hlášení
    d = anon.rpc("api_spot_detail", p_id=sid)
    assert d["occupancy_24h"] == [{"state": "some_free", "n": 1, "last_at": d["occupancy_24h"][0]["last_at"]}]


def test_occupancy_rejects_bad_state(user, anon):
    with pytest.raises(psycopg.errors.InvalidParameterValue):
        user.rpc("api_report_occupancy", p_spot_id=spot_id(anon, "DEMO Kemp 7"), p_state="party")


def test_verification_raises_freshness(user, anon):
    sid = spot_id(anon, "DEMO Výlevka 3")
    before = anon.rpc("api_spot_detail", p_id=sid)["freshness_score"]
    r = user.rpc("api_add_verification", p_spot_id=sid, p_outcome="ok_services")
    assert r["published"] is True
    assert anon.rpc("api_spot_detail", p_id=sid)["freshness_score"] > before


def test_negative_verification_goes_to_moderation_and_lowers_freshness(user, anon, db):
    sid = spot_id(anon, "DEMO Stání 6")
    before = anon.rpc("api_spot_detail", p_id=sid)
    r = user.rpc("api_add_verification", p_spot_id=sid, p_outcome="now_forbidden", p_comment="Nová cedule zákaz")
    assert r["published"] is False
    after = anon.rpc("api_spot_detail", p_id=sid)
    assert after["open_negative_reports"] == before["open_negative_reports"] + 1
    assert _q(db, "select count(*) from moderation_queue where reason like 'Ověření: now_forbidden'") >= 1


def test_future_visit_rejected(user, anon):
    with pytest.raises(psycopg.errors.InvalidParameterValue):
        user.rpc("api_add_verification", p_spot_id=spot_id(anon, "DEMO Kemp 1"),
                 p_outcome="confirmed_overnight", p_visited_on="2099-01-01")


def test_review_one_per_user_and_visible(user, anon):
    sid = spot_id(anon, "DEMO Kemp 13")
    user.rpc("api_upsert_review", p_spot_id=sid, p_rating=3, p_body="Ujde to")
    user.rpc("api_upsert_review", p_spot_id=sid, p_rating=5, p_body="Po druhé návštěvě super")
    reviews = anon.rpc("api_spot_detail", p_id=sid)["reviews"]
    mine = [r for r in reviews if r["author"] == "Demo karavanista"]
    assert len(mine) == 1 and mine[0]["rating"] == 5


def test_review_validation(user, anon):
    sid = spot_id(anon, "DEMO Kemp 13")
    with pytest.raises(psycopg.errors.InvalidParameterValue):
        user.rpc("api_upsert_review", p_spot_id=sid, p_rating=7)
    with pytest.raises(psycopg.errors.InvalidParameterValue):
        user.rpc("api_upsert_review", p_spot_id=sid, p_rating=4, p_body="x" * 2001)


def test_owner_complaint_without_account(anon, db):
    sid = spot_id(anon, "DEMO Kemp 1")
    with pytest.raises(psycopg.errors.InvalidParameterValue):   # bez kontaktu
        anon.rpc("api_report_problem", p_spot_id=sid, p_type="owner_complaint", p_body="Můj pozemek")
    assert anon.rpc("api_report_problem", p_spot_id=sid, p_type="owner_complaint",
                    p_body="Můj pozemek, nesouhlasím", p_contact="vlastnik@example.invalid")["ok"]
    assert _q(db, "select priority from moderation_queue where reason = 'Hlášení: owner_complaint' order by id desc limit 1") == 1
    with pytest.raises(psycopg.errors.InvalidAuthorizationSpecification):   # jiné typy jen s účtem
        anon.rpc("api_report_problem", p_spot_id=sid, p_type="wrong_location")


def test_profile(user):
    me = user.rpc("api_update_profile", p_display_name="Aleš z karavanu")
    assert me["display_name"] == "Aleš z karavanu" and me["reviews"] >= 1


def test_authenticated_still_cannot_read_tables(user):
    with pytest.raises(psycopg.errors.InsufficientPrivilege):
        user.sql("select * from app.reviews")


# ---------------------------------------------------------------- slučování duplicit
def test_auto_merge_combines_and_redirects(anon, db):
    a = spot_id(anon, "DEMO Stání u řeky")
    b = spot_id(anon, "DEMO Stani u reky")
    merged = _q(db, "select auto_merge_duplicates()")
    assert merged >= 1
    names_now = names(anon.rpc("api_search_spots", p_bbox=BBOX, p_legality="all"))
    assert ("DEMO Stání u řeky" in names_now) != ("DEMO Stani u reky" in names_now)   # zůstal jen jeden
    loser = a if _q(db, "select status::text from spots where id = %s", a) == "archived" else b
    winner = b if loser == a else a
    assert anon.rpc("api_spot_detail", p_id=loser) == {"redirect_to": winner}
    d = anon.rpc("api_spot_detail", p_id=winner)
    # voda byla jen u jednoho záznamu, elektřina jen u druhého -> sloučené místo má obojí
    assert d["water"] == "yes" and d["electricity"] == "yes"
    assert len(d["sources"]) == 2


def test_auto_merge_skips_different_names(anon, db):
    _q(db, "select auto_merge_duplicates()")
    assert "DEMO Kemp 1" in names(anon.rpc("api_search_spots", p_bbox=BBOX, p_legality="all"))


# ---------------------------------------------------------------- registr ČSÚ (vrstva official)
def _feat(pagina, name, kat, pocmis, x, y, sezona="Letní provoz"):
    return {"attributes": {"pagina": pagina, "nazev_uz": name, "kat": kat, "pocmis": pocmis,
                           "sezona": sezona, "pocluz": "51 až 100", "obec_uz": "Test"},
            "geometry": {"x": x, "y": y}}


CSU = [
    _feat(9000001, "ATC DEMO U ŘEKY", "Kemp", "11 až 50", 13.95800, 48.92550),   # u „DEMO Kemp 1“ -> napojit
    _feat(9000002, "KEMP NOVÝ NA SKÁLE", "Kemp", "51 až 100", 14.60000, 48.70000),  # nové místo
    _feat(9000003, "PENZION POD LESEM", "Penzion", "10 a méně", 14.65000, 48.72000),  # penzion s místy
    _feat(9000004, "HOTEL BEZ MÍST", "Hotel ***", "žádné", 14.70000, 48.74000),     # přeskočit
]


def test_csu_nice_name(db):
    assert _q(db, "select official.nice_name('ATC KOKOŘÍN')") == "ATC Kokořín"
    assert _q(db, "select official.nice_name('KEMP NA SKÁLE U HRADU')") == "Kemp na Skále u Hradu"
    assert _q(db, "select official.nice_name('Kemp Lipno')") == "Kemp Lipno"


def test_csu_import(db, anon):
    with db.cursor() as cur:
        cur.execute("select official.import_csu(%s, 1, true)", (Jsonb(CSU),))
        st = cur.fetchone()[0]
    assert st == {"rows": 3, "new_spots": 2, "linked": 1, "gone": 0}
    # OSM název má přednost, registr jen doplní
    linked = anon.rpc("api_search_spots", p_bbox=[13.9, 48.9, 14.0, 48.95])
    assert "DEMO Kemp 1" in names(linked) and "ATC Demo u Řeky" not in names(linked)
    new = anon.rpc("api_search_spots", p_bbox=[14.55, 48.65, 14.75, 48.76])
    assert {"Kemp Nový na Skále", "Penzion pod Lesem"} <= names(new)
    assert "Hotel bez Míst" not in names(new)
    sid = next(i["id"] for i in new["items"] if i["name"] == "Kemp Nový na Skále")
    d = anon.rpc("api_spot_detail", p_id=sid)
    assert d["allows_caravan"] == "yes" and d["opening_hours"] == "Letní provoz"
    assert d["legality_display"] == "unknown"
    assert any(s["license"].startswith("CC BY 4.0") for s in d["sources"])
    # opakovaný import je idempotentní
    with db.cursor() as cur:
        cur.execute("select official.import_csu(%s, 2, true)", (Jsonb(CSU),))
        assert cur.fetchone()[0]["new_spots"] == 0


def test_csu_gone_archives_only_registry_spots(db, anon):
    with db.cursor() as cur:
        cur.execute("select official.import_csu(%s, 3, true)", (Jsonb(CSU[:1]),))
        assert cur.fetchone()[0]["gone"] == 2
    left = anon.rpc("api_search_spots", p_bbox=[14.55, 48.65, 14.75, 48.76])
    assert not {"Kemp Nový na Skále", "Penzion pod Lesem"} & names(left)
    still = anon.rpc("api_search_spots", p_bbox=[13.9, 48.9, 14.0, 48.95])
    assert "DEMO Kemp 1" in names(still)


def test_csu_import_not_callable_by_anon(anon):
    with pytest.raises(psycopg.errors.InsufficientPrivilege):
        anon.rpc("official.import_csu", features=Jsonb([]), p_run=1, p_final=True)


@pytest.mark.parametrize("tags", [
    {"amenity": "water_point"}, {"amenity": "drinking_water"},
    {"amenity": "drinking_water", "caravans": "designated"}, {"tourism": "camp_site"},
])
def test_sql_classify_water_matches_python(db, tags):
    from app.osm_tags import classify
    assert _q(db, "select osm.classify(%s)", Jsonb(tags)) == classify(tags)


# ---------------------------------------------------------------- dohledávání AI (vrstva ai)
def test_ai_batch_and_save(db, anon):
    # demo místa AI nikdy nezkoumá -> pro test pár míst „odDEMOujeme“
    with db.cursor() as cur:
        cur.execute("""update spots set is_demo = false where id in (
            select id from spot_effective where status = 'published' and name is not null
              and spot_kind in ('campsite','caravan_site','parking') order by id limit 4)""")
    batch = _q(db, "select public.ai_next_batch(2)")
    assert len(batch["items"]) == 2 and batch["model"]
    it = batch["items"][0]
    assert it["name"] and "known" in it
    res = {
        "website": "https://kemp-example.cz/",
        "phone": "+420 123 456 789",
        "facts": {
            "electricity": {"value": "yes", "source_url": "https://kemp-example.cz/sluzby", "confidence": "high"},
            "showers": {"value": "yes", "source_url": "", "confidence": "high"},          # bez zdroje -> ne
            "laundry": {"value": "yes", "source_url": "https://x.cz", "confidence": "low"},  # nízká jistota -> ne
            "fee": {"value": "paid", "source_url": "https://kemp-example.cz/cenik", "confidence": "medium"},
            "max_length_m": {"value": "9,5", "source_url": "https://kemp-example.cz/", "confidence": "high"},
        },
        "legality": {"value": "overnight_allowed", "source_url": "https://kemp-example.cz/", "confidence": "high"},
    }
    st = _q(db, "select public.ai_save_result(%s, %s)", it["run_id"], Jsonb(res))
    assert st == {"status": "done", "applied": 3}
    d = anon.rpc("api_spot_detail", p_id=it["spot_id"])
    # OSM má přednost; elektřina z AI se ukáže jen tam, kde OSM nic neví
    if it["known"]["electricity"] == "unknown":
        assert d["electricity"] == "yes" and d["field_sources"]["electricity"] == "ai"
    # AI hodnota se ukáže, pokud ji nepřebije vyšší vrstva (redakce/partner/OSM)
    if d["field_sources"].get("max_length_m") == "ai":
        assert float(d["max_length_m"]) == 9.5
    else:
        assert d["field_sources"].get("max_length_m") in ("editorial", "partner", "osm")
    assert d["showers"] == it["known"]["showers"] or d["field_sources"].get("showers") != "ai"
    assert any(s["source_kind"] == "ai" and s["source_url"].startswith("https://kemp-example.cz") for s in d["sources"])
    # legalitu AI nemění, jen ji pošle do moderace
    assert _q(db, "select count(*) from moderation_queue where object_id = %s and reason like 'AI návrh%%'", it["spot_id"]) == 1
    assert d["legality_display"] != "overnight_allowed" or d["legality_basis"] != "editorial"
    # stejné místo se hned znovu nevybere
    again = _q(db, "select public.ai_next_batch(50)")
    assert it["spot_id"] not in {i["spot_id"] for i in again["items"]}


def test_ai_daily_limit(db):
    with db.cursor() as cur:
        cur.execute("update ai.settings set daily_limit = 0")
    assert _q(db, "select public.ai_next_batch(5)")["reason"] == "daily_limit"
    with db.cursor() as cur:
        cur.execute("update ai.settings set daily_limit = 25")


def test_ai_functions_not_for_app(anon):
    with pytest.raises(psycopg.errors.InsufficientPrivilege):
        anon.rpc("ai_next_batch", p_limit=1)


# ---------------------------------------------------------------- kontext: výlevka v kempu
@pytest.mark.parametrize("name,generic", [
    (None, True), ("Výlevka", True), ("Stání pro obytné vozy", True), ("PARKOVIŠTĚ", True),
    ("Autokemp Seč Pláž", False), ("Výlevka u přístavu", False),
])
def test_generic_name(db, name, generic):
    assert _q(db, "select is_generic_name(%s)", name) is generic


def test_spot_context_names_parent(db, anon):
    with db.cursor() as cur:
        # nepojmenovaná výlevka 50 m od pojmenovaného kempu
        cur.execute("""
          with k as (select e.id, e.name, e.geom from spot_effective e
                     where e.status = 'published' and e.spot_kind = 'campsite' and not is_generic_name(e.name) limit 1)
          insert into spots (status, spot_kind, geom, country_code, primary_source_kind, published_at)
          select 'published', 'dump_station', extensions.st_project(k.geom, 50, radians(90)), 'CZ', 'osm', now() from k
          returning id""")
        sid = cur.fetchone()[0]
        cur.execute("select e.name from spot_effective e join spots s on extensions.st_dwithin(s.geom, e.geom, 60) and s.id = %s "
                    "where e.spot_kind = 'campsite' and e.id <> %s", (sid, sid))
        parent = cur.fetchone()[0]
    assert _q(db, "select refresh_spot_context()") >= 1
    d = anon.rpc("api_spot_detail", p_id=str(sid))
    assert d["parent_name"] == parent


# ---------------------------------------------------------------- hledání podle názvu
def test_find_spots(db, anon):
    with db.cursor() as cur:
        cur.execute("update spots set is_demo = false where id in (select id from spot_effective where name = 'DEMO Kemp 1')")
    r = anon.rpc("api_find_spots", p_q="demo kemp")
    assert r and r[0]["name"].startswith("DEMO Kemp")
    assert anon.rpc("api_find_spots", p_q="DEMÓ KÉMP")[0]["name"].startswith("DEMO Kemp")  # bez diakritiky
    assert anon.rpc("api_find_spots", p_q="x") == []
    assert anon.rpc("api_find_spots", p_q="neexistujecizinazev") == []


# ---------------------------------------------------------------- podrobnosti: kontakt, okolí
def test_spot_info_and_nearby(db, anon):
    sid = _q(db, "select id from spot_effective where status = 'published' and spot_kind = 'campsite' limit 1")
    lon, lat = _q(db, "select extensions.st_x(geom::extensions.geometry) from spots where id = %s", sid), _q(db, "select extensions.st_y(geom::extensions.geometry) from spots where id = %s", sid)
    els = [
        {"type": "node", "id": 1, "lat": lat + 0.01, "lon": lon, "tags": {"amenity": "fuel", "fuel:lpg": "yes", "name": "Benzina"}},
        {"type": "node", "id": 2, "lat": lat + 0.002, "lon": lon, "tags": {"shop": "supermarket", "name": "Billa"}},
        {"type": "node", "id": 3, "lat": lat + 0.5, "lon": lon, "tags": {"shop": "supermarket", "name": "Daleko"}},
    ]
    st = _q(db, "select osm.import_pois(%s)", Jsonb(els))
    assert st["pois"] == 4  # benzinka je LPG i čerpací stanice
    with db.cursor() as cur:
        cur.execute("update osm.objects set tags = tags || '{\"website\":\"kemp.cz\",\"phone\":\"+420 1\"}' where spot_id = %s", (sid,))
    d = anon.rpc("api_spot_detail", p_id=str(sid))
    kinds = {n["kind"]: n for n in d["nearby"]}
    assert kinds["lpg"]["name"] == "Benzina" and kinds["supermarket"]["name"] == "Billa"
    assert 1000 < kinds["lpg"]["distance_m"] < 1300
    assert d["info"]["website"] == "kemp.cz" and d["info"]["phone"] == "+420 1"


# ---------------------------------------------------------------- vozidlo: odvození a omezení na příjezdu
def test_motorhome_derived_from_caravan(db, anon):
    sid = _q(db, """select e.id from spot_effective e where e.status = 'published' and e.spot_kind = 'campsite'
                    and e.allows_motorhome = 'unknown' limit 1""")
    with db.cursor() as cur:
        cur.execute("update osm.objects set allows_caravan = 'yes' where spot_id = %s", (sid,))
    d = anon.rpc("api_spot_detail", p_id=str(sid))
    assert d["allows_motorhome"] == "yes" and d["field_sources"]["allows_motorhome"] == "derived"


def test_road_limits_near_spot(db, anon):
    sid = _q(db, "select id from spot_effective where status = 'published' and spot_kind = 'campsite' limit 1")
    lon = _q(db, "select extensions.st_x(geom::extensions.geometry) from spots where id = %s", sid)
    lat = _q(db, "select extensions.st_y(geom::extensions.geometry) from spots where id = %s", sid)
    els = [
        {"type": "way", "id": 11, "center": {"lat": lat + 0.001, "lon": lon}, "tags": {"highway": "residential", "maxheight": "3.2"}},
        {"type": "way", "id": 12, "center": {"lat": lat + 0.002, "lon": lon}, "tags": {"highway": "unclassified", "maxweight": "7.5"}},
        {"type": "way", "id": 13, "center": {"lat": lat + 0.05, "lon": lon}, "tags": {"highway": "primary", "maxheight": "2.1"}},  # daleko
    ]
    assert _q(db, "select osm.import_restrictions(%s)", Jsonb(els))["restrictions"] == 3
    d = anon.rpc("api_spot_detail", p_id=str(sid))
    lim = {x["kind"]: x for x in d["info"]["road_limits"]}
    assert float(lim["height"]["value"]) == 3.2 and float(lim["weight"]["value"]) == 7.5
    assert 100 < lim["height"]["distance_m"] < 130


# ---------------------------------------------------------------- formulář pro provozovatele
def test_operator_form(db, anon):
    sid = str(_q(db, "select id from spot_effective where status = 'published' and spot_kind = 'campsite' limit 1"))
    c = {"name": "Jan Kempař", "email": "jan@kemp.cz", "role": "majitel", "consent": True}
    with pytest.raises(Exception):
        anon.rpc("api_operator_submit", p_spot_id=sid, p_data={"max_height_m": 99}, p_contact=c)
    with pytest.raises(Exception):
        anon.rpc("api_operator_submit", p_spot_id=sid, p_data={"water": "yes"}, p_contact={**c, "consent": False})
    with pytest.raises(Exception):
        anon.rpc("api_operator_submit", p_spot_id=sid, p_data={"hack": "x"}, p_contact=c)  # nic povoleného = prázdné
    r = anon.rpc("api_operator_submit", p_spot_id=sid,
                 p_data={"allows_motorhome": "yes", "max_length_m": 9.5, "electricity": "yes", "water": "unknown", "season": "4–10"},
                 p_contact=c)
    assert r["ok"] and r["id"]
    # před schválením se nic nemění
    assert anon.rpc("api_spot_detail", p_id=sid)["max_length_m"] is None
    _q(db, "select operator_apply(%s)", r["id"])
    d = anon.rpc("api_spot_detail", p_id=sid)
    assert float(d["max_length_m"]) == 9.5 and d["electricity"] == "yes" and d["allows_motorhome"] == "yes"
    assert d["field_sources"]["max_length_m"] == "editorial"
    # robot (honeypot) projde „úspěšně“, ale nic neuloží
    n = _q(db, "select count(*) from app.operator_submissions")
    assert anon.rpc("api_operator_submit", p_spot_id=sid, p_data={"water": "yes"}, p_contact=c, p_hp="spam")["ok"]
    assert _q(db, "select count(*) from app.operator_submissions") == n


# ---------------------------------------------------------------- filtry, oblíbená, návrh místa
def test_extra_filters(anon, db):
    sid = str(_q(db, "select id from spot_effective where status = 'published' and is_demo order by name limit 1"))
    with db.cursor() as cur:
        cur.execute("insert into app.spot_overlay (spot_id, fee, pets) values (%s, 'free', 'yes') "
                    "on conflict (spot_id) do update set fee = 'free', pets = 'yes'", (sid,))
    kw = dict(p_bbox=BBOX, p_legality="all", p_show_forbidden=True, p_limit=500)
    allc = len(anon.rpc("api_search_spots", **kw)["items"])
    for ex in (["free"], ["pets"], ["free", "pets"]):
        items = anon.rpc("api_search_spots", p_extra=ex, **kw)["items"]
        assert any(str(i["id"]) == sid for i in items) and len(items) <= allc
        if "free" in ex:
            assert all(i["fee"] == "free" for i in items)
    yr = anon.rpc("api_search_spots", p_extra=["year_round"], **kw)["items"]
    assert all(str(i["id"]) != sid for i in yr)
    with pytest.raises(psycopg.errors.InvalidParameterValue):
        anon.rpc("api_search_spots", p_bbox=BBOX, p_extra=["hack"])


def test_favorites(user, anon):
    sid = spot_id(anon, "DEMO Kemp 1")
    with pytest.raises(psycopg.errors.InsufficientPrivilege):
        anon.rpc("api_set_favorite", p_spot_id=sid, p_on=True)
    user.rpc("api_set_favorite", p_spot_id=sid, p_on=True)
    user.rpc("api_set_favorite", p_spot_id=sid, p_on=True)  # podruhé nic nezdvojí
    favs = user.rpc("api_my_favorites")
    assert [str(f["id"]) for f in favs].count(str(sid)) == 1
    user.rpc("api_set_favorite", p_spot_id=sid, p_on=False)
    assert all(str(f["id"]) != str(sid) for f in user.rpc("api_my_favorites"))


def test_propose_spot(user, anon, db):
    with pytest.raises(psycopg.errors.InsufficientPrivilege):
        anon.rpc("api_propose_spot", p_lat=49.5, p_lon=15.5, p_kind="parking", p_name="X")
    r = user.rpc("api_propose_spot", p_lat=49.123, p_lon=15.456, p_kind="caravan_site", p_name="Stání u rybníka",
                 p_data=Jsonb({"water": "yes", "fee": "free"}), p_note="Rovná plocha", p_overnight="yes")
    sid = r["id"]
    with pytest.raises(Exception):  # ještě není zveřejněné
        anon.rpc("api_spot_detail", p_id=str(sid))
    with pytest.raises(psycopg.errors.UniqueViolation):  # duplicita do 40 m
        user.rpc("api_propose_spot", p_lat=49.1231, p_lon=15.4561, p_kind="parking", p_name="Totéž")
    _q(db, "select spot_publish(%s)", sid)
    d = anon.rpc("api_spot_detail", p_id=str(sid))
    assert d["name"] == "Stání u rybníka" and d["water"] == "yes" and d["fee"] == "free"
    assert d["legality_status"] == "overnight_allowed" and d["legality_basis"] == "user_report"


def test_operator_photos(db, anon):
    sid = str(_q(db, "select id from spot_effective where status = 'published' and spot_kind = 'campsite' order by id desc limit 1"))
    c = {"name": "Eva", "email": "eva@kemp.cz", "consent": True}
    r = anon.rpc("api_operator_submit", p_spot_id=sid, p_data={"showers": "yes"}, p_contact=c)
    good = [{"path": f"inbox/{sid}/{u}.jpg", "category": cat} for u, cat in
            [("11111111-1111-1111-1111-111111111111", "showers"), ("22222222-2222-2222-2222-222222222222", "toilets")]]
    with pytest.raises(Exception):  # špatný token
        anon.rpc("api_operator_photos", p_submission_id=r["id"], p_token="00000000-0000-0000-0000-000000000000", p_photos=Jsonb(good))
    with pytest.raises(Exception):  # cesta k jinému místu
        anon.rpc("api_operator_photos", p_submission_id=r["id"], p_token=r["token"],
                 p_photos=Jsonb([{"path": "inbox/x/11111111-1111-1111-1111-111111111111.jpg", "category": "showers"}]))
    assert anon.rpc("api_operator_photos", p_submission_id=r["id"], p_token=r["token"], p_photos=Jsonb(good))["photos"] == 2
    assert "photos" not in anon.rpc("api_spot_detail", p_id=sid)["info"]  # před schválením nic
    _q(db, "select operator_apply(%s)", r["id"])
    ph = anon.rpc("api_spot_detail", p_id=sid)["info"]["photos"]
    assert {p["category"] for p in ph} == {"showers", "toilets"}


# ---------------------------------------------------------------- administrace
def test_admin(db, user, anon):
    with pytest.raises(psycopg.errors.InsufficientPrivilege):
        user.rpc("api_admin_overview")
    with pytest.raises(Exception):
        anon.rpc("api_admin_overview")
    with db.cursor() as cur:
        cur.execute("update profiles set role = 'admin' where id = %s", (USER,))
    try:
        sid = str(_q(db, "select id from spot_effective where status = 'published' and spot_kind = 'campsite' order by id limit 1 offset 3"))
        r = anon.rpc("api_operator_submit", p_spot_id=sid, p_data={"year_round": "yes", "pets": "yes"},
                     p_contact={"name": "Petr", "email": "p@k.cz", "consent": True})
        prop = user.rpc("api_propose_spot", p_lat=50.321, p_lon=14.123, p_kind="parking", p_name="Návrh admin")["id"]
        ov = user.rpc("api_admin_overview")
        assert any(o["id"] == r["id"] for o in ov["operator"])
        assert any(str(p["spot_id"]) == str(prop) for p in ov["proposals"])
        assert "enabled" in ov["ai"] and ov["ai"]["key_set"] is False
        user.rpc("api_admin_decide", p_kind="operator", p_id=str(r["id"]), p_approve=True)
        d = anon.rpc("api_spot_detail", p_id=sid)
        assert d["pets"] == "yes" and d["info"]["year_round"] == "yes"
        user.rpc("api_admin_decide", p_kind="proposal", p_id=str(prop), p_approve=False)
        assert _q(db, "select status::text from spots where id = %s", prop) == "rejected"
        user.rpc("api_admin_ai_settings", p_enabled=False, p_daily_limit=10)
        assert _q(db, "select daily_limit from ai.settings") == 10
        with pytest.raises(psycopg.errors.InvalidParameterValue):
            user.rpc("api_admin_set_openai_key", p_key="tohle-neni-klic")
    finally:
        with db.cursor() as cur:
            cur.execute("update profiles set role = 'user' where id = %s", (USER,))
            cur.execute("update ai.settings set enabled = true, daily_limit = 25")


def test_admin_more(db, user, anon):
    with pytest.raises(psycopg.errors.InsufficientPrivilege):
        user.rpc("api_admin_stats")
    with db.cursor() as cur:
        cur.execute("update profiles set role = 'admin' where id = %s", (USER,))
    try:
        st = user.rpc("api_admin_stats")
        assert st["spots_published"] >= 0 and "pending" in st
        sid = str(_q(db, "select id from spot_effective where status = 'published' and spot_kind = 'campsite' order by id limit 1 offset 5"))
        user.rpc("api_admin_spot_save", p_id=sid,
                 p_overlay=Jsonb({"name": "Opravený název", "max_height_m": "3,2", "water": "yes", "year_round": "yes"}),
                 p_legality=Jsonb({"status": "overnight_allowed", "note": "Telefonicky s majitelem", "verified": False}))
        d = anon.rpc("api_spot_detail", p_id=sid)
        assert d["name"] == "Opravený název" and float(d["max_height_m"]) == 3.2 and d["water"] == "yes"
        assert d["legality_status"] == "overnight_allowed" and d["legality_basis"] == "editorial"
        got = user.rpc("api_admin_spot_get", p_id=sid)
        assert got["overlay"]["name"] == "Opravený název"
        with db.cursor() as cur:
            cur.execute("update spots set is_demo = false where id = %s", (sid,))
        assert any(str(x["id"]) == sid for x in user.rpc("api_admin_find_spots", p_q="opraveny"))
        user.rpc("api_admin_spot_save", p_id=sid, p_overlay=Jsonb({"max_height_m": ""}), p_status="archived")
        assert _q(db, "select status::text from spots where id = %s", sid) == "archived"
        user.rpc("api_admin_spot_save", p_id=sid, p_status="published")
        with pytest.raises(psycopg.errors.InvalidParameterValue):
            user.rpc("api_admin_spot_save", p_id=sid, p_overlay=Jsonb({"hack": "1"}))
        us = user.rpc("api_admin_users")
        assert any(str(u["id"]) == USER for u in us)
        with pytest.raises(psycopg.errors.InvalidParameterValue):
            user.rpc("api_admin_user_set", p_id=USER, p_role="user", p_status="active")
        assert isinstance(user.rpc("api_admin_ai_runs"), list)
        assert isinstance(user.rpc("api_admin_ai_legality"), list)
    finally:
        with db.cursor() as cur:
            cur.execute("update profiles set role = 'user' where id = %s", (USER,))


# ---------------------------------------------------------------- plán cesty
def test_spots_along(db, anon):
    sid, lon, lat = None, None, None
    with db.cursor() as cur:
        cur.execute("select id, extensions.st_x(geom::extensions.geometry), extensions.st_y(geom::extensions.geometry) "
                    "from spot_effective where status = 'published' and legality_display <> 'forbidden' order by id limit 1")
        sid, lon, lat = cur.fetchone()
    line = [[lon - 0.3, lat - 0.002], [lon, lat - 0.01], [lon + 0.3, lat + 0.002]]  # cca 1 km od místa
    r = anon.rpc("api_spots_along", p_line=line, p_buffer_km=3, p_legality="all", p_show_forbidden=True)
    ids = [str(i["id"]) for i in r["items"]]
    assert str(sid) in ids and r["route_km"] > 30
    along = [float(i["along_km"]) for i in r["items"]]
    assert along == sorted(along)
    far = anon.rpc("api_spots_along", p_line=[[lon - 0.3, lat + 0.5], [lon + 0.3, lat + 0.5]], p_buffer_km=3,
                   p_legality="all", p_show_forbidden=True)["items"]
    assert str(sid) not in [str(i["id"]) for i in far]
    with pytest.raises(psycopg.errors.InvalidParameterValue):
        anon.rpc("api_spots_along", p_line=[[lon, lat]], p_buffer_km=3)
    assert anon.rpc("api_config")["router"] == "valhalla"


def test_trips(user, anon, db):
    ids = [str(x) for x in [_q(db, "select id from spot_effective where status='published' order by id limit 1"),
                            _q(db, "select id from spot_effective where status='published' order by id desc limit 1")]]
    line = [[14.43, 50.07], [15.5, 49.6], [16.6, 49.19]]
    with pytest.raises(psycopg.errors.InsufficientPrivilege):
        anon.rpc("api_save_trip", p_id=None, p_name="X", p_from=None, p_to=None, p_line=line, p_km=210, p_minutes=140,
                 p_by_vehicle=True, p_buffer_km=5, p_stops=ids)
    r = user.rpc("api_save_trip", p_id=None, p_name="Na Moravu", p_from=Jsonb({"label": "Praha", "lon": 14.43, "lat": 50.07}),
                 p_to=Jsonb({"label": "Brno", "lon": 16.6, "lat": 49.19}), p_line=line, p_km=210, p_minutes=140,
                 p_by_vehicle=True, p_buffer_km=5, p_stops=ids)
    t = user.rpc("api_trip_get", p_id=str(r["id"]))
    assert t["name"] == "Na Moravu" and len(t["coords"]) == 3 and [str(s["id"]) for s in t["stops"]] == ids
    user.rpc("api_save_trip", p_id=str(r["id"]), p_name="Na Moravu 2", p_from=Jsonb({}), p_to=Jsonb({}), p_line=line,
             p_km=210, p_minutes=140, p_by_vehicle=True, p_buffer_km=10, p_stops=ids[:1])
    mine = user.rpc("api_my_trips")
    assert mine[0]["name"] == "Na Moravu 2" and mine[0]["stops"] == 1
    assert user.rpc("api_delete_trip", p_id=str(r["id"]))["ok"]
    assert user.rpc("api_my_trips") == []


def test_offline_pack(db, anon):
    with db.cursor() as cur:
        cur.execute("update spots set is_demo = false where id = (select id from spots where status = 'published' order by id limit 1)")
    _q(db, "select app.build_offline_pack()")
    info = anon.rpc("api_offline_info")
    assert info["items"] >= 1 and info["bytes"] > 100
    p = anon.rpc("api_offline_pack")
    it = p["items"][0]
    for k in ("id", "lat", "lon", "legality_display", "water", "field_sources", "year_round", "info"):
        assert k in it
    assert "photos" not in it


def test_find_places(db, anon):
    els = [{"type": "node", "id": 1, "lat": 49.56, "lon": 15.94, "tags": {"name": "Žďár nad Sázavou", "place": "town", "population": "20000"}},
           {"type": "node", "id": 2, "lat": 49.1, "lon": 16.0, "tags": {"name": "Žďár", "place": "village", "population": "300"}},
           {"type": "node", "id": 3, "lat": 50.1, "lon": 14.4, "tags": {"name": "Praha", "place": "city"}}]
    _q(db, "select osm.import_places(%s::jsonb)", json.dumps(els))
    r = anon.rpc("api_find_places", p_q="zdar na")
    assert r[0]["name"] == "Žďár nad Sázavou"
    r = anon.rpc("api_find_places", p_q="Žďár")
    assert {x["name"] for x in r} >= {"Žďár", "Žďár nad Sázavou"} and r[0]["name"] == "Žďár nad Sázavou"
    assert anon.rpc("api_find_places", p_q="z") == []


def test_operator_tokens(db, anon):
    sid = str(_q(db, "select id from spot_effective where status = 'published' order by id desc limit 1 offset 2"))
    tok = None
    with db.cursor() as cur:
        cur.execute("select token from app.ensure_operator_tokens(array[%s]::uuid[])", (sid,))
        tok = str(cur.fetchone()[0])
    assert anon.rpc("api_operator_mode", p_spot_id=sid, p_token=tok)["verified"] is True
    assert anon.rpc("api_operator_mode", p_spot_id=sid, p_token="00000000-0000-0000-0000-000000000000")["verified"] is False
    c = {"name": "Majitel", "email": "m@kemp.cz", "consent": True}
    r1 = anon.rpc("api_operator_submit", p_spot_id=sid, p_data={"water": "yes"}, p_contact=c, p_token=tok)
    r2 = anon.rpc("api_operator_submit", p_spot_id=sid, p_data={"water": "no"}, p_contact=c)
    assert r1["verified"] is True and r2["verified"] is False
    assert _q(db, "select verified from app.operator_submissions where id = %s", r2["id"]) is False


def test_auto_merge(db, anon):
    with db.cursor() as cur:
        cur.execute("""insert into spots (status, spot_kind, geom, primary_source_kind, published_at)
          values ('published', 'campsite', extensions.st_setsrid(extensions.st_makepoint(15.111, 49.222), 4326)::extensions.geography, 'osm', now()),
                 ('published', 'caravan_site', extensions.st_setsrid(extensions.st_makepoint(15.1112, 49.2221), 4326)::extensions.geography, 'osm', now()),
                 ('published', 'campsite', extensions.st_setsrid(extensions.st_makepoint(15.5, 49.5), 4326)::extensions.geography, 'osm', now()),
                 ('published', 'campsite', extensions.st_setsrid(extensions.st_makepoint(15.5012, 49.5005), 4326)::extensions.geography, 'osm', now())
          returning id""")
        a, b, c, d = [str(x[0]) for x in cur.fetchall()]
        cur.execute("insert into app.spot_overlay (spot_id, name) values (%s, 'Autokemp Testov'), (%s, 'ATC Testov - recepce'), (%s, 'Kemp U Lesa')", (a, d, c))
        cur.execute("update spots set is_demo = false where id in (%s, %s, %s, %s)", (a, b, c, d))
    dry = _q(db, "select app.auto_merge_duplicates(true)")
    assert dry["merged"] >= 1
    _q(db, "select app.auto_merge_duplicates(false)")
    st = dict((str(i), r) for i, r in db.execute("select id, redirect_to from spots where id in (%s, %s, %s, %s)", (a, b, c, d)).fetchall())
    assert str(st[b]) == a            # bezejmenné stání uvnitř kempu -> kemp
    assert st[a] is None and st[c] is None and st[d] is None   # Testov vs U Lesa jsou daleko od sebe / jiné názvy


def test_trip_share(user, anon):
    line = [[14.43, 50.07], [16.6, 49.19]]
    r = user.rpc("api_save_trip", p_id=None, p_name="Sdílená", p_from=Jsonb({"label": "A", "lon": 14.43, "lat": 50.07}),
                 p_to=Jsonb({"label": "B", "lon": 16.6, "lat": 49.19}), p_line=line, p_km=200, p_minutes=120,
                 p_by_vehicle=False, p_buffer_km=5, p_stops=[])
    tok = user.rpc("api_share_trip", p_id=str(r["id"]))["token"]
    t = anon.rpc("api_shared_trip", p_token=tok)
    assert t["name"] == "Sdílená" and len(t["coords"]) == 2
    user.rpc("api_share_trip", p_id=str(r["id"]), p_on=False)
    with pytest.raises(Exception):
        anon.rpc("api_shared_trip", p_token=tok)
    user.rpc("api_delete_trip", p_id=str(r["id"]))


def test_user_photos(db, user, anon):
    sid = spot_id(anon, "DEMO Kemp 1")
    path = f"inbox/{sid}/33333333-3333-3333-3333-333333333333.jpg"
    with pytest.raises(psycopg.errors.InsufficientPrivilege):
        anon.rpc("api_add_photo", p_spot_id=sid, p_path=path, p_category="pitch")
    with pytest.raises(psycopg.errors.InvalidParameterValue):
        user.rpc("api_add_photo", p_spot_id=sid, p_path="inbox/jinde/x.jpg", p_category="pitch")
    pid = user.rpc("api_add_photo", p_spot_id=sid, p_path=path, p_category="pitch", p_caption="Rovné stání")["id"]
    assert "photos" not in (anon.rpc("api_spot_detail", p_id=sid)["info"] or {})
    with db.cursor() as cur:
        cur.execute("update profiles set role = 'admin' where id = %s", (USER,))
    try:
        assert any(p["id"] == pid for p in user.rpc("api_admin_photos"))
        assert user.rpc("api_admin_stats")["pending"]["photos"] >= 1
        user.rpc("api_admin_decide", p_kind="photo", p_id=str(pid), p_approve=True)
        assert any(p["path"] == path for p in anon.rpc("api_spot_detail", p_id=sid)["info"]["photos"])
    finally:
        with db.cursor() as cur:
            cur.execute("update profiles set role = 'user' where id = %s", (USER,))


def test_vehicle_facts_trust(db, anon):
    sid = spot_id(anon, "DEMO Kemp 1")
    with db.cursor() as cur:
        cur.execute("select app.vehicle_add(%s, 'max_length_m', 12, null, 'ai_web', null, 'test', 'ai_web', 'approved')", (sid,))
        cur.execute("select app.vehicle_add(%s, 'max_length_m', 10, null, 'operator', null, 'test', 'operator_form', 'approved')", (sid,))
        cur.execute("select app.vehicle_add(%s, 'max_length_m', 12, null, 'ai_web', null, 'test', 'ai_web', 'approved')", (sid,))
        cur.execute("select value_num, source_kind from app.vehicle_best where spot_id = %s and field = 'max_length_m'", (sid,))
        v, src = cur.fetchone()
        assert float(v) == 10 and src == "operator"
        cur.execute("select count(*) from app.vehicle_facts where spot_id = %s and method <> 'layer_seed'", (sid,))
        assert cur.fetchone()[0] == 2  # duplicitní údaj se neuložil znovu
        cur.execute("select count(*) from app.vehicle_conflicts where spot_id = %s", (sid,))
        assert cur.fetchone()[0] >= 1
    d = anon.rpc("api_spot_detail", p_id=sid)
    assert float(d["max_length_m"]) == 10
    assert d["info"]["vehicle"]["max_length_m"]["src"] == "operator"
