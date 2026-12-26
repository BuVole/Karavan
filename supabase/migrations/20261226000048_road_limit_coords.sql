-- Omezení na silnicích: přidat souřadnice nejbližšího bodu omezení (pro odkaz na mapu).
set search_path = public, extensions;
create or replace function public.spot_road_limits(g geography)
 returns jsonb language sql stable security definer
 set search_path to 'public', 'extensions'
as $function$
  select coalesce(jsonb_agg(to_jsonb(x) - 'ord' order by x.ord), '[]'::jsonb) from (
    select ord, kind, value, round(st_distance(r.geom, g))::int as distance_m, r.highway, r.name,
           round(st_y(st_closestpoint(r.geom::geometry, g::geometry))::numeric, 6) as lat,
           round(st_x(st_closestpoint(r.geom::geometry, g::geometry))::numeric, 6) as lon
    from (
      (select 1 as ord, 'height' as kind, r.max_height_m as value, r.geom, r.highway, r.name from osm.restrictions r
        where r.gone_at is null and r.max_height_m is not null and st_dwithin(r.geom, g, 400) order by r.max_height_m, r.geom <-> g limit 1)
      union all
      (select 2, 'weight', r.max_weight_t, r.geom, r.highway, r.name from osm.restrictions r
        where r.gone_at is null and r.max_weight_t is not null and st_dwithin(r.geom, g, 400) order by r.max_weight_t, r.geom <-> g limit 1)
      union all
      (select 3, 'width', r.max_width_m, r.geom, r.highway, r.name from osm.restrictions r
        where r.gone_at is null and r.max_width_m is not null and st_dwithin(r.geom, g, 400) order by r.max_width_m, r.geom <-> g limit 1)
      union all
      (select 4, 'length', r.max_length_m, r.geom, r.highway, r.name from osm.restrictions r
        where r.gone_at is null and r.max_length_m is not null and st_dwithin(r.geom, g, 400) order by r.max_length_m, r.geom <-> g limit 1)
    ) r
  ) x
$function$;
