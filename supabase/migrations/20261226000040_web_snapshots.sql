-- Doplňování údajů z vlastních webů kempů (fakta z webu provozovatele). ROZHODNUTI.md bod 48.
set search_path = public, extensions;

create table if not exists app.web_snap (
  spot_id    uuid not null references spots(id) on delete cascade,
  url        text not null,
  status     int,
  body       text,
  fetched_at timestamptz not null default now(),
  primary key (spot_id, url)
);
alter table app.web_snap enable row level security;
revoke all on app.web_snap from anon, authenticated;

create or replace function app.html_text(h text) returns text language sql immutable as $$
  select left(regexp_replace(regexp_replace(regexp_replace(regexp_replace(coalesce(h, ''),
    '<(script|style|noscript|svg)[^>]*>.*?</\1>', ' ', 'gis'),
    '<[^>]+>', ' ', 'g'), '&nbsp;|&#160;', ' ', 'g'), '\s+', ' ', 'g'), 60000)
$$;

-- stáhne jednu adresu (timeout 8 s), uloží čistý text
create or replace function app.web_fetch(p_spot uuid, p_url text) returns int
language plpgsql security definer set search_path = public, extensions as $$
declare r record;
begin
  perform http_set_curlopt('CURLOPT_TIMEOUT', '8');
  perform http_set_curlopt('CURLOPT_USERAGENT', 'StaniBot/1.0 (+https://buvole.github.io/Karavan/)');
  begin
    select * into r from http_get(p_url);
  exception when others then
    insert into app.web_snap (spot_id, url, status, body) values (p_spot, p_url, -1, left(sqlerrm, 300))
    on conflict (spot_id, url) do update set status = -1, body = excluded.body, fetched_at = now();
    return -1;
  end;
  insert into app.web_snap (spot_id, url, status, body) values (p_spot, p_url, r.status,
    case when r.status = 200 then app.html_text(convert_from(convert_to(r.content, 'UTF8'), 'UTF8')) end)
  on conflict (spot_id, url) do update set status = excluded.status, body = excluded.body, fetched_at = now();
  return r.status;
end $$;
revoke all on function app.web_fetch(uuid, text) from public, anon, authenticated;
