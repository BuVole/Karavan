"""Převod OSM tagů na atributy vrstvy osm.objects a na hypotézu legality (zadání 5.3 a 7.1)."""
from __future__ import annotations

import re
from dataclasses import dataclass, field
from decimal import Decimal

YES = {"yes", "designated", "permissive", "true", "1"}
NO = {"no", "false", "0", "private"}

_num = re.compile(r"^\s*([0-9]+(?:[.,][0-9]+)?)\s*([a-zA-Z'\"]*)\s*$")
_feet_in = re.compile(r"^\s*(\d+)'\s*(?:(\d+)\")?\s*$")


def parse_length_m(v: str | None) -> Decimal | None:
    """'7.5', '7,5 m', "12'6\"" -> metry. Nesmyslné hodnoty -> None."""
    if not v:
        return None
    m = _feet_in.match(v)
    if m:
        return round(Decimal(int(m[1]) * 0.3048 + int(m[2] or 0) * 0.0254), 2)
    m = _num.match(v)
    if not m:
        return None
    n = Decimal(m[1].replace(",", "."))
    unit = m[2].lower()
    if unit in ("", "m"):
        return n
    if unit == "ft":
        return round(n * Decimal("0.3048"), 2)
    return None


def parse_weight_t(v: str | None) -> Decimal | None:
    if not v:
        return None
    m = _num.match(v)
    if not m:
        return None
    n = Decimal(m[1].replace(",", "."))
    unit = m[2].lower()
    if unit in ("", "t"):
        return n
    if unit == "kg":
        return n / 1000
    return None


def parse_maxstay_hours(v: str | None) -> int | None:
    """'24 hours', '2 days', '1 day', '3h' -> hodiny. 'unlimited' a nečitelné -> None."""
    if not v:
        return None
    # Jednotka je povinná: hodnota bez jednotky je v OSM nejednoznačná (často minuty), proto ji ignorujeme.
    m = re.match(r"^\s*(\d+(?:[.,]\d+)?)\s*(h|hours?|d|days?|weeks?|w)\s*$", v.lower())
    if not m:
        return None
    n = float(m[1].replace(",", "."))
    unit = m[2][0]
    return int(n * {"h": 1, "d": 24, "w": 168}[unit])


def tri(v: str | None) -> str:
    if v is None:
        return "unknown"
    v = v.lower()
    if v in YES:
        return "yes"
    if v in NO:
        return "no"
    return "unknown"


def svc(*values: str | None) -> str:
    """První známá hodnota z více tagů. 'customers' -> customers_only."""
    for v in values:
        if v is None:
            continue
        v = v.lower()
        if v in ("customers", "customers_only"):
            return "customers_only"
        t = tri(v)
        if t != "unknown":
            return t
        # např. power_supply=schuko, water_point=drinking -> existuje
        if v not in ("unknown", ""):
            return "yes"
    return "unknown"


@dataclass
class Parsed:
    kind: str
    attrs: dict = field(default_factory=dict)
    legality: str = "unknown"          # hypotéza z tagu, nikdy ne "ověřeno"
    legality_note: str | None = None
    gone: bool = False                 # disused / abandoned -> archivovat


def classify(tags: dict[str, str]) -> str | None:
    """Vrací spot_kind, nebo None, pokud objekt není kandidát (5.3)."""
    if tags.get("tourism") == "caravan_site":
        return "caravan_site"
    if tags.get("tourism") == "camp_site":
        return "campsite"
    if tags.get("amenity") == "sanitary_dump_station":
        return "dump_station"
    if tags.get("amenity") == "parking":
        # Jen parkoviště výslovně pro obytné vozy / přenocování. Samotné maxstay nestačí:
        # v datech to byla hlavně městská parkoviště (ROZHODNUTI.md bod 13).
        if (
            tags.get("motorhome") in ("yes", "designated")
            or tags.get("overnight") == "yes"
            or tags.get("motorhome_stopover") == "yes"
        ):
            return "parking"
    # doplnění vody (ROZHODNUTI.md bod 17)
    # water_point je v ČR často obyčejný kohoutek (hřbitov, obec). Bereme jen pitnou vodu;
    # blízkost kempu / výlevky (300 m) hlídá už dotaz do Overpassu (ROZHODNUTI.md bod 21).
    if tags.get("amenity") == "water_point" and tags.get("drinking_water") != "no":
        return "service_only"
    if tags.get("amenity") == "drinking_water" and (
        tags.get("motorhome") in ("yes", "designated") or tags.get("caravans") in ("yes", "designated")
    ):
        return "service_only"
    return None


def parse(tags: dict[str, str]) -> Parsed | None:
    kind = classify(tags)
    gone = any(k.startswith(("disused:", "abandoned:", "was:")) for k in tags) or tags.get("disused") == "yes"
    if kind is None and not gone:
        return None
    kind = kind or "other"

    fee_tag = (tags.get("fee") or tags.get("charge") and "yes" or "").lower()
    fee = {"yes": "paid", "no": "free"}.get(fee_tag, "conditional" if fee_tag else "unknown")
    if tags.get("charge"):
        price_note = tags["charge"]
    else:
        price_note = None

    caravans = tags.get("caravans")
    motorhome = tags.get("motorhome")
    allows_motorhome = tri(motorhome)
    allows_caravan = tri(caravans)
    if kind == "caravan_site" and allows_motorhome == "unknown":
        allows_motorhome = "yes"  # caravan_site je per definici pro obytné vozy (OSM wiki)

    attrs = {
        "name": tags.get("name") or tags.get("name:cs"),
        "allows_motorhome": allows_motorhome,
        "allows_caravan": allows_caravan,
        "max_length_m": parse_length_m(tags.get("maxlength")),
        "max_height_m": parse_length_m(tags.get("maxheight")),
        "max_width_m": parse_length_m(tags.get("maxwidth")),
        "max_weight_t": parse_weight_t(tags.get("maxweight")),
        "maxstay_hours": parse_maxstay_hours(tags.get("maxstay")),
        "fee": fee,
        "price_note": price_note,
        "opening_hours": tags.get("opening_hours"),
        "water": "yes" if tags.get("amenity") in ("water_point", "drinking_water")
        else svc(tags.get("drinking_water"), tags.get("water_point"), tags.get("water")),
        "dump_station": "yes" if kind == "dump_station" else svc(tags.get("sanitary_dump_station")),
        "electricity": svc(tags.get("power_supply")),
        "laundry": svc(tags.get("washing_machine"), tags.get("laundry")),
        "toilets": svc(tags.get("toilets")),
        "showers": svc(tags.get("shower"), tags.get("showers")),
        "wifi": svc(tags.get("internet_access") if tags.get("internet_access") != "no" else "no"),
        "waste_bins": svc(tags.get("waste_disposal")),
        "shop": svc(tags.get("shop")),
        "pets": svc(tags.get("dog")),
    }

    # Legalita: jen hypotéza z tagu (7.1). Parkoviště bez explicitního tagu nikdy overnight_allowed.
    legality, note = "unknown", None
    if tags.get("overnight") == "no":
        legality, note = "day_only", "OSM: overnight=no"
    elif kind == "caravan_site":
        legality, note = "overnight_allowed", "OSM: tourism=caravan_site"
    elif kind == "parking" and (tags.get("overnight") == "yes" or tags.get("motorhome_stopover") == "yes"):
        legality, note = "overnight_allowed", "OSM: overnight/motorhome_stopover=yes"
    elif kind == "campsite" and (caravans in YES or motorhome in YES):
        legality, note = "overnight_allowed", "OSM: kemp s caravans/motorhome=yes"

    return Parsed(kind=kind, attrs=attrs, legality=legality, legality_note=note, gone=gone)
