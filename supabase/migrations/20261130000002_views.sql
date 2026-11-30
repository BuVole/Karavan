-- GENEROVÁNO scripts/gen_views.py, needitovat ručně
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
  coalesce(ov.name, pl.name, oo.name) as name,
  case when ov.name is not null then 'editorial' when pl.name is not null then 'partner' when oo.name is not null then 'osm' end as name_src,
  coalesce(ov.price_note, pl.price_note, oo.price_note) as price_note,
  case when ov.price_note is not null then 'editorial' when pl.price_note is not null then 'partner' when oo.price_note is not null then 'osm' end as price_note_src,
  coalesce(ov.opening_hours, pl.opening_hours, oo.opening_hours) as opening_hours,
  case when ov.opening_hours is not null then 'editorial' when pl.opening_hours is not null then 'partner' when oo.opening_hours is not null then 'osm' end as opening_hours_src,
  coalesce(ov.max_length_m, pl.max_length_m, oo.max_length_m) as max_length_m,
  case when ov.max_length_m is not null then 'editorial' when pl.max_length_m is not null then 'partner' when oo.max_length_m is not null then 'osm' end as max_length_m_src,
  coalesce(ov.max_height_m, pl.max_height_m, oo.max_height_m) as max_height_m,
  case when ov.max_height_m is not null then 'editorial' when pl.max_height_m is not null then 'partner' when oo.max_height_m is not null then 'osm' end as max_height_m_src,
  coalesce(ov.max_width_m, pl.max_width_m, oo.max_width_m) as max_width_m,
  case when ov.max_width_m is not null then 'editorial' when pl.max_width_m is not null then 'partner' when oo.max_width_m is not null then 'osm' end as max_width_m_src,
  coalesce(ov.max_weight_t, pl.max_weight_t, oo.max_weight_t) as max_weight_t,
  case when ov.max_weight_t is not null then 'editorial' when pl.max_weight_t is not null then 'partner' when oo.max_weight_t is not null then 'osm' end as max_weight_t_src,
  coalesce(ov.maxstay_hours, pl.maxstay_hours, oo.maxstay_hours) as maxstay_hours,
  case when ov.maxstay_hours is not null then 'editorial' when pl.maxstay_hours is not null then 'partner' when oo.maxstay_hours is not null then 'osm' end as maxstay_hours_src,
  coalesce(nullif(ov.allows_motorhome, 'unknown'), nullif(pl.allows_motorhome, 'unknown'), nullif(oo.allows_motorhome, 'unknown'), 'unknown') as allows_motorhome,
  case when nullif(ov.allows_motorhome, 'unknown') is not null then 'editorial' when nullif(pl.allows_motorhome, 'unknown') is not null then 'partner' when nullif(oo.allows_motorhome, 'unknown') is not null then 'osm' end as allows_motorhome_src,
  coalesce(nullif(ov.allows_caravan, 'unknown'), nullif(pl.allows_caravan, 'unknown'), nullif(oo.allows_caravan, 'unknown'), 'unknown') as allows_caravan,
  case when nullif(ov.allows_caravan, 'unknown') is not null then 'editorial' when nullif(pl.allows_caravan, 'unknown') is not null then 'partner' when nullif(oo.allows_caravan, 'unknown') is not null then 'osm' end as allows_caravan_src,
  coalesce(nullif(ov.fee, 'unknown'), nullif(pl.fee, 'unknown'), nullif(oo.fee, 'unknown'), 'unknown') as fee,
  case when nullif(ov.fee, 'unknown') is not null then 'editorial' when nullif(pl.fee, 'unknown') is not null then 'partner' when nullif(oo.fee, 'unknown') is not null then 'osm' end as fee_src,
  coalesce(nullif(ov.water, 'unknown'), nullif(pl.water, 'unknown'), nullif(oo.water, 'unknown'), 'unknown') as water,
  case when nullif(ov.water, 'unknown') is not null then 'editorial' when nullif(pl.water, 'unknown') is not null then 'partner' when nullif(oo.water, 'unknown') is not null then 'osm' end as water_src,
  coalesce(nullif(ov.dump_station, 'unknown'), nullif(pl.dump_station, 'unknown'), nullif(oo.dump_station, 'unknown'), 'unknown') as dump_station,
  case when nullif(ov.dump_station, 'unknown') is not null then 'editorial' when nullif(pl.dump_station, 'unknown') is not null then 'partner' when nullif(oo.dump_station, 'unknown') is not null then 'osm' end as dump_station_src,
  coalesce(nullif(ov.electricity, 'unknown'), nullif(pl.electricity, 'unknown'), nullif(oo.electricity, 'unknown'), 'unknown') as electricity,
  case when nullif(ov.electricity, 'unknown') is not null then 'editorial' when nullif(pl.electricity, 'unknown') is not null then 'partner' when nullif(oo.electricity, 'unknown') is not null then 'osm' end as electricity_src,
  coalesce(nullif(ov.laundry, 'unknown'), nullif(pl.laundry, 'unknown'), nullif(oo.laundry, 'unknown'), 'unknown') as laundry,
  case when nullif(ov.laundry, 'unknown') is not null then 'editorial' when nullif(pl.laundry, 'unknown') is not null then 'partner' when nullif(oo.laundry, 'unknown') is not null then 'osm' end as laundry_src,
  coalesce(nullif(ov.toilets, 'unknown'), nullif(pl.toilets, 'unknown'), nullif(oo.toilets, 'unknown'), 'unknown') as toilets,
  case when nullif(ov.toilets, 'unknown') is not null then 'editorial' when nullif(pl.toilets, 'unknown') is not null then 'partner' when nullif(oo.toilets, 'unknown') is not null then 'osm' end as toilets_src,
  coalesce(nullif(ov.showers, 'unknown'), nullif(pl.showers, 'unknown'), nullif(oo.showers, 'unknown'), 'unknown') as showers,
  case when nullif(ov.showers, 'unknown') is not null then 'editorial' when nullif(pl.showers, 'unknown') is not null then 'partner' when nullif(oo.showers, 'unknown') is not null then 'osm' end as showers_src,
  coalesce(nullif(ov.wifi, 'unknown'), nullif(pl.wifi, 'unknown'), nullif(oo.wifi, 'unknown'), 'unknown') as wifi,
  case when nullif(ov.wifi, 'unknown') is not null then 'editorial' when nullif(pl.wifi, 'unknown') is not null then 'partner' when nullif(oo.wifi, 'unknown') is not null then 'osm' end as wifi_src,
  coalesce(nullif(ov.waste_bins, 'unknown'), nullif(pl.waste_bins, 'unknown'), nullif(oo.waste_bins, 'unknown'), 'unknown') as waste_bins,
  case when nullif(ov.waste_bins, 'unknown') is not null then 'editorial' when nullif(pl.waste_bins, 'unknown') is not null then 'partner' when nullif(oo.waste_bins, 'unknown') is not null then 'osm' end as waste_bins_src,
  coalesce(nullif(ov.shop, 'unknown'), nullif(pl.shop, 'unknown'), nullif(oo.shop, 'unknown'), 'unknown') as shop,
  case when nullif(ov.shop, 'unknown') is not null then 'editorial' when nullif(pl.shop, 'unknown') is not null then 'partner' when nullif(oo.shop, 'unknown') is not null then 'osm' end as shop_src,
  coalesce(nullif(ov.pets, 'unknown'), nullif(pl.pets, 'unknown'), nullif(oo.pets, 'unknown'), 'unknown') as pets,
  case when nullif(ov.pets, 'unknown') is not null then 'editorial' when nullif(pl.pets, 'unknown') is not null then 'partner' when nullif(oo.pets, 'unknown') is not null then 'osm' end as pets_src,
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
  select o.* from osm.objects o
  where o.spot_id = s.id and o.gone_at is null
  order by o.last_seen_at desc limit 1
) oo on true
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
