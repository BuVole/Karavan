-- Import OSM přímo v databázi (zadání 7.1). Logika odpovídá pipeline/app/osm_tags.py + osm_import.py.
-- Výhoda: běží v Supabase přes pg_cron, nepotřebuje žádné heslo ani GitHub secret.
-- osm.import_elements() zpracuje Overpass JSON; osm.import_from_overpass() ho stáhne (migrace _006, jen Supabase).
set search_path = public, extensions;

create or replace function osm.tri(v text) returns tri
language sql immutable set search_path = public, extensions as $$
  select case
    when v is null then 'unknown'
    when lower(v) in ('yes','designated','permissive','true','1') then 'yes'
    when lower(v) in ('no','false','0','private') then 'no'
    else 'unknown' end::tri
$$;

-- První známá hodnota z více tagů. customers -> customers_only; jiná neprázdná hodnota (např. power_supply=schuko) -> yes
create or replace function osm.svc(variadic vals text[]) returns svc
language plpgsql immutable set search_path = public, extensions as $$
declare v text;
begin
  foreach v in array vals loop
    continue when v is null;
    v := lower(v);
    if v in ('customers','customers_only') then return 'customers_only'; end if;
    if osm.tri(v) <> 'unknown' then return osm.tri(v)::text::svc; end if;
    if v not in ('unknown','') then return 'yes'; end if;
  end loop;
  return 'unknown';
end $$;

create or replace function osm.parse_length_m(v text) returns numeric
language plpgsql immutable set search_path = public, extensions as $$
declare m text[]; n numeric; u text;
begin
  if v is null then return null; end if;
  m := regexp_match(v, '^\s*(\d+)''\s*(?:(\d+)")?\s*$');
  if m is not null then
    return round(m[1]::int * 0.3048 + coalesce(m[2]::int, 0) * 0.0254, 2);
  end if;
  m := regexp_match(v, '^\s*([0-9]+(?:[.,][0-9]+)?)\s*([a-zA-Z''"]*)\s*$');
  if m is null then return null; end if;
  n := replace(m[1], ',', '.')::numeric;
  u := lower(m[2]);
  if u in ('', 'm') then null;
  elsif u = 'ft' then n := round(n * 0.3048, 2);
  else return null; end if;
  return case when n > 0 and n < 100 then n end;   -- nesmysly pryč
end $$;

create or replace function osm.parse_weight_t(v text) returns numeric
language plpgsql immutable set search_path = public, extensions as $$
declare m text[]; n numeric; u text;
begin
  if v is null then return null; end if;
  m := regexp_match(v, '^\s*([0-9]+(?:[.,][0-9]+)?)\s*([a-zA-Z''"]*)\s*$');
  if m is null then return null; end if;
  n := replace(m[1], ',', '.')::numeric;
  u := lower(m[2]);
  if u in ('', 't') then null;
  elsif u = 'kg' then n := n / 1000;
  else return null; end if;
  return case when n > 0 and n < 1000 then round(n, 2) end;
end $$;

create or replace function osm.parse_maxstay_hours(v text) returns int
language plpgsql immutable set search_path = public, extensions as $$
declare m text[]; n numeric;
begin
  if v is null then return null; end if;
  m := regexp_match(lower(v), '^\s*(\d+(?:[.,]\d+)?)\s*(h|hours?|d|days?|weeks?|w)?\s*$');
  if m is null then return null; end if;
  n := replace(m[1], ',', '.')::numeric;
  n := n * case left(coalesce(m[2], 'h'), 1) when 'h' then 1 when 'd' then 24 else 168 end;
  return case when n < 100000 then n::int end;
end $$;

-- spot_kind kandidáta, nebo NULL (5.3)
create or replace function osm.classify(t jsonb) returns text
language sql immutable set search_path = public, extensions as $$
  select case
    when t->>'tourism' = 'caravan_site' then 'caravan_site'
    when t->>'tourism' = 'camp_site' then 'campsite'
    when t->>'amenity' = 'sanitary_dump_station' then 'dump_station'
    when t->>'amenity' = 'parking' and (
         t->>'motorhome' in ('yes','designated') or t->>'overnight' = 'yes'
         or t->>'motorhome_stopover' = 'yes'
         or coalesce(osm.parse_maxstay_hours(t->>'maxstay'), 0) >= 12) then 'parking'
  end
$$;

create or replace function osm.is_gone(t jsonb) returns boolean
language sql immutable set search_path = public, extensions as $$
  select coalesce(t->>'disused' = 'yes', false)
      or exists (select 1 from jsonb_object_keys(t) k where k ~ '^(disused|abandoned|was):')
$$;

-- Hypotéza legality z tagu (7.1). Parkoviště bez explicitního tagu nikdy overnight_allowed.
create or replace function osm.legality_hint(t jsonb, kind text, out status legality, out note text)
language sql immutable set search_path = public, extensions as $$
  select case
      when t->>'overnight' = 'no' then 'day_only'
      when kind = 'caravan_site' then 'overnight_allowed'
      when kind = 'parking' and (t->>'overnight' = 'yes' or t->>'motorhome_stopover' = 'yes') then 'overnight_allowed'
      when kind = 'campsite' and (osm.tri(t->>'caravans') = 'yes' or osm.tri(t->>'motorhome') = 'yes') then 'overnight_allowed'
      else 'unknown' end::legality,
    case
      when t->>'overnight' = 'no' then 'OSM: overnight=no'
      when kind = 'caravan_site' then 'OSM: tourism=caravan_site'
      when kind = 'parking' and (t->>'overnight' = 'yes' or t->>'motorhome_stopover' = 'yes') then 'OSM: overnight/motorhome_stopover=yes'
      when kind = 'campsite' and (osm.tri(t->>'caravans') = 'yes' or osm.tri(t->>'motorhome') = 'yes') then 'OSM: kemp s caravans/motorhome=yes'
    end
$$;

-- Rozparsuje Overpass JSON na kandidáty (bez pracovní tabulky, aby migrace nepotřebovala potvrzení)
create or replace function osm.parse_elements(elements jsonb)
returns table (osm_type text, osm_id bigint, lon float8, lat float8, t jsonb, ver int, ts timestamptz,
               kind0 text, gone boolean)
language sql immutable set search_path = public, extensions as $$
  select x.* from (
    select e->>'type', (e->>'id')::bigint,
           coalesce(e->>'lon', e->'center'->>'lon')::float8,
           coalesce(e->>'lat', e->'center'->>'lat')::float8,
           coalesce(e->'tags', '{}'::jsonb),
           (e->>'version')::int, (e->>'timestamp')::timestamptz,
           osm.classify(coalesce(e->'tags', '{}'::jsonb)),
           osm.is_gone(coalesce(e->'tags', '{}'::jsonb))
    from jsonb_array_elements(elements) e
  ) as x(osm_type, osm_id, lon, lat, t, ver, ts, kind0, gone)
  where x.lon is not null and x.lat is not null and (x.kind0 is not null or x.gone)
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
    osm.svc(p.t->>'drinking_water', p.t->>'water_point', p.t->>'water'),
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

revoke all on function osm.import_elements(jsonb, text, boolean) from public, anon, authenticated;
