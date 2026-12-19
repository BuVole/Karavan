-- Obce a místní části ČR z OSM pro našeptávač (hledání i plán cesty). Nominatim našeptávání zakazuje,
-- proto vlastní tabulka; přesné adresy dál dohledá Nominatim až na Enter. ROZHODNUTI.md bod 40.
set search_path = public, extensions;

create table if not exists osm.places (
  osm_type   text not null,
  osm_id     bigint not null,
  name       text not null,
  name_norm  text not null,           -- bez diakritiky, malými
  place      text not null,           -- city | town | village | hamlet | suburb
  population int,
  county     text,                    -- okres / vyšší celek, pokud je v tagu is_in
  geom       geography(Point, 4326) not null,
  primary key (osm_type, osm_id)
);
create index if not exists osm_places_norm_idx on osm.places (name_norm text_pattern_ops);
create index if not exists osm_places_trgm_idx on osm.places using gin (name_norm gin_trgm_ops);
alter table osm.places enable row level security;
revoke all on osm.places from anon, authenticated;

create or replace function osm.norm(t text) returns text
language sql immutable set search_path = public, extensions as $$ select lower(unaccent(coalesce(t, ''))) $$;

create or replace function osm.import_places(elements jsonb) returns jsonb
language plpgsql volatile security definer set search_path = public, extensions as $$
declare n int;
begin
  insert into osm.places as p (osm_type, osm_id, name, name_norm, place, population, county, geom)
  select e->>'type', (e->>'id')::bigint, e->'tags'->>'name', osm.norm(e->'tags'->>'name'), e->'tags'->>'place',
         nullif(regexp_replace(coalesce(e->'tags'->>'population', ''), '[^0-9]', '', 'g'), '')::int,
         coalesce(e->'tags'->>'is_in:county', e->'tags'->>'is_in:district'),
         st_setsrid(st_makepoint(coalesce((e->>'lon')::float8, (e->'center'->>'lon')::float8),
                                 coalesce((e->>'lat')::float8, (e->'center'->>'lat')::float8)), 4326)::geography
  from jsonb_array_elements(elements) e
  where e->'tags'->>'name' is not null and coalesce(e->>'lon', e->'center'->>'lon') is not null
  on conflict (osm_type, osm_id) do update set name = excluded.name, name_norm = excluded.name_norm,
    place = excluded.place, population = excluded.population, county = excluded.county, geom = excluded.geom;
  get diagnostics n = row_count;
  return jsonb_build_object('places', n);
end $$;

create or replace function osm.import_places_from_overpass() returns jsonb
language plpgsql volatile security definer set search_path = public, extensions as $$
declare
  q text := '[out:json][timeout:300];area["ISO3166-1"="CZ"][admin_level=2]->.a;'
    || 'node["place"~"^(city|town|village|hamlet|suburb)$"]["name"](area.a);out body;';
  urls text[] := array['https://overpass-api.de/api/interpreter', 'https://maps.mail.ru/osm/tools/overpass/api/interpreter',
                       'https://overpass.private.coffee/api/interpreter'];
  url text; resp record; errs text := '';
begin
  perform extensions.http_set_curlopt('CURLOPT_TIMEOUT', '330');
  foreach url in array urls loop
    begin
      select * into resp from extensions.http((
        'POST', url, array[extensions.http_header('User-Agent', 'stani-import/0.1 (Supabase pg_cron)')],
        'application/x-www-form-urlencoded', 'data=' || extensions.urlencode(q))::extensions.http_request);
      if resp.status = 200 and left(ltrim(resp.content), 1) = '{' then
        return osm.import_places(resp.content::jsonb -> 'elements');
      end if;
      errs := errs || format('%s: HTTP %s; ', url, resp.status);
    exception when others then errs := errs || format('%s: %s; ', url, sqlerrm);
    end;
  end loop;
  raise exception 'Overpass nedostupný: %', errs;
end $$;
revoke all on function osm.import_places(jsonb), osm.import_places_from_overpass() from public, anon, authenticated;

-- našeptávač: nejdřív začátek názvu, větší obce dřív; s polohou vrací i nejbližší okolí
create or replace function api_find_places(p_q text, p_limit int default 6) returns jsonb
language plpgsql stable security definer set search_path = public, extensions as $$
declare q text := osm.norm(btrim(p_q));
begin
  if length(q) < 2 then return '[]'::jsonb; end if;
  return coalesce((select jsonb_agg(x) from (
    select p.name, p.place, p.county,
           round(st_y(p.geom::geometry)::numeric, 5) as lat, round(st_x(p.geom::geometry)::numeric, 5) as lon
    from osm.places p
    where p.name_norm like q || '%' or (length(q) >= 4 and p.name_norm like '% ' || q || '%')
    order by (p.name_norm like q || '%') desc,
             case p.place when 'city' then 0 when 'town' then 1 when 'village' then 2 when 'suburb' then 3 else 4 end,
             coalesce(p.population, 0) desc, p.name
    limit least(greatest(p_limit, 1), 10)) x), '[]'::jsonb);
end $$;
revoke all on function api_find_places(text, int) from public;
grant execute on function api_find_places(text, int) to anon, authenticated;

do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.schedule('osm-places-cz', '37 4 2 * *', $job$select osm.import_places_from_overpass()$job$);
  end if;
end $$;
