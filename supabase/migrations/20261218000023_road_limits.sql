-- Omezení na silnicích kolem místa (OSM: maxheight / maxweight / maxwidth / maxlength na cestách a podjezdech).
-- Kempy samy rozměrové limity skoro neuvádějí; reálné omezení bývá na příjezdu. Ukazuje se v detailu
-- jako upozornění „do 400 m“ (vzdušnou čarou, nemusí ležet přímo na trase). ROZHODNUTI.md bod 27.
set search_path = public, extensions;

create table if not exists osm.restrictions (
  osm_type   text not null,
  osm_id     bigint not null,
  geom       geography(Point,4326) not null,
  highway    text,
  name       text,
  max_height_m numeric(4,2),
  max_weight_t numeric(5,2),
  max_width_m  numeric(4,2),
  max_length_m numeric(5,2),
  last_import_run bigint,
  gone_at    timestamptz,
  primary key (osm_type, osm_id)
);
create index if not exists osm_restrictions_geom_gix on osm.restrictions using gist(geom);
alter table osm.restrictions enable row level security;
revoke all on osm.restrictions from anon, authenticated;

create or replace function osm.import_restrictions(elements jsonb) returns jsonb
language plpgsql volatile security definer set search_path = public, extensions as $$
declare run bigint := (extract(epoch from clock_timestamp()) * 1000)::bigint; n int; g int;
begin
  insert into osm.restrictions as r (osm_type, osm_id, geom, highway, name,
    max_height_m, max_weight_t, max_width_m, max_length_m, last_import_run, gone_at)
  select x.type, (x.el->>'id')::bigint, st_setsrid(st_makepoint(x.lon, x.lat), 4326)::geography,
         x.el->'tags'->>'highway', coalesce(x.el->'tags'->>'name', x.el->'tags'->>'ref'),
         osm.parse_length_m(x.el->'tags'->>'maxheight'), osm.parse_weight_t(x.el->'tags'->>'maxweight'),
         osm.parse_length_m(x.el->'tags'->>'maxwidth'), osm.parse_length_m(x.el->'tags'->>'maxlength'),
         run, null
  from (
    select e as el, e->>'type' as type,
           coalesce((e->>'lon')::float8, (e->'center'->>'lon')::float8) as lon,
           coalesce((e->>'lat')::float8, (e->'center'->>'lat')::float8) as lat
    from jsonb_array_elements(elements) e
  ) x
  where x.lon is not null and x.lat is not null
    and coalesce(osm.parse_length_m(x.el->'tags'->>'maxheight'), osm.parse_weight_t(x.el->'tags'->>'maxweight'),
                 osm.parse_length_m(x.el->'tags'->>'maxwidth'), osm.parse_length_m(x.el->'tags'->>'maxlength')) is not null
  on conflict (osm_type, osm_id) do update set geom = excluded.geom, highway = excluded.highway, name = excluded.name,
    max_height_m = excluded.max_height_m, max_weight_t = excluded.max_weight_t, max_width_m = excluded.max_width_m,
    max_length_m = excluded.max_length_m, last_import_run = run, gone_at = null;
  get diagnostics n = row_count;
  update osm.restrictions set gone_at = now() where gone_at is null and last_import_run is distinct from run;
  get diagnostics g = row_count;
  return jsonb_build_object('restrictions', n, 'gone', g);
end $$;

create or replace function osm.import_restrictions_from_overpass() returns jsonb
language plpgsql volatile security definer set search_path = public, extensions as $$
declare
  q text := '[out:json][timeout:300];area["ISO3166-1"="CZ"][admin_level=2]->.a;('
    || 'way["highway"]["maxheight"](area.a);way["highway"]["maxweight"](area.a);'
    || 'way["highway"]["maxwidth"](area.a);way["highway"]["maxlength"](area.a);'
    || 'node["maxheight"](area.a);'
    || ');out center tags;';
  urls text[] := array['https://overpass-api.de/api/interpreter',
                       'https://overpass.private.coffee/api/interpreter',
                       'https://maps.mail.ru/osm/tools/overpass/api/interpreter'];
  url text; resp record; errs text := '';
begin
  perform extensions.http_set_curlopt('CURLOPT_TIMEOUT', '330');
  foreach url in array urls loop
    begin
      select * into resp from extensions.http((
        'POST', url, array[extensions.http_header('User-Agent', 'stani-import/0.1 (Supabase pg_cron)')],
        'application/x-www-form-urlencoded', 'data=' || extensions.urlencode(q))::extensions.http_request);
      if resp.status = 200 and left(ltrim(resp.content), 1) = '{' then
        return osm.import_restrictions(resp.content::jsonb -> 'elements');
      end if;
      errs := errs || format('%s: HTTP %s; ', url, resp.status);
    exception when others then
      errs := errs || format('%s: %s; ', url, sqlerrm);
    end;
  end loop;
  raise exception 'Overpass nedostupný: %', errs;
end $$;
revoke all on function osm.import_restrictions(jsonb), osm.import_restrictions_from_overpass() from public, anon, authenticated;

-- nejpřísnější omezení každého druhu do 400 m od místa
create or replace function spot_road_limits(g geography) returns jsonb
language sql stable security definer set search_path = public, extensions as $$
  select coalesce(jsonb_agg(x order by x.ord), '[]'::jsonb) from (
    select 1 as ord, 'height' as kind, r.max_height_m as value, round(st_distance(r.geom, g))::int as distance_m, r.highway, r.name
      from (select * from osm.restrictions r where r.gone_at is null and r.max_height_m is not null and st_dwithin(r.geom, g, 400)
            order by r.max_height_m, r.geom <-> g limit 1) r
    union all
    select 2, 'weight', r.max_weight_t, round(st_distance(r.geom, g))::int, r.highway, r.name
      from (select * from osm.restrictions r where r.gone_at is null and r.max_weight_t is not null and st_dwithin(r.geom, g, 400)
            order by r.max_weight_t, r.geom <-> g limit 1) r
    union all
    select 3, 'width', r.max_width_m, round(st_distance(r.geom, g))::int, r.highway, r.name
      from (select * from osm.restrictions r where r.gone_at is null and r.max_width_m is not null and st_dwithin(r.geom, g, 400)
            order by r.max_width_m, r.geom <-> g limit 1) r
    union all
    select 4, 'length', r.max_length_m, round(st_distance(r.geom, g))::int, r.highway, r.name
      from (select * from osm.restrictions r where r.gone_at is null and r.max_length_m is not null and st_dwithin(r.geom, g, 400)
            order by r.max_length_m, r.geom <-> g limit 1) r
  ) x
$$;

-- spot_info rozšířit o omezení na příjezdu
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
    'road_limits', (select nullif(spot_road_limits(s.geom), '[]'::jsonb) from spots s where s.id = p_id)
  ))
$$;

do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.schedule('osm-restrictions-cz', '7 3 * * 1', $job$select osm.import_restrictions_from_overpass()$job$);
  end if;
end $$;
