-- Filtr vozidla: odhad z leteckého snímku (aerial_fit_length_m).
-- vehicle_fit vrací 0 nevejde se, 1 neznámo, 2 vejde se. Nově 3 = vejde se podle odhadu z leteckého snímku
-- (délka místa neuvedená, ale odhad je aspoň tak dlouhý jako vůz a ostatní limity sedí).
-- Ve "strict" režimu (jen kam se vejdu) se zobrazí i 3, řadí se za jistá místa.
set search_path = public, extensions;

create index if not exists vehicle_facts_aerial_len_idx on app.vehicle_facts (spot_id)
  where field = 'aerial_fit_length_m' and status = 'approved';

create or replace function public.vehicle_fit_est(p_spot uuid, max_length numeric, max_height numeric, max_width numeric,
  max_weight numeric, allows_motorhome tri, allows_caravan tri, v jsonb)
 returns integer language plpgsql stable security definer set search_path to 'public', 'extensions'
as $f$
declare f int; a numeric;
begin
  f := vehicle_fit(max_length, max_height, max_width, max_weight, allows_motorhome, allows_caravan, v);
  if f <> 1 or max_length is not null or v is null or veh_need_len(v) is null then return f; end if;
  select max(value_num) into a from app.vehicle_facts
   where spot_id = p_spot and field = 'aerial_fit_length_m' and status = 'approved';
  if a is null then return f; end if;
  if vehicle_fit(a, max_height, max_width, max_weight, allows_motorhome, allows_caravan, v) = 2 then return 3; end if;
  return f;
end $f$;

CREATE OR REPLACE FUNCTION public.api_plan_b(p_id uuid, p_radius_km double precision DEFAULT 25, p_services text[] DEFAULT '{}'::text[], p_vehicle jsonb DEFAULT NULL::jsonb, p_limit integer DEFAULT 5)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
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
           vehicle_fit_est(e.id, e.max_length_m, e.max_height_m, e.max_width_m, e.max_weight_t,
                       e.allows_motorhome, e.allows_caravan, p_vehicle) as fit,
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
      and e.legality_display not in ('forbidden', 'day_only')
      and services_ok(e, coalesce(p_services, '{}'))
      and st_dwithin(e.geom, o.geom, p_radius_km * 1000)
  ), top as (
    select * from c where fit >= 1
    order by (full_n > 0), (case fit when 3 then 1.5 else fit end) desc,
             ((e).legality_display in ('overnight_allowed', 'osm_hint')) desc,
             services_match desc, distance_m
    limit p_limit
  )
  select coalesce(jsonb_agg(spot_list_item(t.e) || jsonb_build_object(
           'distance_m', t.distance_m, 'vehicle_fit', t.fit, 'services_match', t.services_match)
           order by (t.full_n > 0), (case t.fit when 3 then 1.5 else t.fit end) desc,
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
end $function$
;

CREATE OR REPLACE FUNCTION public.api_search_spots(p_bbox double precision[] DEFAULT NULL::double precision[], p_lat double precision DEFAULT NULL::double precision, p_lon double precision DEFAULT NULL::double precision, p_radius_km double precision DEFAULT 25, p_services text[] DEFAULT '{}'::text[], p_legality text DEFAULT 'allowed_or_unknown'::text, p_show_forbidden boolean DEFAULT false, p_fit text DEFAULT 'soft'::text, p_vehicle jsonb DEFAULT NULL::jsonb, p_kinds text[] DEFAULT NULL::text[], p_sort text DEFAULT 'distance'::text, p_limit integer DEFAULT 200, p_offset integer DEFAULT 0, p_extra text[] DEFAULT '{}'::text[])
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare
  pt geography;
  env geography;
  allowed text[];
  min_fit int;
  items jsonb;
  total int;
begin
  perform check_services(p_services);
  if exists (select 1 from unnest(coalesce(p_extra, '{}')) x where x not in ('free', 'year_round', 'pets')) then
    raise exception 'Neznámý filtr.' using errcode = '22023';
  end if;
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
           vehicle_fit_est(e.id, e.max_length_m, e.max_height_m, e.max_width_m, e.max_weight_t,
                       e.allows_motorhome, e.allows_caravan, p_vehicle) as fit,
           e.freshness_score as fs
    from spot_effective e
    where e.status = 'published'
      and e.legality_display = any(allowed)
      and services_ok(e, coalesce(p_services, '{}'))
      and (p_kinds is null or e.spot_kind::text = any(p_kinds))
      and (pt is null or st_dwithin(e.geom, pt, p_radius_km * 1000))
      and (env is null or e.geom && env)
      and (not ('free' = any(p_extra)) or e.fee = 'free')
      and (not ('pets' = any(p_extra)) or e.pets = 'yes')
      and (not ('year_round' = any(p_extra)) or spot_year_round(e.id, e.opening_hours))
  ), page as (
    select *, row_number() over (
      order by (case fit when 3 then 1.5 else fit end) desc,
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
end $function$
;

CREATE OR REPLACE FUNCTION public.api_spots_along(p_line double precision[], p_buffer_km double precision DEFAULT 5, p_services text[] DEFAULT '{}'::text[], p_legality text DEFAULT 'allowed_or_unknown'::text, p_show_forbidden boolean DEFAULT false, p_fit text DEFAULT 'soft'::text, p_vehicle jsonb DEFAULT NULL::jsonb, p_kinds text[] DEFAULT NULL::text[], p_extra text[] DEFAULT '{}'::text[], p_limit integer DEFAULT 300)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare
  line geometry;
  lineg geography;
  len_m float8;
  allowed text[];
  min_fit int;
  items jsonb;
begin
  perform check_services(p_services);
  if exists (select 1 from unnest(coalesce(p_extra, '{}')) x where x not in ('free', 'year_round', 'pets')) then
    raise exception 'Neznámý filtr.' using errcode = '22023';
  end if;
  if p_line is null or array_ndims(p_line) <> 2 or array_length(p_line, 2) <> 2
     or array_length(p_line, 1) < 2 or array_length(p_line, 1) > 600 then
    raise exception 'Trasa musí mít 2 až 600 bodů [lon, lat].' using errcode = '22023';
  end if;
  if p_buffer_km <= 0 or p_buffer_km > 30 then raise exception 'Vzdálenost od trasy 0–30 km.' using errcode = '22023'; end if;
  if p_limit < 1 or p_limit > 500 then raise exception 'limit 1 až 500' using errcode = '22023'; end if;
  allowed := legality_allowed(p_legality, p_show_forbidden);
  min_fit := case when p_fit = 'strict' then 2 else 1 end;

  select st_setsrid(st_makeline(array_agg(st_makepoint(p_line[i][1], p_line[i][2]) order by i)), 4326)
    into line from generate_subscripts(p_line, 1) i;
  lineg := line::geography;
  len_m := st_length(lineg);
  if len_m > 3000000 then raise exception 'Trasa je delší než 3000 km.' using errcode = '22023'; end if;

  with base as (
    select e,
           vehicle_fit_est(e.id, e.max_length_m, e.max_height_m, e.max_width_m, e.max_weight_t,
                       e.allows_motorhome, e.allows_caravan, p_vehicle) as fit,
           st_distance(e.geom, lineg) as off_m,
           st_linelocatepoint(line, e.geom::geometry) * len_m as along_m
    from spot_effective e
    where e.status = 'published'
      and e.geom && st_expand(line, p_buffer_km / 60.0)::geography   -- hrubý předvýběr (~stupně)
      and st_dwithin(e.geom, lineg, p_buffer_km * 1000)
      and e.legality_display = any(allowed)
      and services_ok(e, coalesce(p_services, '{}'))
      and (p_kinds is null or e.spot_kind::text = any(p_kinds))
      and (not ('free' = any(p_extra)) or e.fee = 'free')
      and (not ('pets' = any(p_extra)) or e.pets = 'yes')
      and (not ('year_round' = any(p_extra)) or spot_year_round(e.id, e.opening_hours))
  )
  select coalesce(jsonb_agg(spot_list_item(b.e) || jsonb_build_object(
           'distance_m', round(b.off_m), 'along_km', round((b.along_m / 1000)::numeric, 1), 'vehicle_fit', b.fit)
           order by b.along_m), '[]'::jsonb)
    into items
  from (select * from base where fit >= min_fit order by along_m limit p_limit) b;

  return jsonb_build_object('items', items, 'route_km', round((len_m / 1000)::numeric, 1),
    'attribution', jsonb_build_object('text', 'Mapová data © OpenStreetMap contributors, dostupná pod ODbL.',
                                      'url', 'https://www.openstreetmap.org/copyright'));
end $function$
;
