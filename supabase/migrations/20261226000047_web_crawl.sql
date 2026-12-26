-- Etapa 3: procházení vlastních webů kempů (úvod + podstránky) a hledání údajů pro velká auta. ROZHODNUTI.md bod 57.
set search_path = public, extensions;

create table if not exists app.web_pages (
  url        text primary key,
  spot_id    uuid not null references spots(id) on delete cascade,
  depth      smallint not null default 0,
  status     int,
  body       text,          -- čistý text (bez HTML)
  links      text[],        -- odkazy na stejnou doménu
  fetched_at timestamptz not null default now()
);
create index if not exists web_pages_spot on app.web_pages (spot_id);
alter table app.web_pages enable row level security;
revoke all on app.web_pages from anon, authenticated;

create table if not exists app.crawl_runs (
  spot_id uuid primary key references spots(id) on delete cascade,
  started_at timestamptz not null default now(),
  pages int, facts int, note text
);
alter table app.crawl_runs enable row level security;
revoke all on app.crawl_runs from anon, authenticated;

create or replace function app.url_host(u text) returns text language sql immutable as $$
  select lower(regexp_replace(substring(u from '^https?://([^/?#]+)'), '^www\.', ''))
$$;

-- stáhne stránku; vrací stav. Respektuje robots.txt (Disallow: / pro všechny = nestahovat).
create or replace function app.web_get(p_spot uuid, p_url text, p_depth int) returns int
language plpgsql security definer set search_path = public, extensions as $$
declare r record; html text; host text := app.url_host(p_url); base text; lk text[]; rb record;
begin
  if exists (select 1 from app.web_pages where url = p_url and fetched_at > now() - interval '30 days') then
    return (select status from app.web_pages where url = p_url);
  end if;
  perform http_set_curlopt('CURLOPT_TIMEOUT', '10');
  perform http_set_curlopt('CURLOPT_USERAGENT', 'StaniBot/1.0 (+https://buvole.github.io/Karavan/; data o kempech pro karavanisty)');
  if p_depth = 0 then
    begin
      select * into rb from http_get(substring(p_url from '^https?://[^/?#]+') || '/robots.txt');
      if rb.status = 200 and rb.content ~* 'user-agent:\s*\*[^u]*disallow:\s*/\s*(\n|$)' then
        insert into app.web_pages (url, spot_id, depth, status, body) values (p_url, p_spot, p_depth, -2, 'robots.txt zakazuje')
        on conflict (url) do update set status = -2, fetched_at = now();
        return -2;
      end if;
    exception when others then null;
    end;
  end if;
  begin
    select * into r from http_get(p_url);
    html := r.content;
  exception when others then
    insert into app.web_pages (url, spot_id, depth, status, body) values (p_url, p_spot, p_depth, -1, left(sqlerrm, 200))
    on conflict (url) do update set status = -1, body = excluded.body, fetched_at = now();
    return -1;
  end;
  base := substring(p_url from '^https?://[^/?#]+');
  -- odkazy na stejnou doménu, které podle adresy nebo textu vypadají užitečně
  select array_agg(distinct u) into lk from (
    select case when m[1] ~* '^https?://' then m[1] when m[1] like '/%' then base || m[1]
                else regexp_replace(p_url, '[^/]*$', '') || m[1] end as u, m[2] as t
    from regexp_matches(coalesce(html, ''), '<a[^>]+href=["'']([^"''#]+)["''][^>]*>(.{0,120}?)</a>', 'gis') m
  ) x
  where app.url_host(u) = host and u !~* '\.(jpe?g|png|gif|webp|zip|docx?|xlsx?)(\?|$)'
    and (u ~* '(cenik|ceny|cennik|price|preise|tarif|karavan|caravan|wohnmobil|camper|obytn|parcel|pitch|stellplatz|stani|provozni|rad|regulamin|rules|ordnung|faq|informace|info|sluzby|services|kemp|camping|ubytovani|accommodation)'
         or t ~* '(ceník|ceny|price|preise|karavan|caravan|wohnmobil|obytn|parcel|stání|provozní|řád|faq|služby|kemp)');
  insert into app.web_pages (url, spot_id, depth, status, body, links)
  values (p_url, p_spot, p_depth, r.status, case when r.status = 200 then app.html_text(html) end, lk)
  on conflict (url) do update set status = excluded.status, body = excluded.body, links = excluded.links, fetched_at = now();
  return r.status;
end $$;
revoke all on function app.web_get(uuid, text, int) from public, anon, authenticated;

-- projde úvod a až 6 podstránek jednoho místa
create or replace function app.crawl_spot(p_spot uuid, p_url text) returns int
language plpgsql security definer set search_path = public, extensions as $$
declare st int; u text; n int := 1;
begin
  st := app.web_get(p_spot, p_url, 0);
  if st = 200 then
    for u in select unnest(links) from app.web_pages where url = p_url limit 6 loop
      if u <> p_url then perform app.web_get(p_spot, u, 1); n := n + 1; perform pg_sleep(0.5); end if;
    end loop;
  end if;
  return n;
end $$;
revoke all on function app.crawl_spot(uuid, text) from public, anon, authenticated;

-- Hledání údajů v textu stránek (CZ, DE, EN, PL, NL). Výsledek = čekající údaje ke schválení.
create or replace function app.extract_vehicle_facts(p_spot uuid) returns int
language plpgsql security definer set search_path = public, extensions as $$
declare p record; m text[]; n int := 0; v numeric; snip text;
begin
  for p in select url, body from app.web_pages where spot_id = p_spot and status = 200 and body is not null loop
    -- maximální délka vozidla
    for m in select regexp_matches(p.body,
      '((?:max(?:imální|\.)?\s*(?:délk[ay]|délka vozu|délka vozidla)|délk[ay] (?:vozu|vozidla|obytného)|maximale (?:fahrzeug)?länge|max(?:imum|\.)?\s*(?:vehicle |motorhome |rv )?length|maksymalna długość|maximale lengte)[^0-9]{0,25}(\d{1,2}(?:[,.]\d{1,2})?)\s*m(?:etr\w*|eter)?\M)', 'gi') loop
      v := replace(m[2], ',', '.')::numeric;
      if v between 5 and 25 then
        perform app.vehicle_add(p_spot, 'max_length_m', v, null, 'web', p.url, left(m[1], 160), 'web_crawl'); n := n + 1;
      end if;
    end loop;
    -- maximální výška
    for m in select regexp_matches(p.body,
      '((?:max(?:imální|\.)?\s*výšk[ay]|výšk[ay] (?:vozu|vozidla|vjezdu|podjezdu)|maximale (?:durchfahrts)?höhe|max(?:imum|\.)?\s*(?:vehicle )?height|maksymalna wysokość|maximale hoogte)[^0-9]{0,25}(\d(?:[,.]\d{1,2})?)\s*m\M)', 'gi') loop
      v := replace(m[2], ',', '.')::numeric;
      if v between 2 and 6 then
        perform app.vehicle_add(p_spot, 'max_height_m', v, null, 'web', p.url, left(m[1], 160), 'web_crawl'); n := n + 1;
      end if;
    end loop;
    -- maximální hmotnost
    for m in select regexp_matches(p.body,
      '((?:max(?:imální|\.)?\s*(?:celková )?hmotnost|hmotnost (?:vozu|vozidla) (?:do|max)|zulässige(?:s)? gesamtgewicht|max(?:imum|\.)?\s*weight|dopuszczalna masa)[^0-9]{0,25}(\d{1,2}(?:[,.]\d{1,2})?)\s*t\M)', 'gi') loop
      v := replace(m[2], ',', '.')::numeric;
      if v between 2 and 40 then
        perform app.vehicle_add(p_spot, 'max_weight_t', v, null, 'web', p.url, left(m[1], 160), 'web_crawl'); n := n + 1;
      end if;
    end loop;
    -- plocha parcely (jen informace o parcele, ne limit vozidla)
    for m in select regexp_matches(p.body,
      '((?:parcel\w*|místo|stání|stellplatz\w*|pitch\w*|plac\w*|standplaats\w*)[^.]{0,40}?(\d{2,3})\s*(?:m2|m²|qm|m\^2)\M)', 'gi') loop
      v := m[2]::numeric;
      if v between 30 and 400 then
        perform app.vehicle_add(p_spot, 'pitch_area_m2', v, null, 'web', p.url, left(m[1], 160), 'web_crawl'); n := n + 1;
      end if;
    end loop;
    -- rozměry parcely 10 x 12 m
    for m in select regexp_matches(p.body,
      '((?:parcel\w*|místo|stání|stellplatz\w*|pitch\w*|plac\w*)[^.]{0,40}?(\d{1,2}(?:[,.]\d)?)\s*[x×]\s*(\d{1,2}(?:[,.]\d)?)\s*m\M)', 'gi') loop
      perform app.vehicle_add(p_spot, 'pitch_length_m', greatest(replace(m[2], ',', '.')::numeric, replace(m[3], ',', '.')::numeric), null, 'web', p.url, left(m[1], 160), 'web_crawl');
      perform app.vehicle_add(p_spot, 'pitch_width_m', least(replace(m[2], ',', '.')::numeric, replace(m[3], ',', '.')::numeric), null, 'web', p.url, left(m[1], 160), 'web_crawl');
      n := n + 2;
    end loop;
    -- nad 3,5 t
    snip := substring(p.body from '(?i)(.{0,60}(?:nad|über|ueber|over|above|powyżej|boven)\s*3[,.]5\s*(?:t\M|tun|tonn|ton)[^.]{0,60})');
    if snip is not null then
      if snip ~* '(domluv|dohod|absprache|anfrage|on request|by arrangement|uzgodn|op aanvraag)' then
        perform app.vehicle_add(p_spot, 'big_by_arrangement', null, 'yes', 'web', p.url, left(btrim(snip), 160), 'web_crawl');
      else
        perform app.vehicle_add(p_spot, 'over_3_5t', null, case when snip ~* '(\mne\M|nein|nicht|\mnot\M|\mno\M|\mnie\M|geen|zákaz|zakaz|verboten|nelze|není možn)' then 'no' else 'yes' end,
          'web', p.url, left(btrim(snip), 160), 'web_crawl');
      end if;
      n := n + 1;
    end if;
    -- XXL parcely
    snip := substring(p.body from '(?i)(.{0,50}\mXXL\M[^.]{0,60})');
    if snip is not null then
      perform app.vehicle_add(p_spot, 'xxl_pitch', null, 'yes', 'web', p.url, left(btrim(snip), 160), 'web_crawl'); n := n + 1;
    end if;
    -- pozitivní indicie: velká obytná auta
    snip := substring(p.body from '(?i)(.{0,50}(?:velk\w* obytn\w* (?:aut|voz)\w*|große[n]? (?:wohnmobil|reisemobil)\w*|large motorhomes?|big rigs?|duże kampery|grote campers?)[^.]{0,60})');
    if snip is not null then
      perform app.vehicle_add(p_spot, 'big_rig_friendly', null, 'yes', 'web', p.url, left(btrim(snip), 160), 'web_crawl'); n := n + 1;
    end if;
  end loop;
  return n;
end $$;
revoke all on function app.extract_vehicle_facts(uuid) from public, anon, authenticated;
