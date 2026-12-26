-- Slučování duplicit se stejným názvem do 3 km (ČSÚ adresa vs. OSM areál). ROZHODNUTI.md bod 49.
set search_path = public, extensions;

create or replace function app.auto_merge_duplicates(p_dry boolean default true) returns jsonb
language plpgsql volatile security definer set search_path = public, extensions as $$
declare r record; n int := 0; pairs jsonb := '[]';
begin
  for r in
    with e as (
      select s.id, s.spot_kind, s.geom, s.created_at, app.norm_spot_name(ef.name) as nn, ef.name,
             (select count(*) from osm.objects o where o.spot_id = s.id and o.gone_at is null)
             + (select count(*) from official.objects o where o.spot_id = s.id and o.gone_at is null) as srcs,
             exists (select 1 from osm.objects o where o.spot_id = s.id and o.gone_at is null) as has_osm
      from spots s join spot_effective ef on ef.id = s.id
      where s.status = 'published' and not s.is_demo and s.redirect_to is null
        and s.spot_kind in ('campsite', 'caravan_site', 'aire', 'private_host')
    ), pr as (
      select a.*, b.id as b_id, b.spot_kind as b_kind, b.created_at as b_created, b.nn as b_nn, b.name as b_name, b.srcs as b_srcs, b.has_osm as b_has_osm,
             st_distance(a.geom, b.geom) as m
      from e a join e b on a.id < b.id and st_dwithin(a.geom, b.geom, 3000)
    )
    select *,
      -- vítěz
      case when (nn is not null) <> (b_nn is not null) then (case when nn is not null then id else b_id end)
           when (name ~* 'recep') <> (b_name ~* 'recep') then (case when b_name ~* 'recep' then id else b_id end)
           when m > 250 and has_osm <> b_has_osm then (case when has_osm then id else b_id end)
           when (spot_kind = 'campsite') <> (b_kind = 'campsite') then (case when spot_kind = 'campsite' then id else b_id end)
           when length(coalesce(name, '')) <> length(coalesce(b_name, '')) then (case when length(name) > length(b_name) then id else b_id end)
           when srcs <> b_srcs then (case when srcs > b_srcs then id else b_id end)
           else (case when created_at <= b_created then id else b_id end) end as winner
    from pr
    where (nn is not null and b_nn is not null and similarity(nn, b_nn) >= 0.9 and m <= 250)
       -- stejný název dál od sebe (bod z ČSÚ podle adresy vs. areál z OSM), obecné názvy ne
       or (nn = b_nn and m <= 3000 and length(nn) >= 5
           and nn !~ '^(skautske |taboriste$|sektor |nahoda$|chatova osada$|rekreacni stredisko$|camping$|kemp$|minikemp$|stellplatz$|parkoviste)')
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

-- ručně ověřené dvojice s odlišně napsaným názvem (26. 12. 2026)
create or replace function app.merge_by_id8(a8 text, b8 text) returns void language plpgsql security definer set search_path = public, extensions as $$
declare a uuid; b uuid; ao boolean; bo boolean;
begin
  select id into a from spots where left(id::text, 8) = a8 and status = 'published' and redirect_to is null;
  select id into b from spots where left(id::text, 8) = b8 and status = 'published' and redirect_to is null;
  if a is null or b is null then return; end if;
  ao := exists (select 1 from osm.objects o where o.spot_id = a and o.gone_at is null);
  bo := exists (select 1 from osm.objects o where o.spot_id = b and o.gone_at is null);
  if bo and not ao then perform merge_spots(b, a, 'manual_review'); else perform merge_spots(a, b, 'manual_review'); end if;
end $$;
revoke all on function app.merge_by_id8(text, text) from public, anon, authenticated;
