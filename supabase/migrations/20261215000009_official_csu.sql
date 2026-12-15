-- Oficiální registr ubytovacích zařízení ČSÚ (kempy a zařízení s místy pro karavany a stany).
-- Zdroj: ČSÚ, „Hromadná ubytovací zařízení (adresní body)“, data.gov.cz, podmínky užití CC BY 4.0
-- (bez autorského díla, bez zvláštního práva k databázi, bez osobních údajů). Uvádět zdroj: ČSÚ.
-- Vrstva má NEJNIŽŠÍ přednost: OSM i redakce ji vždy přebijí, ČSÚ jen doplňuje (ROZHODNUTI.md bod 15).
set search_path = public, extensions;

create schema if not exists official;

create table if not exists official.objects (
  like attr_template including defaults,
  source       text not null,                       -- 'csu_huz'
  external_id  text not null,                       -- ČSÚ „pagina“ (stabilní ID)
  spot_id      uuid references spots(id),
  geom         geography(Point,4326) not null,
  category     text,                                -- Kemp, Chatová osada, Penzion, ...
  pitches      text,                                -- počet míst pro karavany a stany (interval)
  payload      jsonb not null,
  first_seen_at timestamptz not null default now(),
  last_seen_at  timestamptz not null default now(),
  last_import_run bigint,
  gone_at      timestamptz,
  primary key (source, external_id)
);
create index if not exists official_objects_spot_idx on official.objects(spot_id);
create index if not exists official_objects_geom_gix on official.objects using gist(geom);
alter table official.objects enable row level security;
revoke all on all tables in schema official from anon, authenticated;
revoke usage on schema official from anon, authenticated;

-- VELKÁ PÍSMENA z registru -> čitelný název („ATC KOKOŘÍN“ -> „ATC Kokořín“)
create or replace function official.nice_name(v text) returns text
language plpgsql immutable set search_path = public, extensions as $$
declare
  s text; w text; out text := ''; i int := 0;
  acr text[] := array['ATC','CK','TJ','SK','RS','DDM','CSOP','ČSOP','KČT','RZ'];
  small text[] := array['a','v','ve','u','na','nad','pod','při','za','z','ze','k','ke','s','se','o','do','od','u'];
begin
  if v is null or btrim(v) = '' then return null; end if;
  -- smíšená velikost písmen = už je čitelné, neměnit
  if v <> upper(v) then return btrim(v); end if;
  foreach w in array regexp_split_to_array(btrim(regexp_replace(v, '\s+', ' ', 'g')), ' ') loop
    i := i + 1;
    s := case
      when upper(w) = any(acr) then upper(w)
      when i > 1 and lower(w) = any(small) then lower(w)
      when lower(w) in ('s.r.o.','a.s.','o.p.s.','z.s.') then lower(w)
      else upper(left(w, 1)) || lower(substr(w, 2))
    end;
    out := out || case when i > 1 then ' ' else '' end || s;
  end loop;
  return out;
end $$;

-- Rozbor jednoho záznamu ArcGIS FeatureServeru (f=json, outSR=4326)
create or replace function official.parse_csu(features jsonb)
returns table (external_id text, name text, category text, pitches text, season text,
               lon double precision, lat double precision, kind0 text, payload jsonb)
language sql immutable set search_path = public, extensions as $$
  select (f->'attributes'->>'pagina'),
         official.nice_name(f->'attributes'->>'nazev_uz'),
         f->'attributes'->>'kat',
         nullif(f->'attributes'->>'pocmis', 'žádné'),
         f->'attributes'->>'sezona',
         (f->'geometry'->>'x')::double precision,
         (f->'geometry'->>'y')::double precision,
         case when f->'attributes'->>'kat' in ('Kemp','Chatová osada')
                or f->'attributes'->>'nazev_uz' ~* '(kemp|camp|atc|tábořiště|autokemp)' then 'campsite'
              else 'private_host' end,
         f->'attributes'
  from jsonb_array_elements(features) f
  where f->'attributes'->>'pagina' is not null
    and f->'geometry'->>'x' is not null
    -- jen kempy a zařízení, která mají místa pro karavany a stany
    and (f->'attributes'->>'kat' = 'Kemp'
         or coalesce(f->'attributes'->>'pocmis', 'žádné') <> 'žádné')
$$;

-- Import stránek ze ČSÚ. Idempotentní. p_final = poslední dávka běhu -> co nepřišlo, je gone.
create or replace function official.import_csu(features jsonb, p_run bigint, p_final boolean default true)
returns jsonb
language plpgsql volatile security definer set search_path = public, extensions as $$
declare
  r record; sid uuid; n_new int := 0; n_link int := 0; n_up int := 0; n_gone int := 0;
begin
  for r in select * from official.parse_csu(features) loop
    insert into official.objects as o (source, external_id, name, geom, category, pitches, payload,
                                       allows_caravan, opening_hours, last_seen_at, last_import_run, gone_at)
    values ('csu_huz', r.external_id, r.name, st_setsrid(st_makepoint(r.lon, r.lat), 4326)::geography,
            r.category, r.pitches, r.payload,
            case when r.pitches is not null then 'yes'::tri else 'unknown'::tri end,
            r.season, now(), p_run, null)
    on conflict (source, external_id) do update set
      name = excluded.name, geom = excluded.geom, category = excluded.category, pitches = excluded.pitches,
      payload = excluded.payload, allows_caravan = excluded.allows_caravan, opening_hours = excluded.opening_hours,
      last_seen_at = now(), last_import_run = p_run, gone_at = null;
    n_up := n_up + 1;

    select spot_id into sid from official.objects where source = 'csu_huz' and external_id = r.external_id;
    if sid is null then
      -- napojit na existující kemp / stání do 300 m (bod ČSÚ je adresa, OSM střed areálu)
      select s.id into sid from spots s
      where s.status = 'published' and s.spot_kind in ('campsite','caravan_site','aire','private_host')
        and st_dwithin(s.geom, st_setsrid(st_makepoint(r.lon, r.lat), 4326)::geography, 300)
      order by s.geom <-> st_setsrid(st_makepoint(r.lon, r.lat), 4326)::geography
      limit 1;
      if sid is not null then
        n_link := n_link + 1;
      else
        insert into spots (status, spot_kind, geom, country_code, primary_source_kind, published_at)
        values ('published', r.kind0::spot_kind, st_setsrid(st_makepoint(r.lon, r.lat), 4326)::geography,
                'CZ', 'official', now())
        returning id into sid;
        -- registr ubytování neříká nic o pravidlech přespání mimo hosty -> legalita neznámá
        insert into app.spot_legality (spot_id, status, verified_by_system) values (sid, 'unknown', true);
        n_new := n_new + 1;
      end if;
      update official.objects set spot_id = sid where source = 'csu_huz' and external_id = r.external_id;
    end if;

    insert into spot_sources (spot_id, source_kind, source_name, external_id, source_url, license, is_separable, raw_payload)
    values (sid, 'official', 'ČSÚ – Registr ubytovacích zařízení', r.external_id,
            'https://data.gov.cz/datová-sada?iri=https%3A%2F%2Fdata.gov.cz%2Fzdroj%2Fdatov%C3%A9-sady%2F00025593%2F33c18c263706082c2f47bc89119260d8',
            'CC BY 4.0 (ČSÚ)', true, r.payload)
    on conflict (source_kind, source_name, external_id) do update
      set spot_id = excluded.spot_id, raw_payload = excluded.raw_payload, imported_at = now(), revoked_at = null;
  end loop;

  if p_final then
    with g as (
      update official.objects set gone_at = now()
      where source = 'csu_huz' and gone_at is null and last_import_run is distinct from p_run
      returning spot_id
    )
    select count(*) into n_gone from g;
    -- místo jen z registru, které z registru zmizelo a nemá jiný zdroj -> archiv
    update spots s set status = 'archived', updated_at = now()
    where s.primary_source_kind = 'official' and s.status = 'published'
      and not exists (select 1 from official.objects o where o.spot_id = s.id and o.gone_at is null)
      and not exists (select 1 from osm.objects o where o.spot_id = s.id and o.gone_at is null);
    perform official.merge_into_osm();
  end if;

  return jsonb_build_object('rows', n_up, 'new_spots', n_new, 'linked', n_link, 'gone', n_gone);
end $$;

-- Když OSM později dostane kemp, který dosud znal jen registr: sloučit do OSM místa (OSM vyhrává).
create or replace function official.merge_into_osm() returns int
language plpgsql volatile security definer set search_path = public, extensions as $$
declare r record; n int := 0;
begin
  for r in
    select distinct on (s.id) s.id as loser, w.id as winner
    from spots s
    join spots w on w.status = 'published' and w.primary_source_kind = 'osm'
                and w.spot_kind in ('campsite','caravan_site','aire')
                and st_dwithin(w.geom, s.geom, 300)
    where s.status = 'published' and s.primary_source_kind = 'official'
    order by s.id, w.geom <-> s.geom
  loop
    perform merge_spots(r.winner, r.loser, 'official_merge');
    n := n + 1;
  end loop;
  return n;
end $$;

-- merge_spots musí přenášet i oficiální vrstvu
create or replace function merge_spots(p_winner uuid, p_loser uuid, p_actor text default 'system')
returns void
language plpgsql volatile security definer set search_path = public, extensions as $$
declare
  w_status legality;
  l_status legality;
begin
  if p_winner = p_loser then return; end if;
  select status into w_status from app.spot_legality where spot_id = p_winner and is_current;
  select status into l_status from app.spot_legality where spot_id = p_loser and is_current;

  update osm.objects set spot_id = p_winner where spot_id = p_loser;
  update official.objects set spot_id = p_winner where spot_id = p_loser;
  update partner.listings set spot_id = p_winner where spot_id = p_loser;
  update spot_sources set spot_id = p_winner where spot_id = p_loser;
  update app.reviews set spot_id = p_winner where spot_id = p_loser;
  update app.verifications set spot_id = p_winner where spot_id = p_loser;
  update app.occupancy_reports set spot_id = p_winner where spot_id = p_loser;
  update app.safety_reports set spot_id = p_winner where spot_id = p_loser;
  update app.reports set spot_id = p_winner where spot_id = p_loser;
  update app.photos set spot_id = p_winner where spot_id = p_loser;
  update app.spot_overlay set spot_id = p_winner
   where spot_id = p_loser and not exists (select 1 from app.spot_overlay where spot_id = p_winner);

  if coalesce(w_status, 'unknown') = 'unknown' and coalesce(l_status, 'unknown') <> 'unknown' then
    update app.spot_legality set is_current = false where spot_id = p_winner and is_current;
    update app.spot_legality set spot_id = p_winner where spot_id = p_loser;
  else
    update app.spot_legality set is_current = false, spot_id = p_winner where spot_id = p_loser;
  end if;

  update spots set status = 'archived', redirect_to = p_winner, updated_at = now() where id = p_loser;
  update dedup_candidates set status = 'merged'
   where status = 'open' and ((spot_a = p_winner and spot_b = p_loser) or (spot_a = p_loser and spot_b = p_winner));
  insert into audit_log (actor_system, action, object_type, object_id, old_value, new_value)
  values (p_actor, 'merge_spots', 'spot', p_loser, jsonb_build_object('status', 'published'),
          jsonb_build_object('status', 'archived', 'redirect_to', p_winner));
end $$;

-- Stažení z mapové služby ČSÚ (rozšíření http, jen v Supabase). Stránkuje po 1000 záznamech.
create or replace function official.import_from_csu() returns jsonb
language plpgsql volatile security definer set search_path = public, extensions as $$
declare
  base text := 'https://geodata.csu.gov.cz/server/rest/services/Hosted/HUZ/FeatureServer/0/query';
  where_ text := 'kat = ''Kemp'' OR pocmis <> ''žádné''';
  resp record; j jsonb; off int := 0; page int := 1000; run bigint; res jsonb; tot jsonb := '{}'::jsonb;
  more boolean := true;
begin
  run := (extract(epoch from clock_timestamp()) * 1000)::bigint;
  perform extensions.http_set_curlopt('CURLOPT_TIMEOUT', '120');
  while more loop
    select * into resp from extensions.http_get(
      base || '?where=' || extensions.urlencode(where_)
           || '&outFields=*&outSR=4326&orderByFields=objectid&f=json'
           || '&resultOffset=' || off || '&resultRecordCount=' || page);
    if resp.status <> 200 then raise exception 'ČSÚ: HTTP %', resp.status; end if;
    j := resp.content::jsonb;
    if j ? 'error' then raise exception 'ČSÚ: %', j->'error'; end if;
    more := coalesce((j->>'exceededTransferLimit')::boolean, false)
            or jsonb_array_length(j->'features') = page;
    res := official.import_csu(j->'features', run, not more);
    tot := jsonb_build_object(
      'rows', coalesce((tot->>'rows')::int, 0) + (res->>'rows')::int,
      'new_spots', coalesce((tot->>'new_spots')::int, 0) + (res->>'new_spots')::int,
      'linked', coalesce((tot->>'linked')::int, 0) + (res->>'linked')::int,
      'gone', coalesce((tot->>'gone')::int, 0) + (res->>'gone')::int);
    off := off + page;
    exit when off > 20000;  -- pojistka
  end loop;
  insert into audit_log (actor_system, action, object_type, new_value)
  values ('official_import', 'import_csu_huz', 'import', tot);
  return tot;
end $$;

revoke execute on function official.import_csu(jsonb, bigint, boolean), official.import_from_csu(),
  official.merge_into_osm(), merge_spots(uuid, uuid, text) from public, anon, authenticated;

-- ČSÚ aktualizuje registr v květnu a listopadu; stahujeme 1. den v měsíci
do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.schedule('csu-huz-import', '41 3 1 * *', $job$select official.import_from_csu()$job$);
  end if;
end $$;
