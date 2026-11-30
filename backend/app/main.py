"""HTTP API /v1 (zadání 4.2). Fáze 0: veřejné čtení. Zápisy (účty, hlášení) přijdou ve fázi 1."""
from __future__ import annotations

import json
from contextlib import asynccontextmanager
from datetime import datetime, timezone
from decimal import Decimal
from typing import Annotated
from uuid import UUID

import asyncpg
from fastapi import Depends, FastAPI, HTTPException, Query, Request
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import RedirectResponse, StreamingResponse

from .config import settings
from .filters import LEGALITY_MODES, SERVICES, Vehicle, Where, parse_bbox, vehicle_fit_expr, vehicle_params

DISCLAIMER = "Toto není úřední povolení. Před přespáním zkontrolujte značky a pravidla místa."
ATTRIBUTION = {
    "text": "Mapová data © OpenStreetMap contributors, dostupná pod ODbL.",
    "url": "https://www.openstreetmap.org/copyright",
}
SERVICE_COLS = ["water", "dump_station", "electricity", "laundry", "toilets", "showers"]
SERVICE_CS = {"water": "voda", "dump_station": "výlevka", "electricity": "elektřina",
              "laundry": "prádelna", "toilets": "toalety", "showers": "sprchy"}
LIST_COLS = f"""
  id, name, spot_kind, st_x(geom::geometry) as lon, st_y(geom::geometry) as lat,
  legality_display, legality_verified_at, freshness_score, freshness_at, fee, is_demo,
  {", ".join(SERVICE_COLS)},
  (select count(*) from app.occupancy_reports o where o.spot_id = e.id and o.state = 'full' and o.expires_at > now())::int as full_reports
"""


@asynccontextmanager
async def lifespan(app: FastAPI):
    app.state.pool = await asyncpg.create_pool(settings.database_url, min_size=1, max_size=10)
    yield
    await app.state.pool.close()


app = FastAPI(title="Stání API", version="0.1.0", lifespan=lifespan)
app.add_middleware(CORSMiddleware, allow_origins=list(settings.cors_origins), allow_methods=["GET", "POST"],
                   allow_headers=["*"])


async def db(request: Request):
    async with request.app.state.pool.acquire() as conn:
        yield conn


Conn = Annotated[asyncpg.Connection, Depends(db)]


def _row(r: asyncpg.Record) -> dict:
    out = {}
    for k, v in dict(r).items():
        if isinstance(v, Decimal):
            v = float(v)
        out[k] = v
    return out


def _search_where(
    w: Where, *, services: list[str], legality: str, show_forbidden: bool, kinds: list[str] | None
) -> None:
    w.add("status = 'published'")
    for s in services:
        if s not in SERVICES:
            raise HTTPException(400, f"Neznámá služba: {s}. Povolené: {', '.join(SERVICES)}")
        w.add(SERVICES[s])
    allowed = list(LEGALITY_MODES[legality])
    if show_forbidden:
        allowed.append("forbidden")
    w.add(f"legality_display = any({w.p(allowed)}::text[])")
    if kinds:
        w.add(f"spot_kind::text = any({w.p(kinds)}::text[])")


@app.get("/v1/health")
async def health(conn: Conn):
    return {"ok": await conn.fetchval("select 1") == 1}


@app.get("/v1/spots")
async def search_spots(
    conn: Conn,
    vehicle: Annotated[Vehicle, Depends(vehicle_params)],
    bbox: str | None = Query(None, description="minLon,minLat,maxLon,maxLat"),
    lat: float | None = Query(None, ge=-90, le=90),
    lon: float | None = Query(None, ge=-180, le=180),
    radius_km: float = Query(25, gt=0),
    services: str = Query("", description="čárkami: water,dump_station,electricity,laundry,sanitary"),
    legality: str = Query("allowed_or_unknown", pattern="^(allowed|allowed_or_unknown|all)$"),
    show_forbidden: bool = False,
    fit: str = Query("soft", pattern="^(soft|strict)$",
                     description="strict = jen místa, kam se určitě vejdu (vylučuje neznámé limity)"),
    kinds: str | None = None,
    sort: str = Query("distance", pattern="^(distance|freshness)$"),
    limit: int = Query(200, ge=1),
    offset: int = Query(0, ge=0),
):
    if limit > settings.max_limit:
        raise HTTPException(400, f"limit max {settings.max_limit}")
    w = Where()
    _search_where(w, services=[s for s in services.split(",") if s], legality=legality,
                  show_forbidden=show_forbidden, kinds=kinds.split(",") if kinds else None)

    if lat is not None and lon is not None:
        if radius_km > settings.max_radius_km:
            raise HTTPException(400, f"Okruh max {settings.max_radius_km:g} km.")
        pt = f"st_setsrid(st_makepoint({w.p(lon)}, {w.p(lat)}), 4326)::geography"
        w.add(f"st_dwithin(geom, {pt}, {w.p(radius_km * 1000)})")
        dist = f"st_distance(geom, {pt})"
    elif bbox:
        a, b, c, d = parse_bbox(bbox)
        w.add(f"geom && st_makeenvelope({w.p(a)}, {w.p(b)}, {w.p(c)}, {w.p(d)}, 4326)::geography")
        dist = "null::float"
    else:
        raise HTTPException(400, "Zadejte bbox, nebo lat+lon.")

    fit_expr = vehicle_fit_expr(w, vehicle)
    min_fit = 2 if fit == "strict" else 1
    order = "vehicle_fit desc, distance_m nulls last, freshness_score desc" if sort == "distance" \
        else "vehicle_fit desc, freshness_score desc, distance_m nulls last"
    sql = f"""
      select * from (
        select {LIST_COLS}, {dist} as distance_m, {fit_expr} as vehicle_fit
        from spot_effective e where {w.sql()}
      ) x where vehicle_fit >= {min_fit}
      order by {order}
      limit {w.p(limit + 1)} offset {w.p(offset)}
    """
    rows = [_row(r) for r in await conn.fetch(sql, *w.params)]
    has_more = len(rows) > limit
    return {"items": rows[:limit], "has_more": has_more, "attribution": ATTRIBUTION}


async def _spot_or_redirect(conn: asyncpg.Connection, spot_id: UUID, suffix: str = ""):
    r = await conn.fetchrow("select * from spot_effective where id = $1", spot_id)
    if r is None or r["status"] in ("draft", "in_review", "rejected", "taken_down"):
        raise HTTPException(404, "Místo nenalezeno.")
    if r["redirect_to"]:
        # po sloučení duplicit (7.2)
        return RedirectResponse(f"/v1/spots/{r['redirect_to']}{suffix}", status_code=308)
    return r


def _cs(x) -> str:
    """Číslo česky: 10.2 -> '10,2'."""
    return f"{float(x):g}".replace(".", ",")


def _vehicle_comparison(s: dict, v: Vehicle) -> list[str]:
    msgs = []
    L = v.needed_length
    label = "vaše souprava" if v.is_trailer else "váš vůz"
    for val, col, what in ((L, "max_length_m", "délka"), (v.height, "max_height_m", "výška"),
                           (v.width, "max_width_m", "šířka"), (v.weight, "max_weight_t", "hmotnost")):
        if val is None:
            continue
        unit = "t" if col == "max_weight_t" else "m"
        lim = s.get(col)
        if lim is None:
            msgs.append(f"{what.capitalize()}: limit neznámý.")
        elif float(val) > lim:
            msgs.append(f"{what.capitalize()}: {label} {_cs(val)} {unit}, limit {_cs(lim)} {unit}, pravděpodobně se nevejde.")
        else:
            msgs.append(f"{what.capitalize()}: {label} {_cs(val)} {unit}, limit {_cs(lim)} {unit}, vejde se.")
    if v.is_trailer and s.get("allows_caravan") == "no":
        msgs.append("Karavan za autem zde není povolen.")
    elif v.is_trailer and s.get("allows_caravan") == "unknown":
        msgs.append("Není známo, zda je povolen karavan za autem.")
    return msgs


@app.get("/v1/spots/{spot_id}")
async def spot_detail(
    spot_id: UUID, conn: Conn, vehicle: Annotated[Vehicle, Depends(vehicle_params)], all_reviews: bool = False
):
    r = await _spot_or_redirect(conn, spot_id)
    if isinstance(r, RedirectResponse):
        return r
    s = _row(r)
    s["lon"], s["lat"] = await conn.fetchrow(
        "select st_x(geom::geometry), st_y(geom::geometry) from spots where id = $1", spot_id
    )
    s.pop("geom", None)
    # provenance: pole -> zdroj (osm / partner / editorial)
    field_sources = {k[:-4]: s.pop(k) for k in list(s) if k.endswith("_src")}
    sources = [_row(x) for x in await conn.fetch(
        """select source_kind, source_name, external_id, source_url, license, imported_at
           from spot_sources where spot_id = $1 and revoked_at is null order by source_kind""", spot_id)]
    occ = [_row(x) for x in await conn.fetch(
        """select state, count(*)::int as n, max(created_at) as last_at from app.occupancy_reports
           where spot_id = $1 and expires_at > now() group by state order by n desc""", spot_id)]
    safety = [_row(x) for x in await conn.fetch(
        """select type, count(*)::int as n, max(happened_on) as last_on from app.safety_reports
           where spot_id = $1 and status = 'approved' and created_at > now() - interval '12 months'
           group by type order by n desc""", spot_id)]
    review_window = "" if all_reviews else "and r.created_at > now() - interval '12 months'"
    reviews = [_row(x) for x in await conn.fetch(
        f"""select r.id, r.rating, r.body, r.visited_on, r.created_at,
                   coalesce(u.display_name, 'smazaný uživatel') as author
            from app.reviews r left join users u on u.id = r.user_id and u.status = 'active'
            where r.spot_id = $1 and r.status = 'approved' and r.deleted_at is null {review_window}
            order by r.created_at desc limit 20""", spot_id)]
    photos = [_row(x) for x in await conn.fetch(
        """select id, storage_key, width, height, license from app.photos
           where spot_id = $1 and status = 'approved' and deleted_at is null order by created_at desc""", spot_id)]
    rules = await conn.fetchrow(
        "select title, body_md, updated_at from app.rules_pages where country_code = $1 and region is null "
        "order by updated_at desc limit 1", s["country_code"])
    return {
        **s,
        "field_sources": field_sources,
        "sources": sources,
        "occupancy_24h": occ,
        "safety_12m": safety,
        "reviews": reviews,
        "photos": photos,
        "vehicle_check": _vehicle_comparison(s, vehicle),
        "rules": dict(rules) | {"disclaimer": "Není právní rada."} if rules else None,
        "disclaimer": DISCLAIMER,
        "attribution": ATTRIBUTION,
    }


def _days_ago(ts: datetime | None, legality_display: str | None = None) -> str:
    if ts is None:
        return "podle OSM, neověřeno na místě" if legality_display == "osm_hint" else "neověřeno"
    d = (datetime.now(timezone.utc) - ts).days
    return "ověřeno dnes" if d == 0 else f"ověřeno před {d} dny" if d > 1 else "ověřeno včera"


def _difference(origin: dict, alt: dict) -> str:
    plus = [SERVICE_CS[c] for c in SERVICE_COLS if alt[c] in ("yes", "customers_only") and origin[c] not in ("yes", "customers_only")]
    minus = [SERVICE_CS[c] for c in SERVICE_COLS if origin[c] in ("yes", "customers_only") and alt[c] not in ("yes", "customers_only")]
    parts = []
    if plus:
        parts.append("navíc " + ", ".join(plus))
    if minus:
        parts.append("chybí " + ", ".join(minus))
    if alt["full_reports"]:
        parts.append("dnes hlášeno plno")
    parts.append(_days_ago(alt["legality_verified_at"] or alt["freshness_at"], alt["legality_display"]))
    s = "; ".join(parts)
    return s[0].upper() + s[1:] + "."


@app.get("/v1/spots/{spot_id}/alternatives")
async def plan_b(
    spot_id: UUID,
    conn: Conn,
    vehicle: Annotated[Vehicle, Depends(vehicle_params)],
    radius_km: float = Query(25, gt=0),
    services: str = Query(""),
    limit: int = Query(5, ge=3, le=5),
):
    """Plán B (8.3): 3–5 alternativ, stejné filtry vozidla, nikdy forbidden."""
    r = await _spot_or_redirect(conn, spot_id, "/alternatives")
    if isinstance(r, RedirectResponse):
        return r
    if radius_km > settings.max_radius_km:
        raise HTTPException(400, f"Okruh max {settings.max_radius_km:g} km.")
    origin = _row(await conn.fetchrow(f"select {LIST_COLS} from spot_effective e where id = $1", spot_id))
    w = Where()
    _search_where(w, services=[s for s in services.split(",") if s], legality="all",
                  show_forbidden=False, kinds=None)
    w.add(f"id <> {w.p(spot_id)}")
    pt = f"(select geom from spots where id = {w.p(spot_id)})"
    w.add(f"st_dwithin(geom, {pt}, {w.p(radius_km * 1000)})")
    fit_expr = vehicle_fit_expr(w, vehicle)
    # „ideálně stejné služby“ (4.2): počet služeb výchozího místa, které má i alternativa
    wanted = [c for c in SERVICE_COLS if origin[c] in ("yes", "customers_only")]
    match = " + ".join(f"svc_ok({c})::int" for c in wanted) or "0"
    rows = [_row(x) for x in await conn.fetch(f"""
      select * from (
        select {LIST_COLS}, st_distance(geom, {pt}) as distance_m, {fit_expr} as vehicle_fit,
               {match} as services_match
        from spot_effective e where {w.sql()}
      ) x where vehicle_fit >= 1
      order by (full_reports > 0), vehicle_fit desc,
               (legality_display in ('overnight_allowed','osm_hint')) desc,
               services_match desc, distance_m
      limit {w.p(limit)}""", *w.params)]
    for a in rows:
        a["difference"] = _difference(origin, a)
    msg = None
    if not rows:
        msg = f"V okruhu {radius_km:g} km nic vhodného. Zkuste okruh rozšířit."
    elif len(rows) < 3:
        msg = f"V okruhu {radius_km:g} km jen {len(rows)} možnost(i). Rozšířením okruhu najdete víc."
    return {"origin_id": str(spot_id), "radius_km": radius_km, "items": rows, "message": msg}


@app.get("/v1/rules")
async def rules(conn: Conn, country: str = Query(..., min_length=2, max_length=2)):
    rows = await conn.fetch(
        "select country_code, region, title, body_md, updated_at from app.rules_pages where country_code = $1",
        country.upper())
    return {"items": [_row(x) for x in rows], "disclaimer": "Není právní rada."}


@app.get("/v1/export/osm-derivative")
async def osm_export(request: Request):
    """Strojově čitelný export OSM vrstvy pod ODbL (5.4). Jen osm.*, nikdy partner.* ani app.*."""
    pool = request.app.state.pool

    async def gen():
        yield ('{"type":"FeatureCollection","license":"ODbL-1.0",'
               '"attribution":"© OpenStreetMap contributors","features":[')
        first = True
        async with pool.acquire() as conn:
            async with conn.transaction():
                async for r in conn.cursor(
                    """select osm_type, osm_id, st_asgeojson(geom::geometry) as g, tags
                       from osm.objects where gone_at is null order by osm_type, osm_id"""):
                    feat = {"type": "Feature", "id": f"{r['osm_type']}/{r['osm_id']}",
                            "geometry": json.loads(r["g"]), "properties": json.loads(r["tags"])}
                    yield ("" if first else ",") + json.dumps(feat, ensure_ascii=False)
                    first = False
        yield "]}"

    return StreamingResponse(gen(), media_type="application/geo+json",
                             headers={"Content-Disposition": "attachment; filename=osm-derivative.geojson"})
