"""Stavba WHERE podmínek pro vyhledávání míst (zadání 4.3) s opravami z docs/ROZHODNUTI.md."""
from __future__ import annotations

from dataclasses import dataclass, field
from decimal import Decimal

from fastapi import HTTPException, Query

from .config import settings

SERVICES = {
    "water": "svc_ok(water)",
    "dump_station": "svc_ok(dump_station)",
    "electricity": "svc_ok(electricity)",
    "laundry": "svc_ok(laundry)",
    # UI má jeden přepínač „sociálka“, data drží toalety a sprchy zvlášť (6.6)
    "sanitary": "(svc_ok(toilets) or svc_ok(showers))",
}

LEGALITY_MODES = {
    # přespání povoleno (ověřené i podle OSM tagu)
    "allowed": ("overnight_allowed", "osm_hint"),
    # VÝCHOZÍ: povolené + neznámé (šedě). Viz ROZHODNUTI.md bod 5 – jinak by byla mapa na startu prázdná.
    "allowed_or_unknown": ("overnight_allowed", "osm_hint", "unknown"),
    # vše kromě zakázaných
    "all": ("overnight_allowed", "osm_hint", "unknown", "day_only"),
}


@dataclass
class Vehicle:
    type: str | None = None             # motorhome | van | car_trailer | other
    length: Decimal | None = None
    trailer_length: Decimal | None = None
    combined_length: Decimal | None = None
    height: Decimal | None = None
    width: Decimal | None = None
    weight: Decimal | None = None

    @property
    def needed_length(self) -> Decimal | None:
        """Délka, podle které se filtruje maxlength. U soupravy celková délka. (oprava rozporu č. 2)"""
        if self.combined_length:
            return self.combined_length
        if self.length and self.trailer_length:
            return self.length + self.trailer_length
        return self.length

    @property
    def is_trailer(self) -> bool:
        return self.type == "car_trailer"

    @property
    def empty(self) -> bool:
        return not any([self.type, self.needed_length, self.height, self.width, self.weight])


def vehicle_params(
    veh_type: str | None = Query(None, pattern="^(motorhome|van|car_trailer|other)$"),
    veh_length: Decimal | None = Query(None, gt=0, le=30),
    trailer_length: Decimal | None = Query(None, gt=0, le=20),
    combined_length: Decimal | None = Query(None, gt=0, le=30),
    veh_height: Decimal | None = Query(None, gt=0, le=6),
    veh_width: Decimal | None = Query(None, gt=0, le=4),
    veh_weight: Decimal | None = Query(None, gt=0, le=60),
) -> Vehicle:
    return Vehicle(veh_type, veh_length, trailer_length, combined_length, veh_height, veh_width, veh_weight)


@dataclass
class Where:
    clauses: list[str] = field(default_factory=list)
    params: list = field(default_factory=list)

    def p(self, value) -> str:
        self.params.append(value)
        return f"${len(self.params)}"

    def add(self, clause: str) -> None:
        self.clauses.append(clause)

    def sql(self) -> str:
        return " and ".join(f"({c})" for c in self.clauses) or "true"


def vehicle_fit_expr(w: Where, v: Vehicle) -> str:
    """SQL výraz: 2 = určitě se vejde, 1 = limit neznámý, 0 = nevejde se / nesmí."""
    if v.empty:
        return "1"
    hard_no: list[str] = []      # něco, co víme, že nesedí
    unknown: list[str] = []      # něco, co nevíme
    for col, val in (("max_length_m", v.needed_length), ("max_height_m", v.height),
                     ("max_width_m", v.width), ("max_weight_t", v.weight)):
        if val is None:
            continue
        ph = w.p(val)
        hard_no.append(f"({col} is not null and {col} < {ph})")
        unknown.append(f"{col} is null")
    if v.is_trailer:
        hard_no.append("allows_caravan = 'no'")
        unknown.append("allows_caravan = 'unknown'")
    elif v.type in ("motorhome", "van"):
        hard_no.append("allows_motorhome = 'no'")
        unknown.append("allows_motorhome = 'unknown'")
    if not hard_no:
        return "1"
    return (f"case when {' or '.join(hard_no)} then 0 "
            f"when {' or '.join(unknown) or 'false'} then 1 else 2 end")


def parse_bbox(bbox: str) -> tuple[float, float, float, float]:
    try:
        a, b, c, d = (float(x) for x in bbox.split(","))
    except ValueError:
        raise HTTPException(400, "bbox musí být minLon,minLat,maxLon,maxLat")
    if not (-180 <= a < c <= 180 and -90 <= b < d <= 90):
        raise HTTPException(400, "Neplatný bbox.")
    if (c - a) * (d - b) > settings.max_bbox_deg2:
        raise HTTPException(400, "Výřez je příliš velký. Přibližte mapu, nebo použijte offline balíček.")
    return a, b, c, d
