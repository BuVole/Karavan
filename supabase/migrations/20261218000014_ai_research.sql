-- Dohledávání informací o místech na webu pomocí ChatGPT (OpenAI Responses API + web_search).
-- Běží v Edge Function `ai-research` (klíč OPENAI_API_KEY jen v tajemstvích Supabase), spouští ji pg_cron.
-- Zásady (ROZHODNUTI.md bod 19):
--  * AI vrací jen konkrétní fakta, KAŽDÉ s URL zdroje; bez zdroje se nepoužije.
--  * Fakta tvoří vrstvu `ai.objects` s předností pod OSM (OSM a redakce vždy vyhrají), nad registrem ČSÚ.
--  * Legalitu přespání AI NIKDY nemění – návrh jde do moderátorské fronty.
--  * Nepřebíráme texty ani recenze z webů (komerční katalogy stání), jen fakta vlastními slovy.
set search_path = public, extensions;

create schema if not exists ai;

create table if not exists ai.settings (
  id          boolean primary key default true check (id),
  enabled     boolean not null default true,
  daily_limit int not null default 25 check (daily_limit between 0 and 500),
  recheck_days int not null default 180,
  model       text not null default 'gpt-5.4-mini'
);
insert into ai.settings default values on conflict do nothing;

create table if not exists ai.runs (
  id          bigserial primary key,
  spot_id     uuid not null references spots(id),
  status      text not null default 'running' check (status in ('running','done','failed','nothing_found')),
  model       text,
  started_at  timestamptz not null default now(),
  finished_at timestamptz,
  result      jsonb,
  usage       jsonb,
  applied     jsonb,
  error       text
);
create index if not exists ai_runs_spot_idx on ai.runs(spot_id, started_at desc);
create index if not exists ai_runs_started_idx on ai.runs(started_at);

create table if not exists ai.objects (
  like attr_template including defaults,
  spot_id     uuid primary key references spots(id),
  website     text,
  phone       text,
  run_id      bigint references ai.runs(id),
  updated_at  timestamptz not null default now()
);

alter table ai.settings enable row level security;
alter table ai.runs enable row level security;
alter table ai.objects enable row level security;
revoke all on all tables in schema ai from anon, authenticated;
revoke usage on schema ai from anon, authenticated;

-- Další dávka míst k dohledání. Vrací i to, co už o místě víme (AI pak hledá hlavně chybějící údaje).
create or replace function public.ai_next_batch(p_limit int default 5)
returns jsonb
language plpgsql volatile security definer set search_path = public, extensions as $$
declare
  cfg ai.settings;
  used int;
  n int;
  out jsonb;
begin
  select * into cfg from ai.settings;
  if not cfg.enabled then return jsonb_build_object('model', cfg.model, 'items', '[]'::jsonb, 'reason', 'disabled'); end if;
  select count(*) into used from ai.runs where started_at > date_trunc('day', now());
  n := greatest(0, least(p_limit, cfg.daily_limit - used));
  if n = 0 then return jsonb_build_object('model', cfg.model, 'items', '[]'::jsonb, 'reason', 'daily_limit'); end if;

  with pick as (
    select e.*,
           (e.water = 'unknown')::int + (e.dump_station = 'unknown')::int + (e.electricity = 'unknown')::int
         + (e.toilets = 'unknown')::int + (e.showers = 'unknown')::int + (e.fee = 'unknown')::int
         + (e.allows_motorhome = 'unknown')::int + (e.opening_hours is null)::int as unknowns
    from spot_effective e
    where e.status = 'published' and not e.is_demo
      and e.spot_kind in ('campsite','caravan_site','aire','parking','private_host')
      and e.name is not null
      and not exists (select 1 from ai.runs r where r.spot_id = e.id
                      and r.started_at > now() - make_interval(days => cfg.recheck_days))
    order by unknowns desc, random()
    limit n
  ), ins as (
    insert into ai.runs (spot_id, model) select id, cfg.model from pick returning id, spot_id
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'run_id', ins.id, 'spot_id', p.id, 'name', p.name, 'kind', p.spot_kind,
           'lat', st_y(p.geom::geometry), 'lon', st_x(p.geom::geometry),
           'municipality', (select o.payload->>'obec_uz' from official.objects o where o.spot_id = p.id limit 1),
           'osm_website', (select coalesce(o.tags->>'website', o.tags->>'contact:website')
                             from osm.objects o where o.spot_id = p.id and o.gone_at is null limit 1),
           'known', jsonb_build_object(
             'fee', p.fee, 'opening_hours', p.opening_hours, 'allows_motorhome', p.allows_motorhome,
             'allows_caravan', p.allows_caravan, 'water', p.water, 'dump_station', p.dump_station,
             'electricity', p.electricity, 'toilets', p.toilets, 'showers', p.showers))), '[]'::jsonb)
    into out
  from pick p join ins on ins.spot_id = p.id;
  return jsonb_build_object('model', cfg.model, 'items', out);
end $$;

-- Uložení výsledku. Použijí se jen fakta s URL zdroje a jistotou high/medium.
create or replace function public.ai_save_result(p_run_id bigint, p_result jsonb, p_usage jsonb default null,
                                                 p_error text default null)
returns jsonb
language plpgsql volatile security definer set search_path = public, extensions as $$
declare
  r ai.runs;
  f jsonb;
  k text;
  ok jsonb := '{}'::jsonb;
  urls text[] := '{}';
  u text;
  svc_keys text[] := array['water','dump_station','electricity','laundry','toilets','showers','wifi','pets'];
  tri_keys text[] := array['allows_motorhome','allows_caravan'];
begin
  select * into r from ai.runs where id = p_run_id for update;
  if r.id is null then raise exception 'Neznámý běh %', p_run_id; end if;

  if p_error is not null then
    update ai.runs set status = 'failed', error = left(p_error, 2000), finished_at = now(), usage = p_usage
    where id = p_run_id;
    return jsonb_build_object('status', 'failed');
  end if;

  -- vybrat použitelná fakta
  for k, f in select key, value from jsonb_each(coalesce(p_result->'facts', '{}'::jsonb)) loop
    if jsonb_typeof(f) = 'object' and f->>'value' is not null and f->>'value' <> 'unknown'
       and coalesce(f->>'source_url', '') ~ '^https?://' and f->>'confidence' in ('high','medium') then
      if k = any(svc_keys) and f->>'value' not in ('yes','no','customers_only') then continue; end if;
      if k = any(tri_keys) and f->>'value' not in ('yes','no') then continue; end if;
      if k = 'fee' and f->>'value' not in ('free','paid','conditional') then continue; end if;
      if k in ('max_length_m','max_height_m','max_weight_t') and (f->>'value') !~ '^\d+([.,]\d+)?$' then continue; end if;
      if k = 'maxstay_hours' and (f->>'value') !~ '^\d{1,4}$' then continue; end if;
      ok := ok || jsonb_build_object(k, f);
      urls := urls || (f->>'source_url');
    end if;
  end loop;
  if coalesce(p_result->>'website', '') ~ '^https?://' then urls := urls || (p_result->>'website'); end if;

  if ok = '{}'::jsonb and coalesce(p_result->>'website', '') !~ '^https?://' then
    update ai.runs set status = 'nothing_found', result = p_result, usage = p_usage, finished_at = now()
    where id = p_run_id;
    return jsonb_build_object('status', 'nothing_found');
  end if;

  insert into ai.objects as o (spot_id, run_id, updated_at, website, phone,
    allows_motorhome, allows_caravan, fee, price_note, opening_hours, maxstay_hours,
    max_length_m, max_height_m, max_weight_t,
    water, dump_station, electricity, laundry, toilets, showers, wifi, pets)
  values (r.spot_id, p_run_id, now(),
    nullif(p_result->>'website', ''), nullif(left(p_result->>'phone', 40), ''),
    coalesce((ok->'allows_motorhome'->>'value')::tri, 'unknown'),
    coalesce((ok->'allows_caravan'->>'value')::tri, 'unknown'),
    coalesce((ok->'fee'->>'value')::fee_kind, 'unknown'),
    left(ok->'price_note'->>'value', 200),
    left(ok->'opening_hours'->>'value', 200),
    (ok->'maxstay_hours'->>'value')::int,
    replace(ok->'max_length_m'->>'value', ',', '.')::numeric,
    replace(ok->'max_height_m'->>'value', ',', '.')::numeric,
    replace(ok->'max_weight_t'->>'value', ',', '.')::numeric,
    coalesce((ok->'water'->>'value')::svc, 'unknown'),
    coalesce((ok->'dump_station'->>'value')::svc, 'unknown'),
    coalesce((ok->'electricity'->>'value')::svc, 'unknown'),
    coalesce((ok->'laundry'->>'value')::svc, 'unknown'),
    coalesce((ok->'toilets'->>'value')::svc, 'unknown'),
    coalesce((ok->'showers'->>'value')::svc, 'unknown'),
    coalesce((ok->'wifi'->>'value')::svc, 'unknown'),
    coalesce((ok->'pets'->>'value')::svc, 'unknown'))
  on conflict (spot_id) do update set
    run_id = excluded.run_id, updated_at = now(), website = excluded.website, phone = excluded.phone,
    allows_motorhome = excluded.allows_motorhome, allows_caravan = excluded.allows_caravan, fee = excluded.fee,
    price_note = excluded.price_note, opening_hours = excluded.opening_hours, maxstay_hours = excluded.maxstay_hours,
    max_length_m = excluded.max_length_m, max_height_m = excluded.max_height_m, max_weight_t = excluded.max_weight_t,
    water = excluded.water, dump_station = excluded.dump_station, electricity = excluded.electricity,
    laundry = excluded.laundry, toilets = excluded.toilets, showers = excluded.showers,
    wifi = excluded.wifi, pets = excluded.pets;

  -- zdroje: každá použitá URL jako odkaz v detailu místa
  update spot_sources set revoked_at = now() where spot_id = r.spot_id and source_kind = 'ai' and revoked_at is null;
  foreach u in array coalesce((select array_agg(distinct x) from unnest(urls) x), '{}'::text[]) loop
    insert into spot_sources (spot_id, source_kind, source_name, external_id, source_url, license, is_separable)
    values (r.spot_id, 'ai',
            substring(u from '^https?://(?:www\.)?([^/:?#]+)') || ' (dohledala AI)',
            r.spot_id::text || '|' || left(u, 400), left(u, 1000),
            'fakta z webu, neověřeno', true)
    on conflict (source_kind, source_name, external_id) do update
      set revoked_at = null, imported_at = now(), spot_id = excluded.spot_id;
  end loop;

  -- návrh legality jen do moderace
  if p_result->'legality'->>'value' in ('overnight_allowed','day_only','forbidden')
     and coalesce(p_result->'legality'->>'source_url', '') ~ '^https?://' then
    insert into moderation_queue (object_type, object_id, reason, priority)
    values ('spot', r.spot_id,
            format('AI návrh legality: %s (%s) – %s', p_result->'legality'->>'value',
                   coalesce(p_result->'legality'->>'confidence', '?'), p_result->'legality'->>'source_url'), 4);
  end if;

  update ai.runs set status = 'done', result = p_result, usage = p_usage, applied = ok, finished_at = now()
  where id = p_run_id;
  return jsonb_build_object('status', 'done', 'applied', (select count(*) from jsonb_object_keys(ok)));
end $$;

-- Volat smí jen Edge Function (service_role), nikdy aplikace.
revoke all on function public.ai_next_batch(int) from public, anon, authenticated;
revoke all on function public.ai_save_result(bigint, jsonb, jsonb, text) from public, anon, authenticated;
grant execute on function public.ai_next_batch(int) to service_role;
grant execute on function public.ai_save_result(bigint, jsonb, jsonb, text) to service_role;

-- ai.objects patří ke spotu i při sloučení míst
create or replace function ai.move_on_merge() returns trigger
language plpgsql security definer set search_path = public, extensions as $$
begin
  if new.redirect_to is not null and old.redirect_to is null then
    update ai.objects set spot_id = new.redirect_to
     where spot_id = new.id and not exists (select 1 from ai.objects where spot_id = new.redirect_to);
  end if;
  return new;
end $$;
create or replace trigger ai_move_on_merge after update of redirect_to on spots
  for each row execute function ai.move_on_merge();
