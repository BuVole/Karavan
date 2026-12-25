-- Spolehlivější importy: delší časový limit a opakování další den, když import selže
-- (Overpass občas vrací 502/504). Úloha běží denně, ale skutečně importuje jen, když
-- poslední úspěch je starší než interval. ROZHODNUTI.md bod 44.
set search_path = public, extensions;

create table if not exists app.import_state (
  job        text primary key,
  last_ok    timestamptz,
  last_try   timestamptz,
  last_error text
);
alter table app.import_state enable row level security;
revoke all on app.import_state from anon, authenticated;

create or replace function app.run_import(p_job text, p_every interval, p_sql text) returns jsonb
language plpgsql volatile security definer set search_path = public, extensions as $$
declare st app.import_state; res jsonb;
begin
  select * into st from app.import_state where job = p_job;
  if st.last_ok is not null and st.last_ok > now() - p_every then
    return jsonb_build_object('skipped', true, 'last_ok', st.last_ok);
  end if;
  perform set_config('statement_timeout', '25min', true);
  begin
    execute 'select to_jsonb((' || p_sql || '))' into res;
    insert into app.import_state (job, last_ok, last_try, last_error) values (p_job, now(), now(), null)
    on conflict (job) do update set last_ok = now(), last_try = now(), last_error = null;
    return jsonb_build_object('ok', true, 'result', res);
  exception when others then
    insert into app.import_state (job, last_try, last_error) values (p_job, now(), left(sqlerrm, 500))
    on conflict (job) do update set last_try = now(), last_error = left(sqlerrm, 500);
    return jsonb_build_object('ok', false, 'error', sqlerrm);
  end;
end $$;
revoke all on function app.run_import(text, interval, text) from public, anon, authenticated;

do $$
begin
  if not exists (select 1 from pg_extension where extname = 'pg_cron') then return; end if;
  -- týdenní OSM importy: zkusit každý den, importovat jednou za ~týden
  perform cron.schedule('osm-import-cz', '17 2 * * *',
    $j$set statement_timeout = '25min'; select app.run_import('osm-import-cz', interval '6 days', 'osm.import_from_overpass(''cz'')')$j$);
  perform cron.schedule('osm-pois-cz', '47 2 * * *',
    $j$set statement_timeout = '25min'; select app.run_import('osm-pois-cz', interval '6 days', 'osm.import_pois_from_overpass()')$j$);
  perform cron.schedule('osm-restrictions-cz', '7 3 * * *',
    $j$set statement_timeout = '25min'; select app.run_import('osm-restrictions-cz', interval '6 days', 'osm.import_restrictions_from_overpass()')$j$);
  -- měsíční: zkusit denně, importovat jednou za ~měsíc
  perform cron.schedule('osm-places-cz', '37 4 * * *',
    $j$set statement_timeout = '25min'; select app.run_import('osm-places-cz', interval '27 days', 'osm.import_places_from_overpass()')$j$);
  perform cron.schedule('csu-huz-import', '41 3 * * *',
    $j$set statement_timeout = '25min'; select app.run_import('csu-huz-import', interval '27 days', 'official.import_from_csu()')$j$);
end $$;

-- výchozí stav: co víme, že proběhlo (místa a omezení se importovala nedávno)
insert into app.import_state (job, last_ok) values
  ('osm-places-cz', '2026-12-19'), ('osm-restrictions-cz', '2026-12-21'), ('csu-huz-import', '2026-12-18')
on conflict (job) do nothing;
