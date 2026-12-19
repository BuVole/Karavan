-- Plán cesty: místa podél trasy (trasu počítá prohlížeč přes Valhalla podle rozměrů vozu).
-- Prohlížeč pošle zjednodušenou linii (max 600 bodů); vrátíme místa do p_buffer_km od ní,
-- seřazená podle vzdálenosti od startu po trase. ROZHODNUTI.md bod 37.
set search_path = public, extensions;

insert into app.config (key, value) values ('router', '"valhalla"')
on conflict (key) do nothing;

create or replace function api_spots_along(
  p_line float8[],                        -- [[lon, lat], ...]
  p_buffer_km float8 default 5,
  p_services text[] default '{}',
  p_legality text default 'allowed_or_unknown',
  p_show_forbidden boolean default false,
  p_fit text default 'soft',
  p_vehicle jsonb default null,
  p_kinds text[] default null,
  p_extra text[] default '{}',
  p_limit int default 300
) returns jsonb
language plpgsql stable security definer set search_path = public, extensions as $$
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
           vehicle_fit(e.max_length_m, e.max_height_m, e.max_width_m, e.max_weight_t,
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
end $$;
revoke all on function api_spots_along(float8[], float8, text[], text, boolean, text, jsonb, text[], text[], int) from public;
grant execute on function api_spots_along(float8[], float8, text[], text, boolean, text, jsonb, text[], text[], int) to anon, authenticated;
