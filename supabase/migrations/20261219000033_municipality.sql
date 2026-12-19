-- Nejbližší obec do 6 km (pro krátký popis místa). ROZHODNUTI.md bod 41.
set search_path = public, extensions;

create or replace function spot_info(p_id uuid) returns jsonb
language sql stable security definer set search_path = public, extensions as $$
  with o as (
    select tags from osm.objects where spot_id = p_id and gone_at is null order by last_seen_at desc limit 1
  ), f as (
    select category, pitches, payload from official.objects where spot_id = p_id and gone_at is null
    order by last_seen_at desc limit 1
  ), a as (
    select website, phone from ai.objects where spot_id = p_id
  )
  select jsonb_strip_nulls(jsonb_build_object(
    'website', coalesce((select coalesce(tags->>'website', tags->>'contact:website', tags->>'url') from o), (select website from a)),
    'phone', coalesce((select coalesce(tags->>'phone', tags->>'contact:phone', tags->>'contact:mobile') from o), (select phone from a)),
    'email', (select coalesce(tags->>'email', tags->>'contact:email') from o),
    'description', (select left(tags->>'description', 400) from o),
    'operator', (select tags->>'operator' from o),
    'stars', (select tags->>'stars' from o),
    'capacity', (select tags->>'capacity' from o),
    'capacity_caravans', (select coalesce(tags->>'capacity:caravans', tags->>'capacity:motorhome') from o),
    'reservation', (select tags->>'reservation' from o),
    'power_supply', (select tags->>'power_supply' from o),
    'swimming_pool', (select tags->>'swimming_pool' from o),
    'playground', (select tags->>'playground' from o),
    'bbq', (select tags->>'bbq' from o),
    'restaurant', (select coalesce(tags->>'restaurant', tags->>'food') from o),
    'csu_category', (select category from f),
    'csu_pitches', (select pitches from f),
    'csu_beds', (select payload->>'pocluz' from f),
    'csu_season', (select payload->>'sezona' from f),
    'road_limits', (select nullif(spot_road_limits(s.geom), '[]'::jsonb) from spots s where s.id = p_id),
    'municipality', (select p.name from osm.places p, spots s where s.id = p_id
                     and p.place in ('city', 'town', 'village', 'suburb') and st_dwithin(p.geom, s.geom, 6000)
                     order by p.geom <-> s.geom limit 1),
    'year_round', (select case when ov.year_round <> 'unknown' then ov.year_round::text end from app.spot_overlay ov where ov.spot_id = p_id),
    'photos', (select jsonb_agg(jsonb_build_object('path', ph.path, 'category', ph.category) order by ph.category, ph.id)
               from app.spot_photos ph where ph.spot_id = p_id and ph.status = 'approved')
  ))
$$;
