-- Výlevka / voda uvnitř kempu: když kemp bere obytné vozy nebo karavany, převezme kemp jejich služby. ROZHODNUTI.md bod 54.
set search_path = public, extensions;

create or replace function app.inherit_child_services() returns int
language plpgsql volatile security definer set search_path = public, extensions as $$
declare n int := 0; r record;
begin
  for r in
    select c.parent_id,
           bool_or(ch.spot_kind = 'dump_station' or ch.dump_station = 'yes') as dump,
           bool_or(ch.spot_kind = 'service_only' or ch.water = 'yes') as water
    from app.spot_context c
    join spot_effective ch on ch.id = c.spot_id and ch.status = 'published'
    where c.active and c.distance_m <= 200 and ch.spot_kind in ('dump_station', 'service_only')
    group by c.parent_id
  loop
    if not exists (select 1 from spot_effective p where p.id = r.parent_id and p.status = 'published'
                   and (p.allows_motorhome = 'yes' or p.allows_caravan = 'yes')
                   and ((r.dump and p.dump_station = 'unknown') or (r.water and p.water = 'unknown'))) then
      continue;
    end if;
    insert into app.spot_overlay (spot_id) values (r.parent_id) on conflict (spot_id) do nothing;
    update app.spot_overlay o set
      dump_station = case when r.dump and o.dump_station = 'unknown' then 'yes'::svc else o.dump_station end,
      water        = case when r.water and o.water = 'unknown' then 'yes'::svc else o.water end
    where o.spot_id = r.parent_id;
    n := n + 1;
  end loop;
  return n;
end $$;
revoke all on function app.inherit_child_services() from public, anon, authenticated;

do $do$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.schedule('inherit-child-services', '58 4 * * *',
      $$select refresh_spot_context(); select app.inherit_child_services();$$);
  end if;
end $do$;
