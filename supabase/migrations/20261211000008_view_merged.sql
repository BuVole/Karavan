-- Pročištění dat a slučování duplicit (zadání 7.2, ROZHODNUTI.md bod 13).
set search_path = public, extensions;

-- 1) maxstay bez jednotky je v OSM nejednoznačné (často minuty) -> ignorovat
create or replace function osm.parse_maxstay_hours(v text) returns int
language plpgsql immutable set search_path = public, extensions as $$
declare m text[]; n numeric;
begin
  if v is null then return null; end if;
  m := regexp_match(lower(v), '^\s*(\d+(?:[.,]\d+)?)\s*(h|hours?|d|days?|weeks?|w)\s*$');
  if m is null then return null; end if;
  n := replace(m[1], ',', '.')::numeric;
  n := n * case left(m[2], 1) when 'h' then 1 when 'd' then 24 else 168 end;
  return case when n < 100000 then n::int end;
end $$;

-- 2) parkoviště jen s výslovným tagem pro obytné vozy / přenocování (samotné maxstay = městská parkoviště)
create or replace function osm.classify(t jsonb) returns text
language sql immutable set search_path = public, extensions as $$
  select case
    when t->>'tourism' = 'caravan_site' then 'caravan_site'
    when t->>'tourism' = 'camp_site' then 'campsite'
    when t->>'amenity' = 'sanitary_dump_station' then 'dump_station'
    when t->>'amenity' = 'parking' and (
         t->>'motorhome' in ('yes','designated') or t->>'overnight' = 'yes'
         or t->>'motorhome_stopover' = 'yes') then 'parking'
  end
$$;

-- 3) pohled: atributy ze všech živých OSM objektů místa (po sloučení jich může být víc)
-- >>> GENEROVANY POHLED (scripts/gen_views.py)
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
-- <<< GENEROVANY POHLED

-- 4) sloučení dvou míst: vše z poraženého přejde na vítěze, poražený se archivuje s přesměrováním
create or replace function merge_spots(p_winner uuid, p_loser uuid, p_actor text default 'system')
returns void
language plpgsql volatile security definer set search_path = public, extensions as $$
declare
  w_status legality;
  l_status legality;
begin
  if p_winner = p_loser then return; end if;
  select status into w_status from app.spot_legality where spot_id = p_winner and is_current;
  select status into l_status from app.spot_legality where spot_id = p_loser and is_current;

  update osm.objects set spot_id = p_winner where spot_id = p_loser;
  update partner.listings set spot_id = p_winner where spot_id = p_loser;
  update spot_sources set spot_id = p_winner where spot_id = p_loser;
  update app.reviews set spot_id = p_winner where spot_id = p_loser;
  update app.verifications set spot_id = p_winner where spot_id = p_loser;
  update app.occupancy_reports set spot_id = p_winner where spot_id = p_loser;
  update app.safety_reports set spot_id = p_winner where spot_id = p_loser;
  update app.reports set spot_id = p_winner where spot_id = p_loser;
  update app.photos set spot_id = p_winner where spot_id = p_loser;
  update app.spot_overlay set spot_id = p_winner
   where spot_id = p_loser and not exists (select 1 from app.spot_overlay where spot_id = p_winner);

  -- legalita: když vítěz nic neví a poražený ano, platí poraženého; historie se zachová
  if coalesce(w_status, 'unknown') = 'unknown' and coalesce(l_status, 'unknown') <> 'unknown' then
    update app.spot_legality set is_current = false where spot_id = p_winner and is_current;
    update app.spot_legality set spot_id = p_winner where spot_id = p_loser;
  else
    update app.spot_legality set is_current = false, spot_id = p_winner where spot_id = p_loser;
  end if;

  update spots set status = 'archived', redirect_to = p_winner, updated_at = now() where id = p_loser;
  update dedup_candidates set status = 'merged'
   where status = 'open' and ((spot_a = p_winner and spot_b = p_loser) or (spot_a = p_loser and spot_b = p_winner));
  insert into audit_log (actor_system, action, object_type, object_id, old_value, new_value)
  values (p_actor, 'merge_spots', 'spot', p_loser, jsonb_build_object('status', 'published'),
          jsonb_build_object('status', 'archived', 'redirect_to', p_winner));
end $$;

-- 5) automaticky jen jasné případy: stejný (nebo skoro stejný) název, blízko, legalita se nepere
create or replace function auto_merge_duplicates() returns int
language plpgsql volatile security definer set search_path = public, extensions as $$
declare
  r record;
  n int := 0;
  w uuid; l uuid;
begin
  for r in
    select d.id, a.id as a_id, b.id as b_id,
           a.spot_kind as a_kind, b.spot_kind as b_kind,
           a.legality_display as a_leg, b.legality_display as b_leg,
           a.created_at_rank as a_rank, b.created_at_rank as b_rank
    from dedup_candidates d
    join lateral (select e.*, s.created_at as created_at_rank from spot_effective e join spots s using (id) where e.id = d.spot_a) a on true
    join lateral (select e.*, s.created_at as created_at_rank from spot_effective e join spots s using (id) where e.id = d.spot_b) b on true
    where d.status = 'open'
      and a.status = 'published' and b.status = 'published'
      and a.primary_source_kind = 'osm' and b.primary_source_kind = 'osm'
      and a.name is not null and b.name is not null
      and (lower(unaccent(a.name)) = lower(unaccent(b.name)) or similarity(unaccent(a.name), unaccent(b.name)) >= 0.8)
      and d.distance_m <= case when a.spot_kind in ('campsite','caravan_site') and b.spot_kind in ('campsite','caravan_site')
                               then 150 else 30 end
      and (a.legality_display = b.legality_display or 'unknown' in (a.legality_display, b.legality_display)
           or (a.legality_display in ('overnight_allowed','osm_hint') and b.legality_display in ('overnight_allowed','osm_hint')))
    order by d.distance_m
  loop
    -- obě strany mohly zmizet v předchozím sloučení
    continue when not exists (select 1 from spots where id = r.a_id and status = 'published')
               or not exists (select 1 from spots where id = r.b_id and status = 'published');
    -- vítěz: konkrétnější typ (stání pro obytné vozy), pak známá legalita, pak starší záznam
    if (case r.a_kind when 'caravan_site' then 0 when 'campsite' then 1 when 'parking' then 2 else 3 end,
        case when r.a_leg = 'unknown' then 1 else 0 end, r.a_rank)
     <= (case r.b_kind when 'caravan_site' then 0 when 'campsite' then 1 when 'parking' then 2 else 3 end,
        case when r.b_leg = 'unknown' then 1 else 0 end, r.b_rank) then
      w := r.a_id; l := r.b_id;
    else
      w := r.b_id; l := r.a_id;
    end if;
    perform merge_spots(w, l, 'auto_merge');
    n := n + 1;
  end loop;
  return n;
end $$;

revoke execute on function merge_spots(uuid, uuid, text), auto_merge_duplicates() from public, anon, authenticated;

-- 6) týdenní stahování: bez městských parkovišť (jen maxstay), po importu sloučit jasné duplicity
create or replace function osm.import_from_overpass(p_region text default 'cz') returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare
  q text;
  resp record;
  url text;
  errs text := '';
  res jsonb;
  urls text[] := array['https://overpass-api.de/api/interpreter',
                       'https://overpass.private.coffee/api/interpreter',
                       'https://maps.mail.ru/osm/tools/overpass/api/interpreter'];
begin
  if p_region <> 'cz' then
    raise exception 'Zatím je připravený jen region cz.' using errcode = '22023';
  end if;
  q := '[out:json][timeout:300];'
    || 'area["ISO3166-1"="CZ"][admin_level=2]->.a;('
    || 'nwr["tourism"="caravan_site"](area.a);'
    || 'nwr["tourism"="camp_site"](area.a);'
    || 'nwr["amenity"="sanitary_dump_station"](area.a);'
    || 'nwr["amenity"="parking"]["motorhome"~"^(yes|designated)$"](area.a);'
    || 'nwr["amenity"="parking"]["overnight"="yes"](area.a);'
    || 'nwr["amenity"="parking"]["motorhome_stopover"="yes"](area.a);'
    || ');out center tags meta;';
  perform extensions.http_set_curlopt('CURLOPT_TIMEOUT', '330');
  foreach url in array urls loop
    begin
      select * into resp from extensions.http((
        'POST', url,
        array[extensions.http_header('User-Agent', 'stani-import/0.1 (Supabase pg_cron)')],
        'application/x-www-form-urlencoded',
        'data=' || extensions.urlencode(q)
      )::extensions.http_request);
      if resp.status = 200 and left(ltrim(resp.content), 1) = '{' then
        res := osm.import_elements(resp.content::jsonb -> 'elements', p_region, false);
        return res || jsonb_build_object('auto_merged', auto_merge_duplicates());
      end if;
      errs := errs || format('%s: HTTP %s; ', url, resp.status);
    exception when others then
      errs := errs || format('%s: %s; ', url, sqlerrm);
    end;
  end loop;
  raise exception 'Overpass nedostupný: %', errs;
end $$;

revoke all on function osm.import_from_overpass(text) from public, anon, authenticated;
