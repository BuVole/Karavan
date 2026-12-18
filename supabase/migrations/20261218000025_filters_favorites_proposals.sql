-- Filtry Zdarma / Celoročně / Se psem, oblíbená místa, návrh nového místa uživatelem (ROZHODNUTI.md body 29–31).
set search_path = public, extensions;

-- ------------------------------------------------------------ filtry
create or replace function spot_year_round(p_id uuid, p_hours text) returns boolean
language sql stable security definer set search_path = public, extensions as $$
  select coalesce(p_hours = '24/7', false)
      or exists (select 1 from official.objects o where o.spot_id = p_id and o.gone_at is null
                 and o.payload->>'sezona' = 'Celoroční provoz')
$$;
revoke all on function spot_year_round(uuid, text) from public, anon, authenticated;

drop function if exists api_search_spots(float8[], float8, float8, float8, text[], text, boolean, text, jsonb, text[], text, int, int);
create or replace function api_search_spots(
  p_bbox float8[] default null,          -- [minLon, minLat, maxLon, maxLat]
  p_lat float8 default null,
  p_lon float8 default null,
  p_radius_km float8 default 25,
  p_services text[] default '{}',
  p_legality text default 'allowed_or_unknown',
  p_show_forbidden boolean default false,
  p_fit text default 'soft',              -- strict = jen kam se určitě vejdu
  p_vehicle jsonb default null,           -- {type, length, trailer_length, combined_length, height, width, weight}
  p_kinds text[] default null,
  p_sort text default 'distance',         -- distance | freshness
  p_limit int default 200,
  p_offset int default 0,
  p_extra text[] default '{}'            -- free | year_round | pets
) returns jsonb
language plpgsql stable security definer set search_path = public, extensions as $$
declare
  pt geography;
  env geography;
  allowed text[];
  min_fit int;
  items jsonb;
  total int;
begin
  perform check_services(p_services);
  if exists (select 1 from unnest(coalesce(p_extra, '{}')) x where x not in ('free', 'year_round', 'pets')) then
    raise exception 'Neznámý filtr.' using errcode = '22023';
  end if;
  allowed := legality_allowed(p_legality, p_show_forbidden);
  if p_fit not in ('soft', 'strict') then raise exception 'fit musí být soft nebo strict' using errcode = '22023'; end if;
  if p_sort not in ('distance', 'freshness') then raise exception 'sort musí být distance nebo freshness' using errcode = '22023'; end if;
  if p_limit < 1 or p_limit > 500 then raise exception 'limit musí být 1 až 500' using errcode = '22023'; end if;
  min_fit := case when p_fit = 'strict' then 2 else 1 end;

  if p_lat is not null and p_lon is not null then
    if p_radius_km <= 0 or p_radius_km > 150 then
      raise exception 'Okruh max 150 km.' using errcode = '22023';
    end if;
    pt := st_setsrid(st_makepoint(p_lon, p_lat), 4326)::geography;
  elsif p_bbox is not null then
    if array_length(p_bbox, 1) <> 4 or not (p_bbox[1] < p_bbox[3] and p_bbox[2] < p_bbox[4]) then
      raise exception 'bbox musí být [minLon, minLat, maxLon, maxLat].' using errcode = '22023';
    end if;
    if (p_bbox[3] - p_bbox[1]) * (p_bbox[4] - p_bbox[2]) > 16 then
      raise exception 'Výřez je příliš velký. Přibližte mapu, nebo použijte offline balíček.' using errcode = '22023';
    end if;
    env := st_makeenvelope(p_bbox[1], p_bbox[2], p_bbox[3], p_bbox[4], 4326)::geography;
  else
    raise exception 'Zadejte bbox, nebo lat a lon.' using errcode = '22023';
  end if;

  with base as (
    select e,
           case when pt is not null then st_distance(e.geom, pt) end as distance_m,
           vehicle_fit(e.max_length_m, e.max_height_m, e.max_width_m, e.max_weight_t,
                       e.allows_motorhome, e.allows_caravan, p_vehicle) as fit,
           e.freshness_score as fs
    from spot_effective e
    where e.status = 'published'
      and e.legality_display = any(allowed)
      and services_ok(e, coalesce(p_services, '{}'))
      and (p_kinds is null or e.spot_kind::text = any(p_kinds))
      and (pt is null or st_dwithin(e.geom, pt, p_radius_km * 1000))
      and (env is null or e.geom && env)
      and (not ('free' = any(p_extra)) or e.fee = 'free')
      and (not ('pets' = any(p_extra)) or e.pets = 'yes')
      and (not ('year_round' = any(p_extra)) or spot_year_round(e.id, e.opening_hours))
  ), page as (
    select *, row_number() over (
      order by fit desc,
               case when p_sort = 'freshness' then fs end desc nulls last,
               distance_m nulls last, fs desc) as rn
    from base where fit >= min_fit
  )
  select coalesce(jsonb_agg(spot_list_item(p.e) ||
           jsonb_build_object('distance_m', p.distance_m, 'vehicle_fit', p.fit) order by p.rn), '[]'::jsonb),
         count(*)
  into items, total
  from page p where p.rn > p_offset and p.rn <= p_offset + p_limit + 1;

  return jsonb_build_object(
    'items', case when total > p_limit then items - (jsonb_array_length(items) - 1) else items end,
    'has_more', total > p_limit,
    'attribution', jsonb_build_object(
      'text', 'Mapová data © OpenStreetMap contributors, dostupná pod ODbL.',
      'url', 'https://www.openstreetmap.org/copyright')
  );
end $$;
revoke all on function api_search_spots(float8[], float8, float8, float8, text[], text, boolean, text, jsonb, text[], text, int, int, text[]) from public;
grant execute on function api_search_spots(float8[], float8, float8, float8, text[], text, boolean, text, jsonb, text[], text, int, int, text[]) to anon, authenticated;

-- ------------------------------------------------------------ oblíbená místa
create table if not exists app.favorites (
  user_id    uuid not null references profiles(id),
  spot_id    uuid not null references spots(id),
  created_at timestamptz not null default now(),
  primary key (user_id, spot_id)
);
alter table app.favorites enable row level security;
revoke all on app.favorites from anon, authenticated;

create or replace function api_set_favorite(p_spot_id uuid, p_on boolean) returns jsonb
language plpgsql volatile security definer set search_path = public, extensions as $$
declare u uuid := require_user();
begin
  if p_on then
    perform require_published_spot(p_spot_id);
    if (select count(*) from app.favorites where user_id = u) >= 1000 then
      raise exception 'Oblíbených míst může být nejvýš 1000.' using errcode = '54000';
    end if;
    insert into app.favorites (user_id, spot_id) values (u, p_spot_id) on conflict do nothing;
  else
    delete from app.favorites where user_id = u and spot_id = p_spot_id;
  end if;
  return jsonb_build_object('ok', true, 'on', p_on);
end $$;

create or replace function api_my_favorites() returns jsonb
language plpgsql stable security definer set search_path = public, extensions as $$
declare u uuid := auth.uid();
begin
  if u is null then raise exception 'Pro tuto akci se přihlaste.' using errcode = '28000'; end if;
  return coalesce((
    select jsonb_agg(spot_list_item(e) || jsonb_build_object('distance_m', null, 'vehicle_fit', 1, 'favorited_at', f.created_at)
                     order by f.created_at desc)
    from app.favorites f join spot_effective e on e.id = f.spot_id
    where f.user_id = u and e.status = 'published'), '[]'::jsonb);
end $$;

-- sloučení duplicit přenese i oblíbená
create or replace function app.favorites_move_on_merge() returns trigger
language plpgsql security definer set search_path = public, extensions as $$
begin
  if new.redirect_to is not null and old.redirect_to is null then
    insert into app.favorites (user_id, spot_id, created_at)
      select user_id, new.redirect_to, created_at from app.favorites where spot_id = new.id
      on conflict do nothing;
  end if;
  return new;
end $$;
create or replace trigger favorites_move_on_merge after update of redirect_to on spots
  for each row execute function app.favorites_move_on_merge();

-- ------------------------------------------------------------ návrh nového místa uživatelem
-- Místo vznikne jako 'in_review' (není vidět), do moderace; zveřejní ho až spot_publish(id).
create table if not exists app.spot_proposals (
  spot_id     uuid primary key references spots(id),
  user_id     uuid not null references profiles(id),
  note        text,
  overnight   text not null default 'unknown' check (overnight in ('yes', 'no', 'unknown')),
  status      moderation_status not null default 'pending',
  created_at  timestamptz not null default now(),
  reviewed_at timestamptz
);
alter table app.spot_proposals enable row level security;
revoke all on app.spot_proposals from anon, authenticated;

create or replace function api_propose_spot(
  p_lat float8, p_lon float8, p_kind text, p_name text, p_data jsonb default '{}', p_note text default null,
  p_overnight text default 'unknown'
) returns jsonb
language plpgsql volatile security definer set search_path = public, extensions as $$
declare
  u uuid := require_user();
  g geography;
  n text := check_text(p_name, 120, 'Název');
  nt text := check_text(p_note, 1000, 'Popis');
  d jsonb := coalesce(p_data, '{}');
  near record;
  sid uuid;
begin
  if p_lat is null or p_lon is null or p_lat not between 34 and 72 or p_lon not between -25 and 45 then
    raise exception 'Místo musí ležet v Evropě.' using errcode = '22023';
  end if;
  if p_kind not in ('campsite', 'caravan_site', 'aire', 'parking', 'private_host', 'dump_station', 'service_only') then
    raise exception 'Neznámý druh místa.' using errcode = '22023';
  end if;
  if p_overnight not in ('yes', 'no', 'unknown') then raise exception 'Neplatná hodnota přespání.' using errcode = '22023'; end if;
  if (select count(*) from app.spot_proposals where user_id = u and created_at > now() - interval '1 day') >= 10 then
    raise exception 'Dnes už jste navrhli hodně míst. Zkuste to zítra.' using errcode = '54000';
  end if;
  g := st_setsrid(st_makepoint(p_lon, p_lat), 4326)::geography;
  select e.id, e.name, round(st_distance(e.geom, g))::int as m into near
  from spot_effective e where e.status in ('published', 'in_review') and st_dwithin(e.geom, g, 40)
  order by e.geom <-> g limit 1;
  if found then
    raise exception 'Tady už místo je (% m): %. Doplňte prosím údaje u něj.', near.m, coalesce(near.name, 'bez názvu')
      using errcode = '23505';
  end if;
  -- hodnoty služeb: jen povolené
  if exists (select 1 from jsonb_each_text(d) x
             where x.key not in ('water', 'dump_station', 'electricity', 'toilets', 'showers', 'fee', 'allows_motorhome', 'allows_caravan')
                or x.value not in ('yes', 'no', 'unknown', 'customers_only', 'free', 'paid', 'conditional')) then
    raise exception 'Neplatné údaje o službách.' using errcode = '22023';
  end if;

  insert into spots (status, spot_kind, geom, country_code, primary_source_kind)
  values ('in_review', p_kind::spot_kind, g, null, 'user') returning id into sid;
  insert into app.spot_overlay (spot_id, name, water, dump_station, electricity, toilets, showers, fee, allows_motorhome, allows_caravan)
  values (sid, n,
    coalesce((d->>'water')::svc, 'unknown'), coalesce((d->>'dump_station')::svc, 'unknown'),
    coalesce((d->>'electricity')::svc, 'unknown'), coalesce((d->>'toilets')::svc, 'unknown'),
    coalesce((d->>'showers')::svc, 'unknown'), coalesce((d->>'fee')::fee_kind, 'unknown'),
    coalesce((d->>'allows_motorhome')::tri, 'unknown'), coalesce((d->>'allows_caravan')::tri, 'unknown'));
  insert into spot_sources (spot_id, source_kind, source_name, external_id, license)
  values (sid, 'user', 'Uživatel Stání', 'proposal:' || sid, 'příspěvek uživatele');
  insert into app.spot_proposals (spot_id, user_id, note, overnight) values (sid, u, nt, p_overnight);
  insert into moderation_queue (object_type, object_id, reason, priority)
  values ('spot', sid, 'Návrh nového místa od uživatele', 2);
  return jsonb_build_object('ok', true, 'id', sid);
exception when invalid_text_representation then
  raise exception 'Neplatné údaje o službách.' using errcode = '22023';
end $$;

-- Schválení návrhu (jen správce / service_role).
create or replace function spot_publish(p_id uuid) returns jsonb
language plpgsql volatile security definer set search_path = public, extensions as $$
declare p app.spot_proposals;
begin
  select * into p from app.spot_proposals where spot_id = p_id and status = 'pending' for update;
  if not found then raise exception 'Návrh % neexistuje nebo už je vyřízený', p_id; end if;
  update spots set status = 'published', published_at = now(), updated_at = now() where id = p_id;
  if p.overnight <> 'unknown' then
    insert into app.spot_legality (spot_id, status, basis, note)
    values (p_id, case when p.overnight = 'yes' then 'overnight_allowed' else 'forbidden' end::legality, 'user_report',
            'Podle uživatele, který místo přidal. Neověřeno na místě.');
  end if;
  update app.spot_proposals set status = 'approved', reviewed_at = now() where spot_id = p_id;
  update moderation_queue set status = 'done' where object_id = p_id and reason = 'Návrh nového místa od uživatele';
  return jsonb_build_object('ok', true);
end $$;

revoke all on function api_set_favorite(uuid, boolean), api_my_favorites(),
  api_propose_spot(float8, float8, text, text, jsonb, text, text), spot_publish(uuid) from public, anon, authenticated;
grant execute on function api_set_favorite(uuid, boolean), api_my_favorites(),
  api_propose_spot(float8, float8, text, text, jsonb, text, text) to authenticated;
