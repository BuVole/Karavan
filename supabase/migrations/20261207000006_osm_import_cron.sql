-- Týdenní import OSM přímo v Supabase: pg_cron spustí osm.import_from_overpass(), ta stáhne data
-- z Overpass (rozšíření http) a předá je osm.import_elements(). Nepotřebuje žádné heslo ani GitHub.
-- Na lokálním PostgreSQL bez rozšíření http/pg_cron se rozšíření a plán přeskočí.
set search_path = public, extensions;

do $$
begin
  if exists (select 1 from pg_available_extensions where name = 'http') then
    create extension if not exists http with schema extensions;
  end if;
  if exists (select 1 from pg_available_extensions where name = 'pg_cron') then
    create extension if not exists pg_cron;
  end if;
end $$;

create or replace function osm.import_from_overpass(p_region text default 'cz') returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare
  q text;
  resp record;   -- extensions.http_response (obecný typ, aby migrace prošla i bez rozšíření http)
  url text;
  errs text := '';
  -- hlavní server + veřejná zrcadla; při přetížení (429/504) se zkusí další
  urls text[] := array['https://overpass-api.de/api/interpreter',
                       'https://overpass.private.coffee/api/interpreter',
                       'https://maps.mail.ru/osm/tools/overpass/api/interpreter'];
begin
  if p_region <> 'cz' then
    raise exception 'Zatím je připravený jen region cz.' using errcode = '22023';
  end if;
  -- stejný dotaz jako importer/overpass_cz.ql (zadání 5.3)
  q := '[out:json][timeout:300];'
    || 'area["ISO3166-1"="CZ"][admin_level=2]->.a;('
    || 'nwr["tourism"="caravan_site"](area.a);'
    || 'nwr["tourism"="camp_site"](area.a);'
    || 'nwr["amenity"="sanitary_dump_station"](area.a);'
    || 'nwr["amenity"="parking"]["motorhome"~"^(yes|designated)$"](area.a);'
    || 'nwr["amenity"="parking"]["overnight"="yes"](area.a);'
    || 'nwr["amenity"="parking"]["motorhome_stopover"="yes"](area.a);'
    || 'nwr["amenity"="parking"]["maxstay"](area.a);'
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
        return osm.import_elements(resp.content::jsonb -> 'elements', p_region, false);
      end if;
      errs := errs || format('%s: HTTP %s; ', url, resp.status);
    exception when others then
      errs := errs || format('%s: %s; ', url, sqlerrm);
    end;
  end loop;
  raise exception 'Overpass nedostupný: %', errs;
end $$;

revoke all on function osm.import_from_overpass(text) from public, anon, authenticated;

do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.schedule('osm-import-cz', '17 2 * * 1', $job$select osm.import_from_overpass('cz')$job$);
  end if;
end $$;
