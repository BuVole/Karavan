-- Vzdálené přepínače aplikace (bez nové verze). Např. vypnutí hledání obcí přes Nominatim,
-- které podmínky OSMF vyžadují umět vypnout bez aktualizace softwaru.
set search_path = public, extensions;

create table if not exists app.config (
  key   text primary key,
  value jsonb not null
);
alter table app.config enable row level security;
revoke all on app.config from anon, authenticated;
insert into app.config (key, value) values ('geocoder', '"nominatim"') on conflict do nothing;

create or replace function api_config() returns jsonb
language sql stable security definer set search_path = public, extensions as $$
  select coalesce(jsonb_object_agg(key, value), '{}'::jsonb) from app.config
$$;
revoke all on function api_config() from public;
grant execute on function api_config() to anon, authenticated;
