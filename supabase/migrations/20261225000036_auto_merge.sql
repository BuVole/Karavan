-- Automatické slučování zjevných duplicit (ROZHODNUTI.md bod 45):
--  A) stejný název po očištění (Autokemp/ATC/Camp/recepce…) do 250 m,
--  B) bezejmenný kemp / místo pro karavany do 60 m od pojmenovaného (typicky stání uvnitř kempu),
--  C) dvě bezejmenná místa do 25 m.
-- Vítěz: pojmenovaný > kemp > víc zdrojů > starší. merge_spots přenese i fotky, formuláře, klíče a zastávky.
set search_path = public, extensions;

create or replace function merge_spots(p_winner uuid, p_loser uuid, p_actor text default 'system')
returns void
language plpgsql volatile security definer set search_path = public, extensions as $$
declare
  w_status legality;
  l_status legality;
begin
  if p_winner = p_loser then return; end if;
  select status into w_status from app.spot_legality where spot_id = p_winner and is_current;
  select status into l_status from app.spot_legality where spot_id = p_loser and is_current;

  update osm.objects set spot_id = p_winner where spot_id = p_loser;
  update official.objects set spot_id = p_winner where spot_id = p_loser;
  update partner.listings set spot_id = p_winner where spot_id = p_loser;
  update spot_sources set spot_id = p_winner where spot_id = p_loser
    and not exists (select 1 from spot_sources w where w.spot_id = p_winner and w.source_kind = spot_sources.source_kind
                    and w.external_id is not distinct from spot_sources.external_id);
  update app.reviews set spot_id = p_winner where spot_id = p_loser;
  update app.verifications set spot_id = p_winner where spot_id = p_loser;
  update app.occupancy_reports set spot_id = p_winner where spot_id = p_loser;
  update app.safety_reports set spot_id = p_winner where spot_id = p_loser;
  update app.reports set spot_id = p_winner where spot_id = p_loser;
  update app.photos set spot_id = p_winner where spot_id = p_loser;
  update app.spot_photos set spot_id = p_winner where spot_id = p_loser;
  update app.operator_submissions set spot_id = p_winner where spot_id = p_loser;
  update app.operator_tokens set spot_id = p_winner where spot_id = p_loser
    and not exists (select 1 from app.operator_tokens where spot_id = p_winner);
  insert into app.trip_stops (trip_id, spot_id, ord, note)
    select trip_id, p_winner, ord, note from app.trip_stops where spot_id = p_loser on conflict do nothing;
  delete from app.trip_stops where spot_id = p_loser;
  update app.spot_overlay set spot_id = p_winner
   where spot_id = p_loser and not exists (select 1 from app.spot_overlay where spot_id = p_winner);

  if coalesce(w_status, 'unknown') = 'unknown' and coalesce(l_status, 'unknown') <> 'unknown' then
    update app.spot_legality set is_current = false where spot_id = p_winner and is_current;
    update app.spot_legality set spot_id = p_winner where spot_id = p_loser;
  else
    update app.spot_legality set is_current = false, spot_id = p_winner where spot_id = p_loser;
  end if;

  update spots set status = 'archived', redirect_to = p_winner, updated_at = now() where id = p_loser;
  update dedup_candidates set status = 'merged'
   where status = 'open' and ((spot_a = p_winner and spot_b = p_loser) or (spot_a = p_loser and spot_b = p_winner));
  insert into audit_log (actor_system, action, object_type, object_id, old_value, new_value)
  values (p_actor, 'merge_spots', 'spot', p_loser, jsonb_build_object('status', 'published'),
          jsonb_build_object('status', 'archived', 'redirect_to', p_winner));
end $$;
revoke all on function merge_spots(uuid, uuid, text) from public, anon, authenticated;

create or replace function app.norm_spot_name(n text) returns text
language sql immutable set search_path = public, extensions as $$
  select nullif(btrim(regexp_replace(regexp_replace(lower(unaccent(coalesce(n, ''))),
    '\m(ak|atc|autokemp|autocamp|autocamping|kemp|camp|camping|campsite|kempink|kempinek|recepce|reception|areal|resort|stellplatz)\M|[^a-z0-9 ]', ' ', 'g'),
    '\s+', ' ', 'g')), '')
$$;

-- p_dry = true jen vypíše, co by sloučil
create or replace function app.auto_merge_duplicates(p_dry boolean default true) returns jsonb
language plpgsql volatile security definer set search_path = public, extensions as $$
declare r record; n int := 0; pairs jsonb := '[]';
begin
  for r in
    with e as (
      select s.id, s.spot_kind, s.geom, s.created_at, app.norm_spot_name(ef.name) as nn, ef.name,
             (select count(*) from osm.objects o where o.spot_id = s.id and o.gone_at is null)
             + (select count(*) from official.objects o where o.spot_id = s.id and o.gone_at is null) as srcs
      from spots s join spot_effective ef on ef.id = s.id
      where s.status = 'published' and not s.is_demo and s.redirect_to is null
        and s.spot_kind in ('campsite', 'caravan_site', 'aire', 'private_host')
    ), pr as (
      select a.*, b.id as b_id, b.spot_kind as b_kind, b.created_at as b_created, b.nn as b_nn, b.name as b_name, b.srcs as b_srcs,
             st_distance(a.geom, b.geom) as m
      from e a join e b on a.id < b.id and st_dwithin(a.geom, b.geom, 250)
    )
    select *,
      -- vítěz
      case when (nn is not null) <> (b_nn is not null) then (case when nn is not null then id else b_id end)
           when (name ~* 'recep') <> (b_name ~* 'recep') then (case when b_name ~* 'recep' then id else b_id end)
           when (spot_kind = 'campsite') <> (b_kind = 'campsite') then (case when spot_kind = 'campsite' then id else b_id end)
           when length(coalesce(name, '')) <> length(coalesce(b_name, '')) then (case when length(name) > length(b_name) then id else b_id end)
           when srcs <> b_srcs then (case when srcs > b_srcs then id else b_id end)
           else (case when created_at <= b_created then id else b_id end) end as winner
    from pr
    where (nn is not null and b_nn is not null and similarity(nn, b_nn) >= 0.9 and m <= 250)
       or ((nn is null) <> (b_nn is null) and m <= 60)
       or (nn is null and b_nn is null and m <= 25)
    order by m
  loop
    -- dvojice, jejíž člen už byl sloučen v tomto běhu, přeskočit
    if exists (select 1 from spots where id in (r.id, r.b_id) and redirect_to is not null) then continue; end if;
    n := n + 1;
    if jsonb_array_length(pairs) < 300 then
      pairs := pairs || jsonb_build_object('keep', case when r.winner = r.id then r.name else r.b_name end,
                                           'merge', case when r.winner = r.id then r.b_name else r.name end,
                                           'm', round(r.m));
    end if;
    if not p_dry then
      perform merge_spots(r.winner, case when r.winner = r.id then r.b_id else r.id end, 'auto_merge');
    end if;
  end loop;
  if not p_dry and n > 0 then perform refresh_spot_context(); end if;
  return jsonb_build_object('merged', n, 'dry', p_dry, 'pairs', pairs);
end $$;
revoke all on function app.auto_merge_duplicates(boolean) from public, anon, authenticated;

do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.schedule('auto-merge', '50 4 * * *', $j$select app.auto_merge_duplicates(false)$j$);
  end if;
end $$;
