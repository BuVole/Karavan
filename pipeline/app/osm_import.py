"""Import OSM kandidátů do vrstvy osm.* (zadání 7.1) a návrhy duplicit (7.2).

Zdroj je Overpass JSON (`out center tags meta`). Běží na serveru podle plánu.
Nikdy neimportujte z cizích komerčních databází stání (zadání 5.1).

  python -m app.osm_import --region cz --overpass-file data.json
  python -m app.osm_import --region cz --overpass-url https://overpass-api.de/api/interpreter --query ../importer/overpass_cz.ql
"""
from __future__ import annotations

import argparse
import asyncio
import json
import urllib.request
from datetime import datetime
from pathlib import Path

import asyncpg

from .config import settings
from .osm_tags import parse

ATTR_COLS = [
    "name", "allows_motorhome", "allows_caravan", "max_length_m", "max_height_m", "max_width_m",
    "max_weight_t", "maxstay_hours", "fee", "price_note", "opening_hours", "water", "dump_station",
    "electricity", "laundry", "toilets", "showers", "wifi", "waste_bins", "shop", "pets",
]


def _point(el: dict) -> tuple[float, float] | None:
    if el["type"] == "node":
        return el["lon"], el["lat"]
    c = el.get("center")
    return (c["lon"], c["lat"]) if c else None


async def import_elements(conn: asyncpg.Connection, elements: list[dict], region: str, demo: bool = False) -> dict:
    await conn.execute("set search_path = public, extensions")
    stats = {"seen": 0, "skipped": 0, "new_spots": 0, "updated": 0, "gone": 0, "archived_spots": 0}
    run_id = await conn.fetchval(
        "insert into import_runs(source, region) values ('osm', $1) returning id", region
    )

    for el in elements:
        tags = el.get("tags") or {}
        p = parse(tags)
        pt = _point(el)
        if p is None or pt is None:
            stats["skipped"] += 1
            continue
        stats["seen"] += 1
        ts = el.get("timestamp")
        ts = datetime.fromisoformat(ts.replace("Z", "+00:00")) if ts else None
        cols = ", ".join(ATTR_COLS)
        params = [p.attrs[c] for c in ATTR_COLS]
        n = len(ATTR_COLS)
        row = await conn.fetchrow(
            f"""
            insert into osm.objects (osm_type, osm_id, geom, tags, osm_version, osm_timestamp, region,
                                     last_seen_at, last_import_run, gone_at, {cols})
            values ($1, $2, st_setsrid(st_makepoint($3, $4), 4326)::geography, $5, $6, $7, $8,
                    now(), $10, case when $9 then now() end,
                    {", ".join(f"${i + 11}" for i in range(n))})
            on conflict (osm_type, osm_id) do update set
              geom = excluded.geom, tags = excluded.tags, osm_version = excluded.osm_version,
              osm_timestamp = excluded.osm_timestamp, region = excluded.region,
              last_seen_at = now(), last_import_run = $10, gone_at = case when $9 then coalesce(osm.objects.gone_at, now()) end,
              {", ".join(f"{c} = excluded.{c}" for c in ATTR_COLS)}
            returning spot_id, (xmax = 0) as inserted
            """,
            el["type"], el["id"], pt[0], pt[1], json.dumps(tags), el.get("version"), ts, region,
            p.gone, run_id, *params,
        )
        spot_id = row["spot_id"]
        ext = f"{el['type']}/{el['id']}"

        if p.gone:
            stats["gone"] += 1
            continue

        if spot_id is None:
            spot_id = await conn.fetchval(
                """insert into spots (status, spot_kind, geom, country_code, primary_source_kind, is_demo, published_at)
                   values ('published', $1, st_setsrid(st_makepoint($2,$3),4326)::geography, $4, 'osm', $5, now())
                   returning id""",
                p.kind, pt[0], pt[1], region[:2].upper(), demo,
            )
            await conn.execute(
                "update osm.objects set spot_id = $1 where osm_type = $2 and osm_id = $3", spot_id, el["type"], el["id"]
            )
            await conn.execute(
                """insert into spot_sources (spot_id, source_kind, source_name, external_id, source_url, license, raw_payload)
                   values ($1, 'osm', 'OpenStreetMap', $2, $3, 'ODbL-1.0', $4)""",
                spot_id, ext, f"https://www.openstreetmap.org/{ext}", json.dumps(tags),
            )
            await conn.execute(
                """insert into app.spot_legality (spot_id, status, basis, note, verified_by_system)
                   values ($1, $2, $3, $4, true)""",
                spot_id, p.legality, "osm_tag" if p.legality != "unknown" else None, p.legality_note,
            )
            stats["new_spots"] += 1
        else:
            stats["updated"] += 1
            # Objekt se v OSM vrátil -> archivovaný pin znovu zveřejnit (ne stažený / zamítnutý)
            back = await conn.fetchval(
                "update spots set status = 'published', updated_at = now() where id = $1 and status = 'archived' returning id",
                spot_id,
            )
            if back:
                await _audit(conn, "republish_osm_back", spot_id, {"status": "archived"}, {"status": "published"})
            await conn.execute(
                "update spot_sources set raw_payload = $1, imported_at = now() where source_kind='osm' and external_id = $2",
                json.dumps(tags), ext,
            )
            # Hypotézu z tagu přepíšeme jen tehdy, když aktuální legalita pochází z tagu.
            # Redakční / ověřený stav import nikdy nemění.
            cur = await conn.fetchrow(
                "select id, status, basis from app.spot_legality where spot_id = $1 and is_current", spot_id
            )
            if cur and (cur["basis"] in (None, "osm_tag")) and cur["status"] != p.legality:
                await conn.execute("update app.spot_legality set is_current = false where id = $1", cur["id"])
                await conn.execute(
                    """insert into app.spot_legality (spot_id, status, basis, note, verified_by_system)
                       values ($1, $2, $3, $4, true)""",
                    spot_id, p.legality, "osm_tag" if p.legality != "unknown" else None, p.legality_note,
                )
                await _audit(conn, "legality_from_osm", spot_id, {"status": cur["status"]}, {"status": p.legality})

    # Objekty regionu, které v tomto běhu nepřišly, nebo jsou disused -> gone (7.1)
    missing = await conn.fetch(
        """update osm.objects set gone_at = now()
           where region = $1 and gone_at is null and last_import_run is distinct from $2
           returning spot_id""",
        region, run_id,
    )
    stats["gone"] += len(missing)

    # Spoty, kterým nezbyl žádný živý zdroj, archivovat. Nesmí zůstat jako živý pin.
    archived = await conn.fetch(
        """update spots s set status = 'archived', updated_at = now()
           where s.status = 'published' and s.primary_source_kind = 'osm'
             and exists (select 1 from osm.objects o where o.spot_id = s.id)
             and not exists (select 1 from osm.objects o where o.spot_id = s.id and o.gone_at is null)
             and not exists (select 1 from partner.listings l where l.spot_id = s.id)
             and not exists (select 1 from app.spot_overlay ov where ov.spot_id = s.id)
           returning s.id"""
    )
    for r in archived:
        await _audit(conn, "archive_osm_gone", r["id"], {"status": "published"}, {"status": "archived"})
    stats["archived_spots"] = len(archived)

    stats["dedup_candidates"] = await suggest_duplicates(conn)
    await conn.execute(
        "update import_runs set finished_at = now(), stats = $2 where id = $1", run_id, json.dumps(stats)
    )
    return stats


async def suggest_duplicates(conn: asyncpg.Connection) -> int:
    """Jen NAVRHUJE páry (7.2). Slučuje moderátor."""
    res = await conn.execute(
        """
        insert into dedup_candidates (spot_a, spot_b, distance_m, name_sim, reason)
        select a.id, b.id, round(st_distance(a.geom, b.geom)::numeric, 1),
               similarity(unaccent(coalesce(a.name,'')), unaccent(coalesce(b.name,''))),
               'distance+kind'
        from spot_effective a
        join spot_effective b on a.id < b.id
          and st_dwithin(a.geom, b.geom,
                case when 'dump_station' in (a.spot_kind, b.spot_kind) then 40
                     when a.spot_kind = 'campsite' and b.spot_kind = 'campsite' then 150
                     else 75 end)
        where a.status = 'published' and b.status = 'published'
          and (a.spot_kind = b.spot_kind or 'other' in (a.spot_kind, b.spot_kind)
               or (a.spot_kind in ('campsite','caravan_site') and b.spot_kind in ('campsite','caravan_site')))
          and (a.name is null or b.name is null
               or similarity(unaccent(a.name), unaccent(b.name)) > 0.4)
        on conflict (spot_a, spot_b) do nothing
        """
    )
    return int(res.split()[-1])


async def _audit(conn, action, object_id, old, new):
    await conn.execute(
        """insert into audit_log (actor_system, action, object_type, object_id, old_value, new_value)
           values ('osm_import', $1, 'spot', $2, $3, $4)""",
        action, object_id, json.dumps(old), json.dumps(new),
    )


def load_overpass(file: str | None, url: str | None, query: str | None) -> list[dict]:
    if file:
        return json.loads(Path(file).read_text())["elements"]
    q = Path(query).read_text()
    req = urllib.request.Request(url, data=q.encode(), headers={"User-Agent": "stani-import/0.1 (kontakt v README)"})
    with urllib.request.urlopen(req, timeout=600) as r:
        return json.loads(r.read())["elements"]


async def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--region", required=True, help="např. cz, sk, at")
    ap.add_argument("--overpass-file")
    ap.add_argument("--overpass-url")
    ap.add_argument("--query", default=str(Path(__file__).resolve().parents[2] / "importer" / "overpass_cz.ql"))
    ap.add_argument("--demo", action="store_true", help="označit spoty jako demo (vývojová data)")
    a = ap.parse_args()
    elements = load_overpass(a.overpass_file, a.overpass_url, a.query)
    # statement_cache_size=0: kompatibilní se Supabase poolerem (PgBouncer)
    conn = await asyncpg.connect(settings.database_url, statement_cache_size=0)
    try:
        await conn.execute("set search_path = public, extensions")
        async with conn.transaction():
            stats = await import_elements(conn, elements, a.region, demo=a.demo)
    finally:
        await conn.close()
    print(json.dumps(stats, ensure_ascii=False))


if __name__ == "__main__":
    asyncio.run(main())
