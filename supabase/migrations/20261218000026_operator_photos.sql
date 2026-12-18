-- Fotky od provozovatele ve formuláři (sprchy, WC, výlevka, stání, příjezd). ROZHODNUTI.md bod 32.
-- Soubory leží v soukromém úložišti 'spot-photos' (inbox/<místo>/…); vidět jsou až po schválení.
set search_path = public, extensions;

alter table app.operator_submissions add column if not exists token uuid not null default gen_random_uuid();

create table if not exists app.spot_photos (
  id            bigserial primary key,
  spot_id       uuid not null references spots(id),
  path          text not null unique,
  category      text not null check (category in ('showers', 'toilets', 'dump_station', 'pitch', 'access', 'reception', 'other')),
  submission_id bigint references app.operator_submissions(id),
  status        moderation_status not null default 'pending',
  created_at    timestamptz not null default now()
);
create index if not exists spot_photos_spot_idx on app.spot_photos(spot_id, status);
alter table app.spot_photos enable row level security;
revoke all on app.spot_photos from anon, authenticated;

create or replace function api_operator_submit(p_spot_id uuid, p_data jsonb, p_contact jsonb, p_hp text default null)
returns jsonb language plpgsql volatile security definer set search_path = public, extensions as $$
declare d jsonb; k text; nid bigint; tok uuid;
begin
  if coalesce(p_hp, '') <> '' then return jsonb_build_object('ok', true); end if;  -- past na roboty
  if not exists (select 1 from spots where id = p_spot_id and status = 'published') then
    raise exception 'Místo neexistuje';
  end if;
  if coalesce(p_contact->>'consent', 'false') <> 'true' then raise exception 'Chybí souhlas se zpracováním kontaktu'; end if;
  if length(trim(coalesce(p_contact->>'name', ''))) < 2 then raise exception 'Vyplňte jméno'; end if;
  if coalesce(p_contact->>'email', '') !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' or length(p_contact->>'email') > 200 then
    raise exception 'Neplatný e-mail';
  end if;
  if (select count(*) from app.operator_submissions where spot_id = p_spot_id and status = 'pending') >= 3 then
    raise exception 'K tomuto místu už čekají 3 nevyřízená hlášení. Zkuste to prosím později.';
  end if;
  if (select count(*) from app.operator_submissions where created_at > now() - interval '1 day') >= 300 then
    raise exception 'Formulář je dočasně přetížený. Zkuste to prosím zítra.';
  end if;

  -- jen povolená pole, prázdné hodnoty pryč
  select coalesce(jsonb_object_agg(key, value), '{}'::jsonb) into d
  from jsonb_each(coalesce(p_data, '{}'::jsonb))
  where key in ('allows_motorhome', 'allows_caravan', 'water', 'dump_station', 'electricity', 'laundry', 'toilets', 'showers', 'wifi', 'waste_bins', 'shop', 'pets', 'fee', 'max_length_m', 'max_height_m', 'max_width_m', 'max_weight_t', 'price_note', 'opening_hours', 'website', 'phone', 'email', 'season', 'note')
    and value <> 'null'::jsonb and value <> '""'::jsonb and value <> '"unknown"'::jsonb;
  if d = '{}'::jsonb then raise exception 'Formulář je prázdný'; end if;
  if d ? 'allows_motorhome' and d->>'allows_motorhome' not in ('yes','no','unknown') then raise exception 'Neplatná hodnota allows_motorhome'; end if;
  if d ? 'allows_caravan' and d->>'allows_caravan' not in ('yes','no','unknown') then raise exception 'Neplatná hodnota allows_caravan'; end if;
  if d ? 'water' and d->>'water' not in ('yes','no','customers_only','unknown') then raise exception 'Neplatná hodnota water'; end if;
  if d ? 'dump_station' and d->>'dump_station' not in ('yes','no','customers_only','unknown') then raise exception 'Neplatná hodnota dump_station'; end if;
  if d ? 'electricity' and d->>'electricity' not in ('yes','no','customers_only','unknown') then raise exception 'Neplatná hodnota electricity'; end if;
  if d ? 'laundry' and d->>'laundry' not in ('yes','no','customers_only','unknown') then raise exception 'Neplatná hodnota laundry'; end if;
  if d ? 'toilets' and d->>'toilets' not in ('yes','no','customers_only','unknown') then raise exception 'Neplatná hodnota toilets'; end if;
  if d ? 'showers' and d->>'showers' not in ('yes','no','customers_only','unknown') then raise exception 'Neplatná hodnota showers'; end if;
  if d ? 'wifi' and d->>'wifi' not in ('yes','no','customers_only','unknown') then raise exception 'Neplatná hodnota wifi'; end if;
  if d ? 'waste_bins' and d->>'waste_bins' not in ('yes','no','customers_only','unknown') then raise exception 'Neplatná hodnota waste_bins'; end if;
  if d ? 'shop' and d->>'shop' not in ('yes','no','customers_only','unknown') then raise exception 'Neplatná hodnota shop'; end if;
  if d ? 'pets' and d->>'pets' not in ('yes','no','customers_only','unknown') then raise exception 'Neplatná hodnota pets'; end if;
  if d ? 'fee' and d->>'fee' not in ('free','paid','conditional','unknown') then raise exception 'Neplatná hodnota fee'; end if;
  if d ? 'max_length_m' and ((d->>'max_length_m')::numeric < 2 or (d->>'max_length_m')::numeric > 30) then raise exception 'Hodnota max_length_m mimo rozsah'; end if;
  if d ? 'max_height_m' and ((d->>'max_height_m')::numeric < 1.5 or (d->>'max_height_m')::numeric > 6) then raise exception 'Hodnota max_height_m mimo rozsah'; end if;
  if d ? 'max_width_m' and ((d->>'max_width_m')::numeric < 1.5 or (d->>'max_width_m')::numeric > 4) then raise exception 'Hodnota max_width_m mimo rozsah'; end if;
  if d ? 'max_weight_t' and ((d->>'max_weight_t')::numeric < 1 or (d->>'max_weight_t')::numeric > 60) then raise exception 'Hodnota max_weight_t mimo rozsah'; end if;
  if length(d->>'price_note') > 200 then raise exception 'Text price_note je příliš dlouhý'; end if;
  if length(d->>'opening_hours') > 200 then raise exception 'Text opening_hours je příliš dlouhý'; end if;
  if length(d->>'website') > 400 then raise exception 'Text website je příliš dlouhý'; end if;
  if length(d->>'phone') > 400 then raise exception 'Text phone je příliš dlouhý'; end if;
  if length(d->>'email') > 400 then raise exception 'Text email je příliš dlouhý'; end if;
  if length(d->>'season') > 400 then raise exception 'Text season je příliš dlouhý'; end if;
  if length(d->>'note') > 400 then raise exception 'Text note je příliš dlouhý'; end if;

  insert into app.operator_submissions (spot_id, data, contact_name, contact_email, contact_role)
  values (p_spot_id, d, left(trim(p_contact->>'name'), 120), lower(trim(p_contact->>'email')), left(p_contact->>'role', 80))
  returning id, token into nid, tok;
  insert into moderation_queue (object_type, object_id, reason, priority)
  values ('spot', p_spot_id, format('Provozovatel doplnil údaje (#%s)', nid), 2);
  return jsonb_build_object('ok', true, 'id', nid, 'token', tok);
exception when invalid_text_representation or numeric_value_out_of_range then
  raise exception 'Neplatné číslo ve formuláři';
end $$;

-- Fotky k právě odeslanému formuláři (token z odpovědi api_operator_submit).
create or replace function api_operator_photos(p_submission_id bigint, p_token uuid, p_photos jsonb)
returns jsonb language plpgsql volatile security definer set search_path = public, extensions as $$
declare r app.operator_submissions; ph jsonb; n int := 0; has_storage boolean := to_regclass('storage.objects') is not null; ok boolean;
begin
  select * into r from app.operator_submissions where id = p_submission_id and token = p_token
    and status = 'pending' and created_at > now() - interval '2 hours';
  if not found then raise exception 'Formulář nenalezen nebo vypršel.'; end if;
  if jsonb_typeof(p_photos) <> 'array' or jsonb_array_length(p_photos) > 12 then raise exception 'Nejvýš 12 fotek.'; end if;
  if (select count(*) from app.spot_photos where submission_id = p_submission_id) + jsonb_array_length(p_photos) > 12 then
    raise exception 'Nejvýš 12 fotek.';
  end if;
  for ph in select * from jsonb_array_elements(p_photos) loop
    if ph->>'path' !~ ('^inbox/' || r.spot_id || '/[0-9a-f-]{36}\.(jpg|jpeg|png|webp)$') then
      raise exception 'Neplatná cesta k fotce.';
    end if;
    if has_storage then
      execute 'select exists (select 1 from storage.objects where bucket_id = ''spot-photos'' and name = $1)' into ok using ph->>'path';
      if not ok then raise exception 'Fotka nebyla nahrána.'; end if;
    end if;
    insert into app.spot_photos (spot_id, path, category, submission_id)
    values (r.spot_id, ph->>'path', coalesce(ph->>'category', 'other'), p_submission_id)
    on conflict (path) do nothing;
    n := n + 1;
  end loop;
  return jsonb_build_object('ok', true, 'photos', n);
end $$;
revoke all on function api_operator_photos(bigint, uuid, jsonb) from public;
grant execute on function api_operator_photos(bigint, uuid, jsonb) to anon, authenticated;

create or replace function operator_apply(p_id bigint, p_note text default null) returns jsonb
language plpgsql volatile security definer set search_path = public, extensions as $$
declare r app.operator_submissions; d jsonb;
begin
  select * into r from app.operator_submissions where id = p_id and status = 'pending' for update;
  if not found then raise exception 'Hlášení % neexistuje nebo už je vyřízené', p_id; end if;
  d := r.data;
  insert into app.spot_overlay (spot_id) values (r.spot_id) on conflict (spot_id) do nothing;
  update app.spot_overlay o set
    allows_motorhome = coalesce(nullif(d->>'allows_motorhome','unknown')::tri, o.allows_motorhome),
    allows_caravan = coalesce(nullif(d->>'allows_caravan','unknown')::tri, o.allows_caravan),
    water = coalesce(nullif(d->>'water','unknown')::svc, o.water),
    dump_station = coalesce(nullif(d->>'dump_station','unknown')::svc, o.dump_station),
    electricity = coalesce(nullif(d->>'electricity','unknown')::svc, o.electricity),
    laundry = coalesce(nullif(d->>'laundry','unknown')::svc, o.laundry),
    toilets = coalesce(nullif(d->>'toilets','unknown')::svc, o.toilets),
    showers = coalesce(nullif(d->>'showers','unknown')::svc, o.showers),
    wifi = coalesce(nullif(d->>'wifi','unknown')::svc, o.wifi),
    waste_bins = coalesce(nullif(d->>'waste_bins','unknown')::svc, o.waste_bins),
    shop = coalesce(nullif(d->>'shop','unknown')::svc, o.shop),
    pets = coalesce(nullif(d->>'pets','unknown')::svc, o.pets),
    fee = coalesce(nullif(d->>'fee','unknown')::fee_kind, o.fee),
    max_length_m = coalesce((d->>'max_length_m')::numeric, o.max_length_m),
    max_height_m = coalesce((d->>'max_height_m')::numeric, o.max_height_m),
    max_width_m = coalesce((d->>'max_width_m')::numeric, o.max_width_m),
    max_weight_t = coalesce((d->>'max_weight_t')::numeric, o.max_weight_t),
    price_note = coalesce(nullif(d->>'price_note',''), o.price_note),
    opening_hours = coalesce(nullif(d->>'opening_hours',''), o.opening_hours),
    updated_at = now()
  where o.spot_id = r.spot_id;
  insert into spot_sources (spot_id, source_kind, source_name, external_id, license)
  values (r.spot_id, 'editorial', 'Provozovatel', 'operator:' || p_id, 'poskytnuto provozovatelem')
  on conflict do nothing;
  update app.spot_photos set status = 'approved' where submission_id = p_id and status = 'pending';
  update app.operator_submissions set status = 'approved', reviewed_at = now(), review_note = p_note where id = p_id;
  update moderation_queue set status = 'done' where object_id = r.spot_id and reason = format('Provozovatel doplnil údaje (#%s)', p_id);
  return jsonb_build_object('ok', true, 'spot_id', r.spot_id);
end $$;
revoke all on function operator_apply(bigint, text) from public, anon, authenticated;

create or replace function spot_info(p_id uuid) returns jsonb
language sql stable security definer set search_path = public, extensions as $$
  with o as (
    select tags from osm.objects where spot_id = p_id and gone_at is null order by last_seen_at desc limit 1
  ), f as (
    select category, pitches, payload from official.objects where spot_id = p_id and gone_at is null
    order by last_seen_at desc limit 1
  ), a as (
    select website, phone from ai.objects where spot_id = p_id
  )
  select jsonb_strip_nulls(jsonb_build_object(
    'website', coalesce((select coalesce(tags->>'website', tags->>'contact:website', tags->>'url') from o), (select website from a)),
    'phone', coalesce((select coalesce(tags->>'phone', tags->>'contact:phone', tags->>'contact:mobile') from o), (select phone from a)),
    'email', (select coalesce(tags->>'email', tags->>'contact:email') from o),
    'description', (select left(tags->>'description', 400) from o),
    'operator', (select tags->>'operator' from o),
    'stars', (select tags->>'stars' from o),
    'capacity', (select tags->>'capacity' from o),
    'capacity_caravans', (select coalesce(tags->>'capacity:caravans', tags->>'capacity:motorhome') from o),
    'reservation', (select tags->>'reservation' from o),
    'power_supply', (select tags->>'power_supply' from o),
    'swimming_pool', (select tags->>'swimming_pool' from o),
    'playground', (select tags->>'playground' from o),
    'bbq', (select tags->>'bbq' from o),
    'restaurant', (select coalesce(tags->>'restaurant', tags->>'food') from o),
    'csu_category', (select category from f),
    'csu_pitches', (select pitches from f),
    'csu_beds', (select payload->>'pocluz' from f),
    'csu_season', (select payload->>'sezona' from f),
    'road_limits', (select nullif(spot_road_limits(s.geom), '[]'::jsonb) from spots s where s.id = p_id),
    'photos', (select jsonb_agg(jsonb_build_object('path', ph.path, 'category', ph.category) order by ph.category, ph.id)
               from app.spot_photos ph where ph.spot_id = p_id and ph.status = 'approved')
  ))
$$;

create or replace function photo_is_approved(p text) returns boolean
language sql stable security definer set search_path = public, extensions as $$
  select exists (select 1 from app.spot_photos where path = p and status = 'approved')
$$;
grant execute on function photo_is_approved(text) to anon, authenticated;

-- Úložiště (jen na Supabase; lokální testy schéma storage nemají).
do $do$
begin
  if to_regclass('storage.buckets') is null then return; end if;
  insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
  values ('spot-photos', 'spot-photos', false, 8388608, array['image/jpeg', 'image/png', 'image/webp'])
  on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit,
    allowed_mime_types = excluded.allowed_mime_types;
  if not exists (select 1 from pg_policies where schemaname = 'storage' and policyname = 'spot_photos_upload_inbox') then
    execute $p$create policy spot_photos_upload_inbox on storage.objects for insert to anon, authenticated
      with check (bucket_id = 'spot-photos' and (storage.foldername(name))[1] = 'inbox')$p$;
  end if;
  if not exists (select 1 from pg_policies where schemaname = 'storage' and policyname = 'spot_photos_read_approved') then
    execute $p$create policy spot_photos_read_approved on storage.objects for select to anon, authenticated
      using (bucket_id = 'spot-photos' and public.photo_is_approved(name))$p$;
  end if;
end $do$;
