"""Generuje pohled spot_effective do supabase/migrations/20261218000022_view_derived.sql.

Starší verze (20261130000002_views.sql, 20261211000008_view_merged.sql) zůstávají beze změny (už jsou nasazené).

Pohled spot_effective skládá atributy za běhu z vrstev v pořadí přednosti:
  app.spot_overlay (redakce / moderované úpravy)  >  partner.listings (jen zapnutí partneři)  >  osm.objects
  >  ai.objects (fakta dohledaná AI na webu, se zdrojem)  >  official.objects (registr ČSÚ)
U každého pole vrací i <pole>_src, aby UI ukázalo, odkud údaj je (princip provenance).
Spustit: python3 scripts/gen_views.py
"""
from pathlib import Path

NUM = ["max_length_m", "max_height_m", "max_width_m", "max_weight_t", "maxstay_hours"]
TXT = ["name", "price_note", "opening_hours"]
ENUM = {  # sloupec -> hodnota znamenající "nevím"
    "allows_motorhome": "unknown", "allows_caravan": "unknown", "fee": "unknown",
    "water": "unknown", "dump_station": "unknown", "electricity": "unknown",
    "laundry": "unknown", "toilets": "unknown", "showers": "unknown",
    "wifi": "unknown", "waste_bins": "unknown", "shop": "unknown", "pets": "unknown",
}
LAYERS = [("ov", "editorial"), ("pl", "partner"), ("oo", "osm"), ("ai", "ai"), ("rg", "official")]


# Odvozené hodnoty (poslední záchrana, když žádná vrstva nic neví), zdroj 'derived':
#  kemp / stání, kam smí karavan, bere i obytné vozy (ROZHODNUTI.md bod 26)
_CARAVAN_YES = "coalesce(" + ", ".join(f"nullif({a}.allows_caravan, 'unknown')" for a, _ in LAYERS) + ") = 'yes'"
DERIVED = {
    "allows_motorhome": f"case when {_CARAVAN_YES} and s.spot_kind in ('campsite','caravan_site','aire') then 'yes'::tri end",
}


def col(name: str, unknown: str | None) -> str:
    def val(alias):
        return f"nullif({alias}.{name}, '{unknown}')" if unknown else f"{alias}.{name}"
    parts = [val(a) for a, _ in LAYERS] + ([DERIVED[name]] if name in DERIVED else [])
    value = "coalesce(" + ", ".join(parts)
    value += f", '{unknown}')" if unknown else ")"
    srcs = [f"when {val(a)} is not null then '{k}'" for a, k in LAYERS]
    if name in DERIVED:
        srcs.append(f"when {DERIVED[name]} is not null then 'derived'")
    src = "case " + " ".join(srcs) + " end"
    return f"  {value} as {name},\n  {src} as {name}_src"


cols = [col(c, None) for c in TXT + NUM] + [col(c, u) for c, u in ENUM.items()]

TYPES = {"max_length_m": "::numeric(5,2)", "max_height_m": "::numeric(4,2)",
         "max_width_m": "::numeric(4,2)", "max_weight_t": "::numeric(5,2)"}  # zachovat typ sloupce pohledu
oo_cols = ",\n         ".join(
    [f"((array_agg(o.{c} order by o.last_seen_at desc) filter (where o.{c} is not null))[1]){TYPES.get(c, '')} as {c}"
     for c in TXT + NUM]
    + [f"(array_agg(o.{c} order by o.last_seen_at desc) filter (where o.{c} <> '{u}'))[1] as {c}" for c, u in ENUM.items()]
)

sql = f"""-- GENEROVÁNO scripts/gen_views.py, needitovat ručně
set search_path = public, extensions;

-- Křivka stárnutí dat podle zadání 7.3. NULL = nikdy neověřeno -> 0.
create or replace function freshness_score(ts timestamptz, now_ts timestamptz default now())
returns int language sql immutable as $$
  select case
    when ts is null then 0
    else (
      with d as (select greatest(0, extract(epoch from (now_ts - ts)) / 86400.0) as days)
      select round(case
        when days <= 30  then 100 - days * (20.0 / 30)
        when days <= 90  then 79 - (days - 31) * (29.0 / 59)
        when days <= 180 then 49 - (days - 91) * (29.0 / 89)
        else greatest(0, 19 - (days - 180) * 0.1)
      end)::int from d)
  end
$$;

create or replace view spot_effective as
select
  s.id, s.status, s.spot_kind, s.geom, s.country_code, s.admin_region,
  s.primary_source_kind, s.is_demo, s.published_at, s.redirect_to,
{",\n".join(cols)},
  coalesce(lg.status, 'unknown') as legality_status,
  -- 5. stav jen pro zobrazení: tag z OSM, nikdo neověřil na místě (oprava rozporu č. 3)
  case
    when lg.status = 'overnight_allowed' and lg.basis = 'osm_tag' and lg.verified_at is null then 'osm_hint'
    else coalesce(lg.status::text, 'unknown')
  end as legality_display,
  lg.basis as legality_basis,
  lg.note as legality_note,
  lg.verified_at as legality_verified_at,
  fr.freshness_at,
  greatest(0, freshness_score(fr.freshness_at) - 30 * coalesce(neg.n, 0)) as freshness_score,
  coalesce(neg.n, 0) as open_negative_reports
from spots s
left join app.spot_overlay ov on ov.spot_id = s.id
left join lateral (
  select l.* from partner.listings l
  join partner.partners p on p.id = l.partner_id and p.enabled
  where l.spot_id = s.id order by l.imported_at desc limit 1
) pl on true
left join lateral (
  -- po sloučení duplicit může mít místo víc OSM objektů: z každého pole první známá hodnota
  select {oo_cols}
  from osm.objects o
  where o.spot_id = s.id and o.gone_at is null
) oo on true
left join ai.objects ai on ai.spot_id = s.id
left join lateral (
  -- registr ČSÚ: nejnovější živý záznam místa
  select o.* from official.objects o
  where o.spot_id = s.id and o.gone_at is null order by o.last_seen_at desc limit 1
) rg on true
left join app.spot_legality lg on lg.spot_id = s.id and lg.is_current
left join lateral (
  select nullif(greatest(
    lg.verified_at,
    (select max(v.created_at) from app.verifications v where v.spot_id = s.id and v.moderation_status = 'approved'),
    (select max(r.created_at) from app.reviews r where r.spot_id = s.id and r.status = 'approved' and r.deleted_at is null),
    pl.imported_at
  ), null) as freshness_at
) fr on true
left join lateral (
  select count(*)::int as n from app.reports r
  where r.spot_id = s.id and r.type in ('forbidden','closed') and r.status in ('open','in_progress')
) neg on true;

-- Služba se počítá jako dostupná i ve stavu customers_only (host kempu ji využije);
-- UI rozlišuje ikonou. (oprava rozporu č. 2)
create or replace function svc_ok(v svc) returns boolean language sql immutable as $$
  select v in ('yes', 'customers_only')
$$;
"""

out = Path(__file__).resolve().parent.parent / "supabase" / "migrations" / "20261218000022_view_derived.sql"
body = sql.split("create or replace view spot_effective as", 1)[1].split("-- Služba se počítá", 1)[0].rstrip()
out.write_text(
    "-- GENEROVÁNO scripts/gen_views.py, needitovat ručně\n"
    "-- spot_effective: vrstvy redakce > partner > OSM > AI (web) > registr ČSÚ > odvozené\n"
    "set search_path = public, extensions;\n\n"
    f"create or replace view spot_effective as{body}\n\n"
    "alter view spot_effective set (security_invoker = true);\n"
    "revoke all on spot_effective from anon, authenticated;\n")
print(f"zapsáno {out}")
