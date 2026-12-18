-- Voda jen pro obytné vozy: water_point do 300 m od kempu/stání/výlevky nebo výslovně motorhome/caravans,
-- užitková voda (drinking_water=no) nikdy. Ostatní (hřbitovy, obce) při příštím importu zmizí jako gone.
set search_path = public, extensions;

create or replace function osm.classify(t jsonb) returns text
language sql immutable set search_path = public, extensions as $$
  select case
    when t->>'tourism' = 'caravan_site' then 'caravan_site'
    when t->>'tourism' = 'camp_site' then 'campsite'
    when t->>'amenity' = 'sanitary_dump_station' then 'dump_station'
    when t->>'amenity' = 'parking' and (
         t->>'motorhome' in ('yes','designated') or t->>'overnight' = 'yes'
         or t->>'motorhome_stopover' = 'yes') then 'parking'
    when t->>'amenity' = 'water_point' and coalesce(t->>'drinking_water', '') <> 'no' then 'service_only'
    when t->>'amenity' = 'drinking_water' and (
         t->>'motorhome' in ('yes','designated') or t->>'caravans' in ('yes','designated')) then 'service_only'
  end
$$;

create or replace function osm.import_from_overpass(p_region text default 'cz') returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare
  q text;
  resp record;
  url text;
  errs text := '';
  res jsonb;
  urls text[] := array['https://overpass-api.de/api/interpreter',
                       'https://overpass.private.coffee/api/interpreter',
                       'https://maps.mail.ru/osm/tools/overpass/api/interpreter'];
begin
  if p_region <> 'cz' then
    raise exception 'Zatím je připravený jen region cz.' using errcode = '22023';
  end if;
  q := '[out:json][timeout:300];'
    || 'area["ISO3166-1"="CZ"][admin_level=2]->.a;('
    || 'nwr["tourism"="caravan_site"](area.a);'
    || 'nwr["tourism"="camp_site"](area.a);'
    || 'nwr["amenity"="sanitary_dump_station"](area.a);'
    || 'nwr["amenity"="parking"]["motorhome"~"^(yes|designated)$"](area.a);'
    || 'nwr["amenity"="parking"]["overnight"="yes"](area.a);'
    || 'nwr["amenity"="parking"]["motorhome_stopover"="yes"](area.a);'
    || ')->.base;'
    -- voda jen do 300 m od kempu / stání / výlevky, nebo výslovně pro obytné vozy
    || 'nwr["amenity"="water_point"]["drinking_water"!="no"](around.base:300)->.w1;'
    || '(nwr["amenity"~"^(water_point|drinking_water)$"]["motorhome"~"^(yes|designated)$"](area.a);'
    || 'nwr["amenity"~"^(water_point|drinking_water)$"]["caravans"~"^(yes|designated)$"](area.a);)->.w2;'
    || '(.base;.w1;.w2;);out center tags meta;';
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
        res := osm.import_elements(resp.content::jsonb -> 'elements', p_region, false);
        return res || jsonb_build_object('auto_merged', auto_merge_duplicates(),
                                         'merged_official', official.merge_into_osm(),
                                         'context', refresh_spot_context());
      end if;
      errs := errs || format('%s: HTTP %s; ', url, resp.status);
    exception when others then
      errs := errs || format('%s: %s; ', url, sqlerrm);
    end;
  end loop;
  raise exception 'Overpass nedostupný: %', errs;
end $$;

revoke all on function osm.import_from_overpass(text) from public, anon, authenticated;
