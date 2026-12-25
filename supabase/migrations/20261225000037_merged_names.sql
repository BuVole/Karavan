-- Název sloučeného místa: z názvů všech jeho OSM objektů vybrat nejlepší (ne „recepce“, nejdelší),
-- pokud ho neurčila redakce. Volá se po automatickém slučování. ROZHODNUTI.md bod 45.
set search_path = public, extensions;

create or replace function app.fix_merged_names() returns int
language plpgsql volatile security definer set search_path = public, extensions as $$
declare n int;
begin
  with merged as (
    select distinct redirect_to as id from spots where redirect_to is not null
  ), best as (
    select m.id, (select o.name from osm.objects o where o.spot_id = m.id and o.gone_at is null and o.name is not null
                  order by (o.name ~* 'recep') asc, length(o.name) desc limit 1) as name
    from merged m
  ), cur as (
    select b.id, b.name as best, e.name as now_name from best b join spot_effective e on e.id = b.id
    left join app.spot_overlay ov on ov.spot_id = b.id
    where b.name is not null and ov.name is null and e.name is distinct from b.name
  )
  insert into app.spot_overlay (spot_id, name) select id, best from cur
  on conflict (spot_id) do update set name = excluded.name where app.spot_overlay.name is null;
  get diagnostics n = row_count;
  return n;
end $$;
revoke all on function app.fix_merged_names() from public, anon, authenticated;

do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.schedule('auto-merge', '50 4 * * *',
      $j$select app.auto_merge_duplicates(false), app.fix_merged_names()$j$);
  end if;
end $$;
