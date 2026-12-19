-- Offline balíček dat: všechna zveřejněná místa ČR s detailem (kromě fotek), předpočítaný jednou denně.
-- Telefon si ho stáhne s prvním regionem mapy; hledání a detail pak fungují bez signálu. ROZHODNUTI.md bod 39.
set search_path = public, extensions;

create table if not exists app.offline_pack (
  id           text primary key,          -- 'cz'
  generated_at timestamptz not null,
  items        int not null,
  data         jsonb not null
);
alter table app.offline_pack enable row level security;
revoke all on app.offline_pack from anon, authenticated;

create or replace function app.build_offline_pack() returns jsonb
language plpgsql volatile security definer set search_path = public, extensions as $$
declare d jsonb; n int;
begin
  select jsonb_agg(
           (api_spot_detail(e.id) - 'attribution' - 'disclaimer' - 'photos' - 'sources' - 'rules')
           || jsonb_build_object('year_round', spot_year_round(e.id, e.opening_hours),
                                 'vehicle_fit', 1, 'distance_m', null)),
         count(*)
    into d, n
  from spot_effective e
  where e.status = 'published' and e.redirect_to is null and not e.is_demo;
  insert into app.offline_pack (id, generated_at, items, data) values ('cz', now(), n, coalesce(d, '[]'))
  on conflict (id) do update set generated_at = excluded.generated_at, items = excluded.items, data = excluded.data;
  return jsonb_build_object('items', n);
end $$;
revoke all on function app.build_offline_pack() from public, anon, authenticated;

-- verze balíčku (levné – telefon se ptá, jestli má aktualizovat)
create or replace function api_offline_info() returns jsonb
language sql stable security definer set search_path = public, extensions as $$
  select coalesce((select jsonb_build_object('generated_at', generated_at, 'items', items,
                    'bytes', octet_length(data::text)) from app.offline_pack where id = 'cz'), '{}'::jsonb)
$$;

create or replace function api_offline_pack() returns jsonb
language sql stable security definer set search_path = public, extensions as $$
  select coalesce((select jsonb_build_object('generated_at', generated_at, 'items', data)
                   from app.offline_pack where id = 'cz'), jsonb_build_object('items', '[]'::jsonb))
$$;

revoke all on function api_offline_info(), api_offline_pack() from public;
grant execute on function api_offline_info(), api_offline_pack() to anon, authenticated;

do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.schedule('offline-pack', '25 5 * * *', $job$select app.build_offline_pack()$job$);
  end if;
end $$;
