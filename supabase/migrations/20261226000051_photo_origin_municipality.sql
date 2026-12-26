-- 1) Fotky v detailu: nejdřív od provozovatele, pak od karavanistů (pole "by").
-- 2) Obec v souhrnu: u části obce (suburb) vrátit i nadřazené město, např. "Řepy, Praha".
set search_path = public, extensions;

create or replace function public.spot_municipality(g geography)
 returns jsonb language sql stable security definer set search_path to 'public', 'extensions'
as $f$
  select jsonb_build_object('name', p.name, 'kind', p.place,
    'parent', case when p.place = 'suburb' then
      (select c.name from osm.places c where c.place in ('city', 'town') and st_dwithin(c.geom, p.geom, 20000)
        order by (c.place <> 'city'), c.geom <-> p.geom limit 1) end)
  from osm.places p
  where p.place in ('city', 'town', 'village', 'suburb') and st_dwithin(p.geom, g, 6000)
  order by p.geom <-> g limit 1
$f$;

do $$
declare d text := pg_get_functiondef('public.spot_info_base(uuid)'::regprocedure);
  o1 text := $o$jsonb_build_object('path', ph.path, 'category', ph.category) order by ph.category, ph.id$o$;
  n1 text := $n$jsonb_build_object('path', ph.path, 'category', ph.category, 'by', case when ph.user_id is null then 'operator' else 'user' end) order by (ph.user_id is not null), ph.category, ph.id$n$;
  o2 text := $o$'year_round', (select case$o$;
  n2 text := $n$'municipality_info', (select spot_municipality(s.geom) from spots s where s.id = p_id),
    'year_round', (select case$n$;
begin
  if position(o1 in d) = 0 or position(o2 in d) = 0 then raise exception 'spot_info_base: nenalezen očekávaný text'; end if;
  d := replace(replace(d, o1, n1), o2, n2);
  execute d;
end $$;
