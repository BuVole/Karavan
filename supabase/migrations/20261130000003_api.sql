-- API pro appku jako funkce v databázi (Supabase RPC: supabase.rpc('api_search_spots', {...})).
-- Nahrazuje dřívější FastAPI server. Kontrakt odpovídá zadání 4.2.
--
-- Bezpečnost:
--   * Tabulky mají zapnuté RLS a role anon/authenticated k nim nemají přímý přístup.
--   * Veřejné čtení jde jen přes funkce api_* (security definer): ukazují jen publikovaná místa
--     a hlídají velikost výřezu, aby nešla stáhnout celá databáze jedním voláním.
--   * Schémata osm / partner / app nejsou přes Supabase API vystavená vůbec.
set search_path = public, extensions;

-- ------------------------------------------------------------ zámky
do $$
declare t record;
begin
  for t in select tablename from pg_tables where schemaname = 'public' and tablename <> 'spatial_ref_sys' loop
    execute format('alter table public.%I enable row level security', t.tablename);
  end loop;
end $$;
revoke all on all tables in schema public from anon, authenticated;
revoke all on all sequences in schema public from anon, authenticated;
alter view spot_effective set (security_invoker = true);
revoke all on spot_effective from anon, authenticated;

-- Profil a vozidlo: přihlášený uživatel vidí a mění jen své (fáze 1 je využije)
create policy profiles_own_select on profiles for select to authenticated using (id = auth.uid());
create policy profiles_own_update on profiles for update to authenticated using (id = auth.uid()) with check (id = auth.uid());
grant select on profiles to authenticated;
grant update (display_name, locale, marketing_opt_in) on profiles to authenticated;

create policy vehicles_own on vehicles for all to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());
grant select, insert, update, delete on vehicles to authenticated;

-- Po registraci v Supabase Auth založit profil
create or replace function handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.profiles (id) values (new.id) on conflict do nothing;
  return new;
end $$;
drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users
  for each row execute function handle_new_user();

-- ------------------------------------------------------------ pomocné funkce
create or replace function veh_num(v jsonb, k text) returns numeric
language sql immutable as $$ select nullif(v ->> k, '')::numeric $$;

-- Délka pro filtr maxlength: u soupravy celková délka (ROZHODNUTI.md bod 2)
create or replace function veh_need_len(v jsonb) returns numeric
language sql immutable as $$
  select coalesce(veh_num(v, 'combined_length'),
                  case when veh_num(v, 'length') is not null and veh_num(v, 'trailer_length') is not null
                       then veh_num(v, 'length') + veh_num(v, 'trailer_length') end,
                  veh_num(v, 'length'))
$$;

-- 2 = určitě se vejde, 1 = limit neznámý, 0 = nevejde se / nesmí
create or replace function vehicle_fit(
  max_length numeric, max_height numeric, max_width numeric, max_weight numeric,
  allows_motorhome tri, allows_caravan tri, v jsonb
) returns int language sql immutable as $$
  with p as (
    select v ->> 'type' as t, veh_need_len(v) as l, veh_num(v, 'height') as h,
           veh_num(v, 'width') as w, veh_num(v, 'weight') as wt
  )
  select case
    when v is null then 1
    when l is null and h is null and w is null and wt is null
         and coalesce(t, 'other') not in ('car_trailer', 'motorhome', 'van') then 1
    when (l is not null and max_length is not null and max_length < l)
      or (h is not null and max_height is not null and max_height < h)
      or (w is not null and max_width is not null and max_width < w)
      or (wt is not null and max_weight is not null and max_weight < wt)
      or (t = 'car_trailer' and allows_caravan = 'no')
      or (t in ('motorhome', 'van') and allows_motorhome = 'no') then 0
    when (l is not null and max_length is null)
      or (h is not null and max_height is null)
      or (w is not null and max_width is null)
      or (wt is not null and max_weight is null)
      or (t = 'car_trailer' and allows_caravan = 'unknown')
      or (t in ('motorhome', 'van') and allows_motorhome = 'unknown') then 1
    else 2
  end from p
$$;

create or replace function legality_allowed(mode text, show_forbidden boolean) returns text[]
language plpgsql immutable as $$
declare r text[];
begin
  r := case mode
    when 'allowed' then array['overnight_allowed', 'osm_hint']
    -- VÝCHOZÍ: povolené + neznámé (šedě), viz ROZHODNUTI.md bod 5
    when 'allowed_or_unknown' then array['overnight_allowed', 'osm_hint', 'unknown']
    when 'all' then array['overnight_allowed', 'osm_hint', 'unknown', 'day_only']
  end;
  if r is null then
    raise exception 'Neznámý režim legality: %', mode using errcode = '22023';
  end if;
  return case when show_forbidden then array_append(r, 'forbidden') else r end;
end $$;

create or replace function check_services(services text[]) returns void
language plpgsql immutable as $$
declare s text;
begin
  foreach s in array coalesce(services, '{}') loop
    if s not in ('water', 'dump_station', 'electricity', 'laundry', 'sanitary') then
      raise exception 'Neznámá služba: %. Povolené: water, dump_station, electricity, laundry, sanitary', s
        using errcode = '22023';
    end if;
  end loop;
end $$;

-- „sociálka“ = toalety NEBO sprchy (6.6)
create or replace function services_ok(e spot_effective, services text[]) returns boolean
language sql stable as $$
  select (not 'water' = any(services) or svc_ok(e.water))
     and (not 'dump_station' = any(services) or svc_ok(e.dump_station))
     and (not 'electricity' = any(services) or svc_ok(e.electricity))
     and (not 'laundry' = any(services) or svc_ok(e.laundry))
     and (not 'sanitary' = any(services) or svc_ok(e.toilets) or svc_ok(e.showers))
$$;

create or replace function spot_list_item(e spot_effective) returns jsonb
language sql stable set search_path = public, extensions as $$
  select jsonb_build_object(
    'id', e.id, 'name', e.name, 'spot_kind', e.spot_kind,
    'lon', st_x(e.geom::geometry), 'lat', st_y(e.geom::geometry),
    'legality_display', e.legality_display, 'legality_verified_at', e.legality_verified_at,
    'freshness_score', e.freshness_score, 'freshness_at', e.freshness_at,
    'fee', e.fee, 'is_demo', e.is_demo,
    'water', e.water, 'dump_station', e.dump_station, 'electricity', e.electricity,
    'laundry', e.laundry, 'toilets', e.toilets, 'showers', e.showers,
    'full_reports', (select count(*) from app.occupancy_reports o
                     where o.spot_id = e.id and o.state = 'full' and o.expires_at > now())
  )
$$;

-- ------------------------------------------------------------ API
-- GET /v1/spots  ->  api_search_spots
create or replace function api_search_spots(
  p_bbox float8[] default null,          -- [minLon, minLat, maxLon, maxLat]
  p_lat float8 default null,
  p_lon float8 default null,
  p_radius_km float8 default 25,
  p_services text[] default '{}',
  p_legality text default 'allowed_or_unknown',
  p_show_forbidden boolean default false,
  p_fit text default 'soft',              -- strict = jen kam se určitě vejdu
  p_vehicle jsonb default null,           -- {type, length, trailer_length, combined_length, height, width, weight}
  p_kinds text[] default null,
  p_sort text default 'distance',         -- distance | freshness
  p_limit int default 200,
  p_offset int default 0
) returns jsonb
language plpgsql stable security definer set search_path = public, extensions as $$
declare
  pt geography;
  env geography;
  allowed text[];
  min_fit int;
  items jsonb;
  total int;
begin
  perform check_services(p_services);
  allowed := legality_allowed(p_legality, p_show_forbidden);
  if p_fit not in ('soft', 'strict') then raise exception 'fit musí být soft nebo strict' using errcode = '22023'; end if;
  if p_sort not in ('distance', 'freshness') then raise exception 'sort musí být distance nebo freshness' using errcode = '22023'; end if;
  if p_limit < 1 or p_limit > 500 then raise exception 'limit musí být 1 až 500' using errcode = '22023'; end if;
  min_fit := case when p_fit = 'strict' then 2 else 1 end;

  if p_lat is not null and p_lon is not null then
    if p_radius_km <= 0 or p_radius_km > 150 then
      raise exception 'Okruh max 150 km.' using errcode = '22023';
    end if;
    pt := st_setsrid(st_makepoint(p_lon, p_lat), 4326)::geography;
  elsif p_bbox is not null then
    if array_length(p_bbox, 1) <> 4 or not (p_bbox[1] < p_bbox[3] and p_bbox[2] < p_bbox[4]) then
      raise exception 'bbox musí být [minLon, minLat, maxLon, maxLat].' using errcode = '22023';
    end if;
    if (p_bbox[3] - p_bbox[1]) * (p_bbox[4] - p_bbox[2]) > 16 then
      raise exception 'Výřez je příliš velký. Přibližte mapu, nebo použijte offline balíček.' using errcode = '22023';
    end if;
    env := st_makeenvelope(p_bbox[1], p_bbox[2], p_bbox[3], p_bbox[4], 4326)::geography;
  else
    raise exception 'Zadejte bbox, nebo lat a lon.' using errcode = '22023';
  end if;

  with base as (
    select e,
           case when pt is not null then st_distance(e.geom, pt) end as distance_m,
           vehicle_fit(e.max_length_m, e.max_height_m, e.max_width_m, e.max_weight_t,
                       e.allows_motorhome, e.allows_caravan, p_vehicle) as fit,
           e.freshness_score as fs
    from spot_effective e
    where e.status = 'published'
      and e.legality_display = any(allowed)
      and services_ok(e, coalesce(p_services, '{}'))
      and (p_kinds is null or e.spot_kind::text = any(p_kinds))
      and (pt is null or st_dwithin(e.geom, pt, p_radius_km * 1000))
      and (env is null or e.geom && env)
  ), page as (
    select *, row_number() over (
      order by fit desc,
               case when p_sort = 'freshness' then fs end desc nulls last,
               distance_m nulls last, fs desc) as rn
    from base where fit >= min_fit
  )
  select coalesce(jsonb_agg(spot_list_item(p.e) ||
           jsonb_build_object('distance_m', p.distance_m, 'vehicle_fit', p.fit) order by p.rn), '[]'::jsonb),
         count(*)
  into items, total
  from page p where p.rn > p_offset and p.rn <= p_offset + p_limit + 1;

  return jsonb_build_object(
    'items', case when total > p_limit then items - (jsonb_array_length(items) - 1) else items end,
    'has_more', total > p_limit,
    'attribution', jsonb_build_object(
      'text', 'Mapová data © OpenStreetMap contributors, dostupná pod ODbL.',
      'url', 'https://www.openstreetmap.org/copyright')
  );
end $$;

-- GET /v1/spots/{id}  ->  api_spot_detail
-- Porovnání s vozidlem a texty skládá klient z limitů v odpovědi.
create or replace function api_spot_detail(p_id uuid, p_all_reviews boolean default false) returns jsonb
language plpgsql stable security definer set search_path = public, extensions as $$
declare
  e spot_effective;
  j jsonb;
begin
  select * into e from spot_effective where id = p_id;
  if not found or e.status not in ('published', 'archived') then
    raise exception 'Místo nenalezeno.' using errcode = 'P0002';
  end if;
  if e.redirect_to is not null then
    -- po sloučení duplicit (7.2) klient přejde na nové ID
    return jsonb_build_object('redirect_to', e.redirect_to);
  end if;
  j := to_jsonb(e) - 'geom';
  return (select jsonb_object_agg(k, v) from jsonb_each(j) as x(k, v) where k not like '%\_src')
    || jsonb_build_object(
      'lon', st_x(e.geom::geometry), 'lat', st_y(e.geom::geometry),
      'field_sources', (select jsonb_object_agg(left(k, -4), v) from jsonb_each(j) as x(k, v) where k like '%\_src'),
      'sources', coalesce((select jsonb_agg(jsonb_build_object(
          'source_kind', s.source_kind, 'source_name', s.source_name, 'external_id', s.external_id,
          'source_url', s.source_url, 'license', s.license, 'imported_at', s.imported_at) order by s.source_kind)
        from spot_sources s where s.spot_id = p_id and s.revoked_at is null), '[]'),
      'occupancy_24h', coalesce((select jsonb_agg(x order by x.n desc) from (
          select state, count(*)::int as n, max(created_at) as last_at from app.occupancy_reports
          where spot_id = p_id and expires_at > now() group by state) x), '[]'),
      'safety_12m', coalesce((select jsonb_agg(x order by x.n desc) from (
          select type, count(*)::int as n, max(happened_on) as last_on from app.safety_reports
          where spot_id = p_id and status = 'approved' and created_at > now() - interval '12 months'
          group by type) x), '[]'),
      'reviews', coalesce((select jsonb_agg(x order by x.created_at desc) from (
          select r.id, r.rating, r.body, r.visited_on, r.created_at,
                 case when r.user_id is null or pr.status <> 'active' then 'smazaný uživatel'
                      else coalesce(pr.display_name, 'uživatel') end as author
          from app.reviews r left join profiles pr on pr.id = r.user_id
          where r.spot_id = p_id and r.status = 'approved' and r.deleted_at is null
            and (p_all_reviews or r.created_at > now() - interval '12 months')
          order by r.created_at desc limit 20) x), '[]'),
      'photos', coalesce((select jsonb_agg(jsonb_build_object('id', ph.id, 'storage_key', ph.storage_key,
          'width', ph.width, 'height', ph.height, 'license', ph.license))
        from app.photos ph where ph.spot_id = p_id and ph.status = 'approved' and ph.deleted_at is null), '[]'),
      'rules', (select jsonb_build_object('title', rp.title, 'body_md', rp.body_md, 'updated_at', rp.updated_at,
                  'disclaimer', 'Není právní rada.')
                from app.rules_pages rp where rp.country_code = e.country_code and rp.region is null
                order by rp.updated_at desc limit 1),
      'disclaimer', 'Toto není úřední povolení. Před přespáním zkontrolujte značky a pravidla místa.',
      'attribution', jsonb_build_object(
        'text', 'Mapová data © OpenStreetMap contributors, dostupná pod ODbL.',
        'url', 'https://www.openstreetmap.org/copyright')
    );
end $$;

-- GET /v1/spots/{id}/alternatives  ->  api_plan_b  (8.3)
create or replace function api_plan_b(
  p_id uuid,
  p_radius_km float8 default 25,
  p_services text[] default '{}',
  p_vehicle jsonb default null,
  p_limit int default 5
) returns jsonb
language plpgsql stable security definer set search_path = public, extensions as $$
declare
  o spot_effective;
  items jsonb;
  n int;
begin
  perform check_services(p_services);
  if p_radius_km <= 0 or p_radius_km > 150 then raise exception 'Okruh max 150 km.' using errcode = '22023'; end if;
  if p_limit < 3 or p_limit > 5 then raise exception 'limit musí být 3 až 5' using errcode = '22023'; end if;
  select * into o from spot_effective where id = p_id and status = 'published';
  if not found then raise exception 'Místo nenalezeno.' using errcode = 'P0002'; end if;

  with c as (
    select e,
           st_distance(e.geom, o.geom) as distance_m,
           vehicle_fit(e.max_length_m, e.max_height_m, e.max_width_m, e.max_weight_t,
                       e.allows_motorhome, e.allows_caravan, p_vehicle) as fit,
           -- „ideálně stejné služby“: kolik služeb výchozího místa má i alternativa
           (case when svc_ok(o.water) then svc_ok(e.water)::int else 0 end
          + case when svc_ok(o.dump_station) then svc_ok(e.dump_station)::int else 0 end
          + case when svc_ok(o.electricity) then svc_ok(e.electricity)::int else 0 end
          + case when svc_ok(o.laundry) then svc_ok(e.laundry)::int else 0 end
          + case when svc_ok(o.toilets) then svc_ok(e.toilets)::int else 0 end
          + case when svc_ok(o.showers) then svc_ok(e.showers)::int else 0 end) as services_match,
           (select count(*) from app.occupancy_reports r
             where r.spot_id = e.id and r.state = 'full' and r.expires_at > now()) as full_n
    from spot_effective e
    where e.status = 'published' and e.id <> p_id
      and e.legality_display not in ('forbidden', 'day_only')  -- plán B je na přespání: nikdy zakázané ani jen denní
      and services_ok(e, coalesce(p_services, '{}'))
      and st_dwithin(e.geom, o.geom, p_radius_km * 1000)
  ), top as (
    select * from c where fit >= 1
    order by (full_n > 0), fit desc,
             ((e).legality_display in ('overnight_allowed', 'osm_hint')) desc,
             services_match desc, distance_m
    limit p_limit
  )
  select coalesce(jsonb_agg(spot_list_item(t.e) || jsonb_build_object(
           'distance_m', t.distance_m, 'vehicle_fit', t.fit, 'services_match', t.services_match)
           order by (t.full_n > 0), t.fit desc,
                    ((t.e).legality_display in ('overnight_allowed', 'osm_hint')) desc,
                    t.services_match desc, t.distance_m), '[]'::jsonb),
         count(*)
  into items, n from top t;

  return jsonb_build_object(
    'origin', spot_list_item(o),
    'radius_km', p_radius_km,
    'items', items,
    'message', case
      when n = 0 then format('V okruhu %s km nic vhodného. Zkuste okruh rozšířit.', p_radius_km)
      when n < 3 then format('V okruhu %s km jen %s možnost(i). Rozšířením okruhu najdete víc.', p_radius_km, n)
    end
  );
end $$;

-- GET /v1/rules
create or replace function api_rules(p_country text) returns jsonb
language sql stable security definer set search_path = public, extensions as $$
  select jsonb_build_object(
    'items', coalesce((select jsonb_agg(jsonb_build_object('country_code', country_code, 'region', region,
               'title', title, 'body_md', body_md, 'updated_at', updated_at))
             from app.rules_pages where country_code = upper(p_country)), '[]'),
    'disclaimer', 'Není právní rada.')
$$;

-- GET /v1/export/osm-derivative: jen vrstva osm.* (ODbL 1.0), nikdy partner.* ani app.*
create or replace function api_osm_export() returns jsonb
language sql stable security definer set search_path = public, extensions as $$
  select jsonb_build_object(
    'type', 'FeatureCollection',
    'license', 'ODbL-1.0',
    'attribution', '© OpenStreetMap contributors',
    'features', coalesce(jsonb_agg(jsonb_build_object(
        'type', 'Feature',
        'id', osm_type || '/' || osm_id,
        'geometry', st_asgeojson(geom::geometry)::jsonb,
        'properties', tags) order by osm_type, osm_id), '[]'))
  from osm.objects where gone_at is null
$$;

-- ------------------------------------------------------------ práva na funkce
revoke execute on all functions in schema public from public, anon, authenticated;
grant execute on function
  api_search_spots(float8[], float8, float8, float8, text[], text, boolean, text, jsonb, text[], text, int, int),
  api_spot_detail(uuid, boolean),
  api_plan_b(uuid, float8, text[], jsonb, int),
  api_rules(text),
  api_osm_export()
to anon, authenticated;
