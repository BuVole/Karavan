from decimal import Decimal

from app.osm_tags import parse, parse_length_m, parse_maxstay_hours, parse_weight_t


def test_length_parsing():
    assert parse_length_m("7.5") == Decimal("7.5")
    assert parse_length_m("7,5 m") == Decimal("7.5")
    assert parse_length_m("12'6\"") == Decimal("3.81")
    assert parse_length_m("nesmysl") is None
    assert parse_weight_t("3500 kg") == Decimal("3.5")
    assert parse_maxstay_hours("2 days") == 48
    assert parse_maxstay_hours("unlimited") is None
    assert parse_maxstay_hours("180") is None          # bez jednotky = nejednoznačné


def test_parking_with_only_maxstay_is_not_candidate():
    assert parse({"amenity": "parking", "maxstay": "24 hours"}) is None


def test_plain_parking_is_not_candidate():
    assert parse({"amenity": "parking"}) is None


def test_parking_never_overnight_without_explicit_tag():
    # 7.1: parkoviště bez overnight / motorhome_stopover nedostane overnight_allowed
    p = parse({"amenity": "parking", "motorhome": "yes"})
    assert p.kind == "parking" and p.legality == "unknown"


def test_parking_overnight_no_is_day_only():
    assert parse({"amenity": "parking", "motorhome": "yes", "overnight": "no"}).legality == "day_only"


def test_caravan_site_is_only_hypothesis():
    p = parse({"tourism": "caravan_site"})
    assert p.legality == "overnight_allowed" and p.attrs["allows_motorhome"] == "yes"


def test_campsite_tents_only_unknown():
    p = parse({"tourism": "camp_site", "caravans": "no"})
    assert p.legality == "unknown" and p.attrs["allows_caravan"] == "no"


def test_services():
    p = parse({"tourism": "camp_site", "shower": "customers", "power_supply": "cee_blue", "toilets": "no"})
    assert p.attrs["showers"] == "customers_only"
    assert p.attrs["electricity"] == "yes"
    assert p.attrs["toilets"] == "no"


def test_disused_is_gone():
    assert parse({"disused:tourism": "camp_site"}).gone


def test_water_point_is_service():
    p = parse({"amenity": "water_point", "name": "Voda pro karavany"})
    assert p.kind == "service_only" and p.attrs["water"] == "yes"


def test_drinking_water_only_for_motorhomes():
    assert parse({"amenity": "drinking_water"}) is None
    assert parse({"amenity": "drinking_water", "motorhome": "yes"}).kind == "service_only"


def test_non_potable_water_point_skipped():
    assert parse({"amenity": "water_point", "drinking_water": "no"}) is None
