-- Sdílení uložené trasy odkazem (?trasa=<klíč>): kdo má odkaz, vidí trasu a zastávky, nic víc. ROZHODNUTI.md bod 46.
set search_path = public, extensions;

alter table app.trips add column if not exists share_token uuid unique;

create or replace function api_share_trip(p_id uuid, p_on boolean default true) returns jsonb
language plpgsql volatile security definer set search_path = public, extensions as $$
declare u uuid := require_user(); t uuid;
begin
  update app.trips set share_token = case when p_on then coalesce(share_token, gen_random_uuid()) end
  where id = p_id and user_id = u returning share_token into t;
  if not found then raise exception 'Trasa nenalezena.' using errcode = 'P0002'; end if;
  return jsonb_build_object('ok', true, 'token', t);
end $$;

create or replace function api_shared_trip(p_token uuid) returns jsonb
language plpgsql stable security definer set search_path = public, extensions as $$
declare t app.trips;
begin
  select * into t from app.trips where share_token = p_token and p_token is not null;
  if not found then raise exception 'Sdílená trasa neexistuje nebo ji autor přestal sdílet.' using errcode = 'P0002'; end if;
  return jsonb_build_object(
    'name', t.name, 'route_km', t.route_km, 'minutes', t.minutes, 'by_vehicle', t.by_vehicle, 'buffer_km', t.buffer_km,
    'from', jsonb_build_object('label', t.from_label, 'lon', t.from_lon, 'lat', t.from_lat),
    'to', jsonb_build_object('label', t.to_label, 'lon', t.to_lon, 'lat', t.to_lat),
    'coords', (select jsonb_agg(jsonb_build_array(round(st_x(p.geom)::numeric, 5), round(st_y(p.geom)::numeric, 5)) order by p.path)
               from st_dumppoints(t.line) p),
    'stops', coalesce((select jsonb_agg(spot_list_item(e) || jsonb_build_object('ord', s.ord, 'distance_m', null, 'vehicle_fit', 1) order by s.ord)
               from app.trip_stops s join spot_effective e on e.id = s.spot_id where s.trip_id = t.id and e.status = 'published'), '[]'::jsonb));
end $$;

revoke all on function api_share_trip(uuid, boolean), api_shared_trip(uuid) from public;
grant execute on function api_share_trip(uuid, boolean) to authenticated;
grant execute on function api_shared_trip(uuid) to anon, authenticated;
