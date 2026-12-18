-- Podrobnosti v detailu místa z veřejných zdrojů:
--  * info: kontakt, vybavení, kapacita (OSM), sezóna a počet míst (ČSÚ), web/telefon z AI vrstvy jako záloha
--  * nearby: nejbližší LPG, čerpací stanice, supermarket, prádelna (OSM body zájmu, týdenní import)
set search_path = public, extensions;

create table if not exists osm.pois (
  osm_type   text not null,
  osm_id     bigint not null,
  kind       text not null check (kind in ('lpg','fuel','supermarket','laundry')),
  name       text,
  brand      text,
  geom       geography(Point,4326) not null,
  opening_hours text,
  last_import_run bigint,
  gone_at    timestamptz,
  primary key (osm_type, osm_id, kind)
);
create index if not exists osm_pois_geom_gix on osm.pois using gist(geom);
create index if not exists osm_pois_kind_idx on osm.pois(kind) where gone_at is null;
alter table osm.pois enable row level security;
revoke all on osm.pois from anon, authenticated;

create or replace function osm.import_pois(elements jsonb) returns jsonb
language plpgsql volatile security definer set search_path = public, extensions as $$
declare run bigint := (extract(epoch from clock_timestamp()) * 1000)::bigint; n int; g int;
begin
  insert into osm.pois as p (osm_type, osm_id, kind, name, brand, geom, opening_hours, last_import_run, gone_at)
  select x.type, (x.el->>'id')::bigint, k.kind,
         coalesce(x.el->'tags'->>'name', x.el->'tags'->>'brand'), x.el->'tags'->>'brand',
         st_setsrid(st_makepoint(x.lon, x.lat), 4326)::geography, x.el->'tags'->>'opening_hours', run, null
  from (
    select e as el, e->>'type' as type,
           coalesce((e->>'lon')::float8, (e->'center'->>'lon')::float8) as lon,
           coalesce((e->>'lat')::float8, (e->'center'->>'lat')::float8) as lat
    from jsonb_array_elements(elements) e
  ) x
  cross join lateral (
    select 'lpg' as kind where x.el->'tags'->>'amenity' = 'fuel' and x.el->'tags'->>'fuel:lpg' = 'yes'
    union all select 'fuel' where x.el->'tags'->>'amenity' = 'fuel'
    union all select 'supermarket' where x.el->'tags'->>'shop' = 'supermarket'
    union all select 'laundry' where (x.el->'tags'->>'shop' in ('laundry','dry_cleaning') and x.el->'tags'->>'self_service' = 'yes')
                                   or x.el->'tags'->>'amenity' = 'laundry'
  ) k
  where x.lon is not null and x.lat is not null
  on conflict (osm_type, osm_id, kind) do update set name = excluded.name, brand = excluded.brand,
    geom = excluded.geom, opening_hours = excluded.opening_hours, last_import_run = run, gone_at = null;
  get diagnostics n = row_count;
  update osm.pois set gone_at = now() where gone_at is null and last_import_run is distinct from run;
  get diagnostics g = row_count;
  return jsonb_build_object('pois', n, 'gone', g);
end $$;

create or replace function osm.import_pois_from_overpass() returns jsonb
language plpgsql volatile security definer set search_path = public, extensions as $$
declare
  q text := '[out:json][timeout:300];area["ISO3166-1"="CZ"][admin_level=2]->.a;('
    || 'nwr["amenity"="fuel"](area.a);'
    || 'nwr["shop"="supermarket"](area.a);'
    || 'nwr["shop"~"^(laundry|dry_cleaning)$"]["self_service"="yes"](area.a);'
    || 'nwr["amenity"="laundry"](area.a);'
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
        return osm.import_pois(resp.content::jsonb -> 'elements');
      end if;
      errs := errs || format('%s: HTTP %s; ', url, resp.status);
    exception when others then
      errs := errs || format('%s: %s; ', url, sqlerrm);
    end;
  end loop;
  raise exception 'Overpass nedostupný: %', errs;
end $$;
revoke all on function osm.import_pois(jsonb), osm.import_pois_from_overpass() from public, anon, authenticated;

create or replace function spot_nearby(g geography) returns jsonb
language sql stable security definer set search_path = public, extensions as $$
  select coalesce(jsonb_agg(x order by x.ord), '[]'::jsonb) from (
    select k.ord, k.kind, p.name, p.brand, p.opening_hours,
           round(st_distance(p.geom, g))::int as distance_m,
           st_y(p.geom::geometry) as lat, st_x(p.geom::geometry) as lon
    from (values (1, 'lpg'), (2, 'fuel'), (3, 'supermarket'), (4, 'laundry')) k(ord, kind)
    cross join lateral (
      select * from osm.pois p where p.kind = k.kind and p.gone_at is null
        and st_dwithin(p.geom, g, 25000)
      order by p.geom <-> g limit 1
    ) p
  ) x
$$;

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
    'csu_season', (select payload->>'sezona' from f)
  ))
$$;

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
      'info', spot_info(p_id),
      'nearby', spot_nearby(e.geom),
      'parent_name', (select c.parent_name from app.spot_context c where c.spot_id = p_id and c.active),
      'parent_id', (select c.parent_id from app.spot_context c where c.spot_id = p_id and c.active),
      'disclaimer', 'Toto není úřední povolení. Před přespáním zkontrolujte značky a pravidla místa.',
      'attribution', jsonb_build_object(
        'text', 'Mapová data © OpenStreetMap contributors, dostupná pod ODbL.',
        'url', 'https://www.openstreetmap.org/copyright')
    );
end $$;

do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.schedule('osm-pois-cz', '47 2 * * 1', $job$select osm.import_pois_from_overpass()$job$);
  end if;
end $$;
