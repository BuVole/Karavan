-- GENEROVÁNO scripts/gen_views.py, needitovat ručně
-- spot_effective: vrstvy redakce > partner > OSM > AI (web) > registr ČSÚ > odvozené
set search_path = public, extensions;

create or replace view spot_effective as
select
  s.id, s.status, s.spot_kind, s.geom, s.country_code, s.admin_region,
  s.primary_source_kind, s.is_demo, s.published_at, s.redirect_to,
  coalesce(ov.name, pl.name, oo.name, ai.name, rg.name) as name,
  case when ov.name is not null then 'editorial' when pl.name is not null then 'partner' when oo.name is not null then 'osm' when ai.name is not null then 'ai' when rg.name is not null then 'official' end as name_src,
  coalesce(ov.price_note, pl.price_note, oo.price_note, ai.price_note, rg.price_note) as price_note,
  case when ov.price_note is not null then 'editorial' when pl.price_note is not null then 'partner' when oo.price_note is not null then 'osm' when ai.price_note is not null then 'ai' when rg.price_note is not null then 'official' end as price_note_src,
  coalesce(ov.opening_hours, pl.opening_hours, oo.opening_hours, ai.opening_hours, rg.opening_hours) as opening_hours,
  case when ov.opening_hours is not null then 'editorial' when pl.opening_hours is not null then 'partner' when oo.opening_hours is not null then 'osm' when ai.opening_hours is not null then 'ai' when rg.opening_hours is not null then 'official' end as opening_hours_src,
  coalesce(ov.max_length_m, pl.max_length_m, oo.max_length_m, ai.max_length_m, rg.max_length_m) as max_length_m,
  case when ov.max_length_m is not null then 'editorial' when pl.max_length_m is not null then 'partner' when oo.max_length_m is not null then 'osm' when ai.max_length_m is not null then 'ai' when rg.max_length_m is not null then 'official' end as max_length_m_src,
  coalesce(ov.max_height_m, pl.max_height_m, oo.max_height_m, ai.max_height_m, rg.max_height_m) as max_height_m,
  case when ov.max_height_m is not null then 'editorial' when pl.max_height_m is not null then 'partner' when oo.max_height_m is not null then 'osm' when ai.max_height_m is not null then 'ai' when rg.max_height_m is not null then 'official' end as max_height_m_src,
  coalesce(ov.max_width_m, pl.max_width_m, oo.max_width_m, ai.max_width_m, rg.max_width_m) as max_width_m,
  case when ov.max_width_m is not null then 'editorial' when pl.max_width_m is not null then 'partner' when oo.max_width_m is not null then 'osm' when ai.max_width_m is not null then 'ai' when rg.max_width_m is not null then 'official' end as max_width_m_src,
  coalesce(ov.max_weight_t, pl.max_weight_t, oo.max_weight_t, ai.max_weight_t, rg.max_weight_t) as max_weight_t,
  case when ov.max_weight_t is not null then 'editorial' when pl.max_weight_t is not null then 'partner' when oo.max_weight_t is not null then 'osm' when ai.max_weight_t is not null then 'ai' when rg.max_weight_t is not null then 'official' end as max_weight_t_src,
  coalesce(ov.maxstay_hours, pl.maxstay_hours, oo.maxstay_hours, ai.maxstay_hours, rg.maxstay_hours) as maxstay_hours,
  case when ov.maxstay_hours is not null then 'editorial' when pl.maxstay_hours is not null then 'partner' when oo.maxstay_hours is not null then 'osm' when ai.maxstay_hours is not null then 'ai' when rg.maxstay_hours is not null then 'official' end as maxstay_hours_src,
  coalesce(nullif(ov.allows_motorhome, 'unknown'), nullif(pl.allows_motorhome, 'unknown'), nullif(oo.allows_motorhome, 'unknown'), nullif(ai.allows_motorhome, 'unknown'), nullif(rg.allows_motorhome, 'unknown'), case when coalesce(nullif(ov.allows_caravan, 'unknown'), nullif(pl.allows_caravan, 'unknown'), nullif(oo.allows_caravan, 'unknown'), nullif(ai.allows_caravan, 'unknown'), nullif(rg.allows_caravan, 'unknown')) = 'yes' and s.spot_kind in ('campsite','caravan_site','aire') then 'yes'::tri end, 'unknown') as allows_motorhome,
  case when nullif(ov.allows_motorhome, 'unknown') is not null then 'editorial' when nullif(pl.allows_motorhome, 'unknown') is not null then 'partner' when nullif(oo.allows_motorhome, 'unknown') is not null then 'osm' when nullif(ai.allows_motorhome, 'unknown') is not null then 'ai' when nullif(rg.allows_motorhome, 'unknown') is not null then 'official' when case when coalesce(nullif(ov.allows_caravan, 'unknown'), nullif(pl.allows_caravan, 'unknown'), nullif(oo.allows_caravan, 'unknown'), nullif(ai.allows_caravan, 'unknown'), nullif(rg.allows_caravan, 'unknown')) = 'yes' and s.spot_kind in ('campsite','caravan_site','aire') then 'yes'::tri end is not null then 'derived' end as allows_motorhome_src,
  coalesce(nullif(ov.allows_caravan, 'unknown'), nullif(pl.allows_caravan, 'unknown'), nullif(oo.allows_caravan, 'unknown'), nullif(ai.allows_caravan, 'unknown'), nullif(rg.allows_caravan, 'unknown'), 'unknown') as allows_caravan,
  case when nullif(ov.allows_caravan, 'unknown') is not null then 'editorial' when nullif(pl.allows_caravan, 'unknown') is not null then 'partner' when nullif(oo.allows_caravan, 'unknown') is not null then 'osm' when nullif(ai.allows_caravan, 'unknown') is not null then 'ai' when nullif(rg.allows_caravan, 'unknown') is not null then 'official' end as allows_caravan_src,
  coalesce(nullif(ov.fee, 'unknown'), nullif(pl.fee, 'unknown'), nullif(oo.fee, 'unknown'), nullif(ai.fee, 'unknown'), nullif(rg.fee, 'unknown'), 'unknown') as fee,
  case when nullif(ov.fee, 'unknown') is not null then 'editorial' when nullif(pl.fee, 'unknown') is not null then 'partner' when nullif(oo.fee, 'unknown') is not null then 'osm' when nullif(ai.fee, 'unknown') is not null then 'ai' when nullif(rg.fee, 'unknown') is not null then 'official' end as fee_src,
  coalesce(nullif(ov.water, 'unknown'), nullif(pl.water, 'unknown'), nullif(oo.water, 'unknown'), nullif(ai.water, 'unknown'), nullif(rg.water, 'unknown'), 'unknown') as water,
  case when nullif(ov.water, 'unknown') is not null then 'editorial' when nullif(pl.water, 'unknown') is not null then 'partner' when nullif(oo.water, 'unknown') is not null then 'osm' when nullif(ai.water, 'unknown') is not null then 'ai' when nullif(rg.water, 'unknown') is not null then 'official' end as water_src,
  coalesce(nullif(ov.dump_station, 'unknown'), nullif(pl.dump_station, 'unknown'), nullif(oo.dump_station, 'unknown'), nullif(ai.dump_station, 'unknown'), nullif(rg.dump_station, 'unknown'), 'unknown') as dump_station,
  case when nullif(ov.dump_station, 'unknown') is not null then 'editorial' when nullif(pl.dump_station, 'unknown') is not null then 'partner' when nullif(oo.dump_station, 'unknown') is not null then 'osm' when nullif(ai.dump_station, 'unknown') is not null then 'ai' when nullif(rg.dump_station, 'unknown') is not null then 'official' end as dump_station_src,
  coalesce(nullif(ov.electricity, 'unknown'), nullif(pl.electricity, 'unknown'), nullif(oo.electricity, 'unknown'), nullif(ai.electricity, 'unknown'), nullif(rg.electricity, 'unknown'), 'unknown') as electricity,
  case when nullif(ov.electricity, 'unknown') is not null then 'editorial' when nullif(pl.electricity, 'unknown') is not null then 'partner' when nullif(oo.electricity, 'unknown') is not null then 'osm' when nullif(ai.electricity, 'unknown') is not null then 'ai' when nullif(rg.electricity, 'unknown') is not null then 'official' end as electricity_src,
  coalesce(nullif(ov.laundry, 'unknown'), nullif(pl.laundry, 'unknown'), nullif(oo.laundry, 'unknown'), nullif(ai.laundry, 'unknown'), nullif(rg.laundry, 'unknown'), 'unknown') as laundry,
  case when nullif(ov.laundry, 'unknown') is not null then 'editorial' when nullif(pl.laundry, 'unknown') is not null then 'partner' when nullif(oo.laundry, 'unknown') is not null then 'osm' when nullif(ai.laundry, 'unknown') is not null then 'ai' when nullif(rg.laundry, 'unknown') is not null then 'official' end as laundry_src,
  coalesce(nullif(ov.toilets, 'unknown'), nullif(pl.toilets, 'unknown'), nullif(oo.toilets, 'unknown'), nullif(ai.toilets, 'unknown'), nullif(rg.toilets, 'unknown'), 'unknown') as toilets,
  case when nullif(ov.toilets, 'unknown') is not null then 'editorial' when nullif(pl.toilets, 'unknown') is not null then 'partner' when nullif(oo.toilets, 'unknown') is not null then 'osm' when nullif(ai.toilets, 'unknown') is not null then 'ai' when nullif(rg.toilets, 'unknown') is not null then 'official' end as toilets_src,
  coalesce(nullif(ov.showers, 'unknown'), nullif(pl.showers, 'unknown'), nullif(oo.showers, 'unknown'), nullif(ai.showers, 'unknown'), nullif(rg.showers, 'unknown'), 'unknown') as showers,
  case when nullif(ov.showers, 'unknown') is not null then 'editorial' when nullif(pl.showers, 'unknown') is not null then 'partner' when nullif(oo.showers, 'unknown') is not null then 'osm' when nullif(ai.showers, 'unknown') is not null then 'ai' when nullif(rg.showers, 'unknown') is not null then 'official' end as showers_src,
  coalesce(nullif(ov.wifi, 'unknown'), nullif(pl.wifi, 'unknown'), nullif(oo.wifi, 'unknown'), nullif(ai.wifi, 'unknown'), nullif(rg.wifi, 'unknown'), 'unknown') as wifi,
  case when nullif(ov.wifi, 'unknown') is not null then 'editorial' when nullif(pl.wifi, 'unknown') is not null then 'partner' when nullif(oo.wifi, 'unknown') is not null then 'osm' when nullif(ai.wifi, 'unknown') is not null then 'ai' when nullif(rg.wifi, 'unknown') is not null then 'official' end as wifi_src,
  coalesce(nullif(ov.waste_bins, 'unknown'), nullif(pl.waste_bins, 'unknown'), nullif(oo.waste_bins, 'unknown'), nullif(ai.waste_bins, 'unknown'), nullif(rg.waste_bins, 'unknown'), 'unknown') as waste_bins,
  case when nullif(ov.waste_bins, 'unknown') is not null then 'editorial' when nullif(pl.waste_bins, 'unknown') is not null then 'partner' when nullif(oo.waste_bins, 'unknown') is not null then 'osm' when nullif(ai.waste_bins, 'unknown') is not null then 'ai' when nullif(rg.waste_bins, 'unknown') is not null then 'official' end as waste_bins_src,
  coalesce(nullif(ov.shop, 'unknown'), nullif(pl.shop, 'unknown'), nullif(oo.shop, 'unknown'), nullif(ai.shop, 'unknown'), nullif(rg.shop, 'unknown'), 'unknown') as shop,
  case when nullif(ov.shop, 'unknown') is not null then 'editorial' when nullif(pl.shop, 'unknown') is not null then 'partner' when nullif(oo.shop, 'unknown') is not null then 'osm' when nullif(ai.shop, 'unknown') is not null then 'ai' when nullif(rg.shop, 'unknown') is not null then 'official' end as shop_src,
  coalesce(nullif(ov.pets, 'unknown'), nullif(pl.pets, 'unknown'), nullif(oo.pets, 'unknown'), nullif(ai.pets, 'unknown'), nullif(rg.pets, 'unknown'), 'unknown') as pets,
  case when nullif(ov.pets, 'unknown') is not null then 'editorial' when nullif(pl.pets, 'unknown') is not null then 'partner' when nullif(oo.pets, 'unknown') is not null then 'osm' when nullif(ai.pets, 'unknown') is not null then 'ai' when nullif(rg.pets, 'unknown') is not null then 'official' end as pets_src,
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
  select ((array_agg(o.name order by o.last_seen_at desc) filter (where o.name is not null))[1]) as name,
         ((array_agg(o.price_note order by o.last_seen_at desc) filter (where o.price_note is not null))[1]) as price_note,
         ((array_agg(o.opening_hours order by o.last_seen_at desc) filter (where o.opening_hours is not null))[1]) as opening_hours,
         ((array_agg(o.max_length_m order by o.last_seen_at desc) filter (where o.max_length_m is not null))[1])::numeric(5,2) as max_length_m,
         ((array_agg(o.max_height_m order by o.last_seen_at desc) filter (where o.max_height_m is not null))[1])::numeric(4,2) as max_height_m,
         ((array_agg(o.max_width_m order by o.last_seen_at desc) filter (where o.max_width_m is not null))[1])::numeric(4,2) as max_width_m,
         ((array_agg(o.max_weight_t order by o.last_seen_at desc) filter (where o.max_weight_t is not null))[1])::numeric(5,2) as max_weight_t,
         ((array_agg(o.maxstay_hours order by o.last_seen_at desc) filter (where o.maxstay_hours is not null))[1]) as maxstay_hours,
         (array_agg(o.allows_motorhome order by o.last_seen_at desc) filter (where o.allows_motorhome <> 'unknown'))[1] as allows_motorhome,
         (array_agg(o.allows_caravan order by o.last_seen_at desc) filter (where o.allows_caravan <> 'unknown'))[1] as allows_caravan,
         (array_agg(o.fee order by o.last_seen_at desc) filter (where o.fee <> 'unknown'))[1] as fee,
         (array_agg(o.water order by o.last_seen_at desc) filter (where o.water <> 'unknown'))[1] as water,
         (array_agg(o.dump_station order by o.last_seen_at desc) filter (where o.dump_station <> 'unknown'))[1] as dump_station,
         (array_agg(o.electricity order by o.last_seen_at desc) filter (where o.electricity <> 'unknown'))[1] as electricity,
         (array_agg(o.laundry order by o.last_seen_at desc) filter (where o.laundry <> 'unknown'))[1] as laundry,
         (array_agg(o.toilets order by o.last_seen_at desc) filter (where o.toilets <> 'unknown'))[1] as toilets,
         (array_agg(o.showers order by o.last_seen_at desc) filter (where o.showers <> 'unknown'))[1] as showers,
         (array_agg(o.wifi order by o.last_seen_at desc) filter (where o.wifi <> 'unknown'))[1] as wifi,
         (array_agg(o.waste_bins order by o.last_seen_at desc) filter (where o.waste_bins <> 'unknown'))[1] as waste_bins,
         (array_agg(o.shop order by o.last_seen_at desc) filter (where o.shop <> 'unknown'))[1] as shop,
         (array_agg(o.pets order by o.last_seen_at desc) filter (where o.pets <> 'unknown'))[1] as pets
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

alter view spot_effective set (security_invoker = true);
revoke all on spot_effective from anon, authenticated;
