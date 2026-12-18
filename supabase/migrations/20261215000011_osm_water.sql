-- Místa na doplnění vody (amenity=water_point; pitná voda výslovně pro obytné vozy) jako „servis“.
-- Výlevky (amenity=sanitary_dump_station) se importují už od začátku.
set search_path = public, extensions;

create or replace function osm.classify(t jsonb) returns text
language sql immutable set search_path = public, extensions as $$
  select case
    when t->>'tourism' = 'caravan_site' then 'caravan_site'
    when t->>'tourism' = 'camp_site' then 'campsite'
    when t->>'amenity' = 'sanitary_dump_station' then 'dump_station'
    when t->>'amenity' = 'parking' and (
         t->>'motorhome' in ('yes','designated') or t->>'overnight' = 'yes'
         or t->>'motorhome_stopover' = 'yes') then 'parking'
    when t->>'amenity' = 'water_point' then 'service_only'
    when t->>'amenity' = 'drinking_water' and (
         t->>'motorhome' in ('yes','designated') or t->>'caravans' in ('yes','designated')) then 'service_only'
  end
$$;

create or replace function osm.import_elements(elements jsonb, p_region text, p_demo boolean default false)
returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare
  run_id bigint;
  r record;
  sid uuid;
  st jsonb := '{}'::jsonb;
  n int;
begin
  insert into import_runs(source, region) values ('osm', p_region) returning id into run_id;

  insert into osm.objects as o (
    osm_type, osm_id, geom, tags, osm_version, osm_timestamp, region, last_seen_at, last_import_run, gone_at,
    name, allows_motorhome, allows_caravan, max_length_m, max_height_m, max_width_m, max_weight_t, maxstay_hours,
    fee, price_note, opening_hours, water, dump_station, electricity, laundry, toilets, showers, wifi,
    waste_bins, shop, pets)
  select p.osm_type, p.osm_id, st_setsrid(st_makepoint(p.lon, p.lat), 4326)::geography, p.t, p.ver, p.ts,
    p_region, now(), run_id, case when p.gone then now() end,
    coalesce(p.t->>'name', p.t->>'name:cs'),
    case when p.kind0 = 'caravan_site' and osm.tri(p.t->>'motorhome') = 'unknown' then 'yes'::tri
         else osm.tri(p.t->>'motorhome') end,
    osm.tri(p.t->>'caravans'),
    osm.parse_length_m(p.t->>'maxlength'), osm.parse_length_m(p.t->>'maxheight'),
    osm.parse_length_m(p.t->>'maxwidth'), osm.parse_weight_t(p.t->>'maxweight'),
    osm.parse_maxstay_hours(p.t->>'maxstay'),
    case lower(coalesce(p.t->>'fee', case when p.t ? 'charge' then 'yes' end, ''))
      when 'yes' then 'paid' when 'no' then 'free' when '' then 'unknown' else 'conditional' end::fee_kind,
    p.t->>'charge', p.t->>'opening_hours',
    case when p.t->>'amenity' in ('water_point','drinking_water') then 'yes'::svc
         else osm.svc(p.t->>'drinking_water', p.t->>'water_point', p.t->>'water') end,
    case when p.kind0 = 'dump_station' then 'yes'::svc else osm.svc(p.t->>'sanitary_dump_station') end,
    osm.svc(p.t->>'power_supply'),
    osm.svc(p.t->>'washing_machine', p.t->>'laundry'),
    osm.svc(p.t->>'toilets'),
    osm.svc(p.t->>'shower', p.t->>'showers'),
    osm.svc(p.t->>'internet_access'),
    osm.svc(p.t->>'waste_disposal'),
    osm.svc(p.t->>'shop'),
    osm.svc(p.t->>'dog')
  from osm.parse_elements(elements) p
  on conflict (osm_type, osm_id) do update set
    geom = excluded.geom, tags = excluded.tags, osm_version = excluded.osm_version,
    osm_timestamp = excluded.osm_timestamp, region = excluded.region, last_seen_at = now(),
    last_import_run = run_id, gone_at = case when excluded.gone_at is not null then coalesce(o.gone_at, now()) end,
    name = excluded.name, allows_motorhome = excluded.allows_motorhome, allows_caravan = excluded.allows_caravan,
    max_length_m = excluded.max_length_m, max_height_m = excluded.max_height_m, max_width_m = excluded.max_width_m,
    max_weight_t = excluded.max_weight_t, maxstay_hours = excluded.maxstay_hours, fee = excluded.fee,
    price_note = excluded.price_note, opening_hours = excluded.opening_hours, water = excluded.water,
    dump_station = excluded.dump_station, electricity = excluded.electricity, laundry = excluded.laundry,
    toilets = excluded.toilets, showers = excluded.showers, wifi = excluded.wifi,
    waste_bins = excluded.waste_bins, shop = excluded.shop, pets = excluded.pets;

  st := st || jsonb_build_object('seen', (select count(*) from osm.parse_elements(elements) where not gone));

  -- nová místa
  n := 0;
  for r in
    select p.*, o.spot_id from osm.parse_elements(elements) p join osm.objects o using (osm_type, osm_id)
    where not p.gone and o.spot_id is null
  loop
    insert into spots (status, spot_kind, geom, country_code, primary_source_kind, is_demo, published_at)
    values ('published', r.kind0::spot_kind, st_setsrid(st_makepoint(r.lon, r.lat), 4326)::geography,
            upper(left(p_region, 2)), 'osm', p_demo, now())
    returning id into sid;
    update osm.objects set spot_id = sid where osm_type = r.osm_type and osm_id = r.osm_id;
    insert into spot_sources (spot_id, source_kind, source_name, external_id, source_url, license, raw_payload)
    values (sid, 'osm', 'OpenStreetMap', r.osm_type || '/' || r.osm_id,
            'https://www.openstreetmap.org/' || r.osm_type || '/' || r.osm_id, 'ODbL-1.0', r.t)
    on conflict (source_kind, source_name, external_id) do update set spot_id = excluded.spot_id, raw_payload = excluded.raw_payload;
    insert into app.spot_legality (spot_id, status, basis, note, verified_by_system)
    select sid, h.status, case when h.status <> 'unknown' then 'osm_tag'::legality_basis end, h.note, true
    from osm.legality_hint(r.t, r.kind0) h;
    n := n + 1;
  end loop;
  st := st || jsonb_build_object('new_spots', n);

  -- existující místa: zdroj, znovuzveřejnění, hypotéza legality (jen pokud pochází z tagu)
  update spot_sources s set raw_payload = p.t, imported_at = now()
  from osm.parse_elements(elements) p where s.source_kind = 'osm' and s.external_id = p.osm_type || '/' || p.osm_id and not p.gone;

  with back as (
    update spots s set status = 'published', updated_at = now()
    from osm.objects o join osm.parse_elements(elements) p using (osm_type, osm_id)
    where o.spot_id = s.id and not p.gone and s.status = 'archived'
    returning s.id
  )
  insert into audit_log (actor_system, action, object_type, object_id, old_value, new_value)
  select 'osm_import', 'republish_osm_back', 'spot', id, '{"status":"archived"}', '{"status":"published"}' from back;

  with cand as (
    select o.spot_id, h.status, h.note, lg.id as lg_id, lg.status as old_status
    from osm.parse_elements(elements) p join osm.objects o using (osm_type, osm_id)
    cross join lateral osm.legality_hint(p.t, coalesce(p.kind0, 'other')) h
    join app.spot_legality lg on lg.spot_id = o.spot_id and lg.is_current
    where not p.gone and (lg.basis is null or lg.basis = 'osm_tag') and lg.status <> h.status
  ), off as (
    update app.spot_legality l set is_current = false from cand c where l.id = c.lg_id returning c.*
  ), ins as (
    insert into app.spot_legality (spot_id, status, basis, note, verified_by_system)
    select spot_id, status, case when status <> 'unknown' then 'osm_tag'::legality_basis end, note, true from off
    returning spot_id
  )
  insert into audit_log (actor_system, action, object_type, object_id, old_value, new_value)
  select 'osm_import', 'legality_from_osm', 'spot', o.spot_id,
         jsonb_build_object('status', o.old_status), jsonb_build_object('status', o.status) from off o;

  -- co v běhu nepřišlo, je gone
  update osm.objects set gone_at = now()
  where region = p_region and gone_at is null and last_import_run is distinct from run_id;
  get diagnostics n = row_count;
  st := st || jsonb_build_object('gone', n + (select count(*) from osm.parse_elements(elements) where gone));

  -- místa bez živého zdroje archivovat
  with arch as (
    update spots s set status = 'archived', updated_at = now()
    where s.status = 'published' and s.primary_source_kind = 'osm'
      and exists (select 1 from osm.objects o where o.spot_id = s.id)
      and not exists (select 1 from osm.objects o where o.spot_id = s.id and o.gone_at is null)
      and not exists (select 1 from partner.listings l where l.spot_id = s.id)
      and not exists (select 1 from app.spot_overlay ov where ov.spot_id = s.id)
    returning s.id
  ), a as (
    insert into audit_log (actor_system, action, object_type, object_id, old_value, new_value)
    select 'osm_import', 'archive_osm_gone', 'spot', id, '{"status":"published"}', '{"status":"archived"}' from arch
    returning 1
  )
  select count(*) into n from a;
  st := st || jsonb_build_object('archived_spots', n);

  -- návrhy duplicit (7.2), slučuje moderátor
  insert into dedup_candidates (spot_a, spot_b, distance_m, name_sim, reason)
  select a.id, b.id, round(st_distance(a.geom, b.geom)::numeric, 1),
         similarity(unaccent(coalesce(a.name,'')), unaccent(coalesce(b.name,''))), 'distance+kind'
  from spot_effective a
  join spot_effective b on a.id < b.id
    and st_dwithin(a.geom, b.geom,
          case when 'dump_station' in (a.spot_kind, b.spot_kind) then 40
               when a.spot_kind = 'campsite' and b.spot_kind = 'campsite' then 150 else 75 end)
  where a.status = 'published' and b.status = 'published'
    and (a.spot_kind = b.spot_kind or 'other' in (a.spot_kind, b.spot_kind)
         or (a.spot_kind in ('campsite','caravan_site') and b.spot_kind in ('campsite','caravan_site')))
    and (a.name is null or b.name is null or similarity(unaccent(a.name), unaccent(b.name)) > 0.4)
  on conflict (spot_a, spot_b) do nothing;
  get diagnostics n = row_count;
  st := st || jsonb_build_object('dedup_candidates', n);

  update import_runs set finished_at = now(), stats = st where id = run_id;
  return st;
end $$;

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
    || 'nwr["amenity"="water_point"](area.a);'
    || 'nwr["amenity"="drinking_water"]["motorhome"~"^(yes|designated)$"](area.a);'
    || 'nwr["amenity"="drinking_water"]["caravans"~"^(yes|designated)$"](area.a);'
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
        return res || jsonb_build_object('auto_merged', auto_merge_duplicates(),
                                         'merged_official', official.merge_into_osm());
      end if;
      errs := errs || format('%s: HTTP %s; ', url, resp.status);
    exception when others then
      errs := errs || format('%s: %s; ', url, sqlerrm);
    end;
  end loop;
  raise exception 'Overpass nedostupný: %', errs;
end $$;

revoke all on function osm.import_from_overpass(text) from public, anon, authenticated;
revoke all on function osm.import_elements(jsonb, text, boolean) from public, anon, authenticated;
