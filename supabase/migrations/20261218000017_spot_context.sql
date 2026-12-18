-- Výlevka, voda nebo stání bez vlastního jména uvnitř kempu dostane kontext: „Výlevka · Autokemp Seč Pláž“.
-- Předpočítaná tabulka app.spot_context (obnovuje se po importech a denně cronem).
set search_path = public, extensions;

create table if not exists app.spot_context (
  spot_id     uuid primary key references spots(id),
  parent_id   uuid not null references spots(id),
  parent_name text not null,
  distance_m  numeric(6,1) not null,
  active      boolean not null default true,
  updated_at  timestamptz not null default now()
);
alter table app.spot_context enable row level security;
revoke all on app.spot_context from anon, authenticated;

-- obecný název = žádný, nebo jen popis druhu („Výlevka“, „Stání pro obytné vozy“, „Parkoviště“…)
create or replace function is_generic_name(n text) returns boolean
language sql immutable set search_path = public, extensions as $$
  select n is null or btrim(n) = '' or lower(unaccent(btrim(n))) ~ (
    '^(vylevka|stani|stani pro (obytne vozy|obytna auta|karavany)|parkoviste|parkoviste pro (obytne vozy|karavany|obytna auta)'
    || '|kemp|camp|camping|wc|toalety|voda|pitna voda|servis|dump station|sanitary dump station|wohnmobilstellplatz'
    || '|stellplatz|aire|motorhome parking|caravan site)$')
$$;

create or replace function refresh_spot_context() returns int
language plpgsql volatile security definer set search_path = public, extensions as $$
declare n int;
begin
  -- přepočítání; záznamy, které už neplatí, se jen vypnou (active=false)
  update app.spot_context set active = false;
  with child as (
    select e.id, e.geom, e.spot_kind from spot_effective e
    where e.status = 'published' and is_generic_name(e.name)
      and e.spot_kind in ('dump_station','service_only','caravan_site','parking','aire','other')
  ), best as (
    select distinct on (c.id) c.id as spot_id, p.id as parent_id, p.name as parent_name,
           st_distance(c.geom, p.geom) as d
    from child c
    join spots ps on ps.id <> c.id and ps.status = 'published'
                 and ps.spot_kind in ('campsite','caravan_site','private_host')
                 and st_dwithin(ps.geom, c.geom, 400)
    cross join lateral (select e.id, e.name, e.geom from spot_effective e where e.id = ps.id) p
    where not is_generic_name(p.name)
    order by c.id, st_distance(c.geom, p.geom)
  ), up as (
    insert into app.spot_context as x (spot_id, parent_id, parent_name, distance_m, updated_at)
    select spot_id, parent_id, parent_name, round(d::numeric, 1), now() from best
    on conflict (spot_id) do update set parent_id = excluded.parent_id, parent_name = excluded.parent_name,
      distance_m = excluded.distance_m, updated_at = now(), active = true
    returning 1
  )
  select count(*) into n from up;
  return n;
end $$;
revoke all on function refresh_spot_context() from public, anon, authenticated;

-- seznam a mapa: parent_name v položce
create or replace function spot_list_item(e spot_effective) returns jsonb
language sql stable set search_path = public, extensions as $$
  select jsonb_build_object(
    'id', e.id, 'name', e.name, 'spot_kind', e.spot_kind,
    'parent_name', (select c.parent_name from app.spot_context c where c.spot_id = e.id and c.active),
    'lon', st_x(e.geom::geometry), 'lat', st_y(e.geom::geometry),
    'legality_display', e.legality_display, 'legality_verified_at', e.legality_verified_at,
    'freshness_score', e.freshness_score, 'freshness_at', e.freshness_at,
    'fee', e.fee, 'is_demo', e.is_demo,
    'water', e.water, 'dump_station', e.dump_station, 'electricity', e.electricity,
    'laundry', e.laundry, 'toilets', e.toilets, 'showers', e.showers,
    'full_reports', (select count(*) from app.occupancy_reports o
                     where o.spot_id = e.id and o.state = 'full' and o.expires_at > now())
  )
$$;

create or replace function api_spot_detail(p_id uuid, p_all_reviews boolean default false) returns jsonb
language plpgsql stable security definer set search_path = public, extensions as $$
declare
  e spot_effective;
  j jsonb;
begin
  select * into e from spot_effective where id = p_id;
  if not found or e.status not in ('published', 'archived') then
    raise exception 'Místo nenalezeno.' using errcode = 'P0002';
  end if;
  if e.redirect_to is not null then
    -- po sloučení duplicit (7.2) klient přejde na nové ID
    return jsonb_build_object('redirect_to', e.redirect_to);
  end if;
  j := to_jsonb(e) - 'geom';
  return (select jsonb_object_agg(k, v) from jsonb_each(j) as x(k, v) where k not like '%\_src')
    || jsonb_build_object(
      'lon', st_x(e.geom::geometry), 'lat', st_y(e.geom::geometry),
      'field_sources', (select jsonb_object_agg(left(k, -4), v) from jsonb_each(j) as x(k, v) where k like '%\_src'),
      'sources', coalesce((select jsonb_agg(jsonb_build_object(
          'source_kind', s.source_kind, 'source_name', s.source_name, 'external_id', s.external_id,
          'source_url', s.source_url, 'license', s.license, 'imported_at', s.imported_at) order by s.source_kind)
        from spot_sources s where s.spot_id = p_id and s.revoked_at is null), '[]'),
      'occupancy_24h', coalesce((select jsonb_agg(x order by x.n desc) from (
          select state, count(*)::int as n, max(created_at) as last_at from app.occupancy_reports
          where spot_id = p_id and expires_at > now() group by state) x), '[]'),
      'safety_12m', coalesce((select jsonb_agg(x order by x.n desc) from (
          select type, count(*)::int as n, max(happened_on) as last_on from app.safety_reports
          where spot_id = p_id and status = 'approved' and created_at > now() - interval '12 months'
          group by type) x), '[]'),
      'reviews', coalesce((select jsonb_agg(x order by x.created_at desc) from (
          select r.id, r.rating, r.body, r.visited_on, r.created_at,
                 case when r.user_id is null or pr.status <> 'active' then 'smazaný uživatel'
                      else coalesce(pr.display_name, 'uživatel') end as author
          from app.reviews r left join profiles pr on pr.id = r.user_id
          where r.spot_id = p_id and r.status = 'approved' and r.deleted_at is null
            and (p_all_reviews or r.created_at > now() - interval '12 months')
          order by r.created_at desc limit 20) x), '[]'),
      'photos', coalesce((select jsonb_agg(jsonb_build_object('id', ph.id, 'storage_key', ph.storage_key,
          'width', ph.width, 'height', ph.height, 'license', ph.license))
        from app.photos ph where ph.spot_id = p_id and ph.status = 'approved' and ph.deleted_at is null), '[]'),
      'rules', (select jsonb_build_object('title', rp.title, 'body_md', rp.body_md, 'updated_at', rp.updated_at,
                  'disclaimer', 'Není právní rada.')
                from app.rules_pages rp where rp.country_code = e.country_code and rp.region is null
                order by rp.updated_at desc limit 1),
      'parent_name', (select c.parent_name from app.spot_context c where c.spot_id = p_id and c.active),
      'parent_id', (select c.parent_id from app.spot_context c where c.spot_id = p_id and c.active),
      'disclaimer', 'Toto není úřední povolení. Před přespáním zkontrolujte značky a pravidla místa.',
      'attribution', jsonb_build_object(
        'text', 'Mapová data © OpenStreetMap contributors, dostupná pod ODbL.',
        'url', 'https://www.openstreetmap.org/copyright')
    );
end $$;


-- přepočítat hned a pak denně (po nočních importech)
select refresh_spot_context();
do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.schedule('spot-context', '55 4 * * *', $job$select refresh_spot_context()$job$);
  end if;
end $$;
