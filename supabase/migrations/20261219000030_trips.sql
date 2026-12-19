-- Uložené trasy se zastávkami (k účtu). ROZHODNUTI.md bod 38.
set search_path = public, extensions;

create table if not exists app.trips (
  id          uuid primary key default gen_random_uuid(),
  user_id     uuid not null references profiles(id),
  name        text not null,
  from_label  text, from_lon float8, from_lat float8,
  to_label    text, to_lon float8, to_lat float8,
  line        geometry(LineString, 4326) not null,
  route_km    numeric(7,1),
  minutes     int,
  by_vehicle  boolean not null default false,
  buffer_km   numeric(4,1) not null default 5,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);
create index if not exists trips_user_idx on app.trips(user_id, updated_at desc);
alter table app.trips enable row level security;
revoke all on app.trips from anon, authenticated;

create table if not exists app.trip_stops (
  trip_id  uuid not null references app.trips(id) on delete cascade,
  spot_id  uuid not null references spots(id),
  ord      int not null,
  note     text,
  primary key (trip_id, spot_id)
);
alter table app.trip_stops enable row level security;
revoke all on app.trip_stops from anon, authenticated;

-- uložit novou (p_id null) nebo přepsat svou trasu
create or replace function api_save_trip(
  p_id uuid, p_name text, p_from jsonb, p_to jsonb, p_line float8[], p_km numeric, p_minutes int,
  p_by_vehicle boolean, p_buffer_km numeric, p_stops uuid[]
) returns jsonb
language plpgsql volatile security definer set search_path = public, extensions as $$
declare u uuid := require_user(); n text := check_text(p_name, 80, 'Název'); g geometry; tid uuid;
begin
  if n is null or length(n) < 1 then raise exception 'Zadejte název trasy.' using errcode = '22023'; end if;
  if p_line is null or array_ndims(p_line) <> 2 or array_length(p_line, 1) not between 2 and 600 then
    raise exception 'Neplatná trasa.' using errcode = '22023';
  end if;
  if coalesce(array_length(p_stops, 1), 0) > 60 then raise exception 'Nejvýš 60 zastávek.' using errcode = '22023'; end if;
  select st_setsrid(st_makeline(array_agg(st_makepoint(p_line[i][1], p_line[i][2]) order by i)), 4326)
    into g from generate_subscripts(p_line, 1) i;
  if p_id is null then
    if (select count(*) from app.trips where user_id = u) >= 100 then
      raise exception 'Uložit jde nejvýš 100 tras.' using errcode = '54000';
    end if;
    insert into app.trips (user_id, name, from_label, from_lon, from_lat, to_label, to_lon, to_lat, line,
                           route_km, minutes, by_vehicle, buffer_km)
    values (u, n, left(p_from->>'label', 120), (p_from->>'lon')::float8, (p_from->>'lat')::float8,
            left(p_to->>'label', 120), (p_to->>'lon')::float8, (p_to->>'lat')::float8, g,
            p_km, p_minutes, coalesce(p_by_vehicle, false), coalesce(p_buffer_km, 5))
    returning id into tid;
  else
    update app.trips set name = n, from_label = left(p_from->>'label', 120), from_lon = (p_from->>'lon')::float8,
      from_lat = (p_from->>'lat')::float8, to_label = left(p_to->>'label', 120), to_lon = (p_to->>'lon')::float8,
      to_lat = (p_to->>'lat')::float8, line = g, route_km = p_km, minutes = p_minutes,
      by_vehicle = coalesce(p_by_vehicle, false), buffer_km = coalesce(p_buffer_km, 5), updated_at = now()
    where id = p_id and user_id = u
    returning id into tid;
    if tid is null then raise exception 'Trasa nenalezena.' using errcode = 'P0002'; end if;
    delete from app.trip_stops where trip_id = tid;
  end if;
  insert into app.trip_stops (trip_id, spot_id, ord)
  select tid, s, o from unnest(coalesce(p_stops, '{}')) with ordinality x(s, o)
  where exists (select 1 from spots where id = s)
  on conflict do nothing;
  return jsonb_build_object('ok', true, 'id', tid);
end $$;

create or replace function api_my_trips() returns jsonb
language plpgsql stable security definer set search_path = public, extensions as $$
declare u uuid := auth.uid();
begin
  if u is null then raise exception 'Pro tuto akci se přihlaste.' using errcode = '28000'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object(
      'id', t.id, 'name', t.name, 'from_label', t.from_label, 'to_label', t.to_label, 'route_km', t.route_km,
      'minutes', t.minutes, 'updated_at', t.updated_at,
      'stops', (select count(*) from app.trip_stops s where s.trip_id = t.id)) order by t.updated_at desc)
    from app.trips t where t.user_id = u), '[]'::jsonb);
end $$;

create or replace function api_trip_get(p_id uuid) returns jsonb
language plpgsql stable security definer set search_path = public, extensions as $$
declare u uuid := auth.uid(); t app.trips;
begin
  if u is null then raise exception 'Pro tuto akci se přihlaste.' using errcode = '28000'; end if;
  select * into t from app.trips where id = p_id and user_id = u;
  if not found then raise exception 'Trasa nenalezena.' using errcode = 'P0002'; end if;
  return jsonb_build_object(
    'id', t.id, 'name', t.name, 'route_km', t.route_km, 'minutes', t.minutes, 'by_vehicle', t.by_vehicle,
    'buffer_km', t.buffer_km,
    'from', jsonb_build_object('label', t.from_label, 'lon', t.from_lon, 'lat', t.from_lat),
    'to', jsonb_build_object('label', t.to_label, 'lon', t.to_lon, 'lat', t.to_lat),
    'coords', (select jsonb_agg(jsonb_build_array(round(st_x(p.geom)::numeric, 5), round(st_y(p.geom)::numeric, 5)) order by p.path)
               from st_dumppoints(t.line) p),
    'stops', coalesce((select jsonb_agg(spot_list_item(e) || jsonb_build_object('ord', s.ord, 'distance_m', null, 'vehicle_fit', 1)
                        order by s.ord)
               from app.trip_stops s join spot_effective e on e.id = s.spot_id where s.trip_id = t.id), '[]'::jsonb));
end $$;

create or replace function api_delete_trip(p_id uuid) returns jsonb
language plpgsql volatile security definer set search_path = public, extensions as $$
declare u uuid := require_user();
begin
  delete from app.trips where id = p_id and user_id = u;
  return jsonb_build_object('ok', found);
end $$;

revoke all on function api_save_trip(uuid, text, jsonb, jsonb, float8[], numeric, int, boolean, numeric, uuid[]),
  api_my_trips(), api_trip_get(uuid), api_delete_trip(uuid) from public, anon;
grant execute on function api_save_trip(uuid, text, jsonb, jsonb, float8[], numeric, int, boolean, numeric, uuid[]),
  api_my_trips(), api_trip_get(uuid), api_delete_trip(uuid) to authenticated;
