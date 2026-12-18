-- Administrace (role admin): schvalování příspěvků, klíč OpenAI ve Vaultu, nastavení AI.
-- Plus „Otevřeno celoročně“ od provozovatele. ROZHODNUTI.md body 33–34.
set search_path = public, extensions;

-- ------------------------------------------------------------ celoročně od provozovatele
alter table app.spot_overlay add column if not exists year_round tri not null default 'unknown';

create or replace function spot_year_round(p_id uuid, p_hours text) returns boolean
language sql stable security definer set search_path = public, extensions as $$
  select case (select year_round from app.spot_overlay where spot_id = p_id)
    when 'yes' then true
    when 'no' then false
    else coalesce(p_hours = '24/7', false)
      or exists (select 1 from official.objects o where o.spot_id = p_id and o.gone_at is null
                 and o.payload->>'sezona' = 'Celoroční provoz')
  end
$$;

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
  where key in ('allows_motorhome', 'allows_caravan', 'water', 'dump_station', 'electricity', 'laundry', 'toilets', 'showers', 'wifi', 'waste_bins', 'shop', 'pets', 'fee', 'max_length_m', 'max_height_m', 'max_width_m', 'max_weight_t', 'price_note', 'opening_hours', 'website', 'phone', 'email', 'season', 'note', 'year_round')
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
  if d ? 'year_round' and d->>'year_round' not in ('yes','no','unknown') then raise exception 'Neplatná hodnota year_round'; end if;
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
    year_round = coalesce(nullif(d->>'year_round','unknown')::tri, o.year_round),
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
    'year_round', (select case when ov.year_round <> 'unknown' then ov.year_round::text end from app.spot_overlay ov where ov.spot_id = p_id),
    'photos', (select jsonb_agg(jsonb_build_object('path', ph.path, 'category', ph.category) order by ph.category, ph.id)
               from app.spot_photos ph where ph.spot_id = p_id and ph.status = 'approved')
  ))
$$;

-- ------------------------------------------------------------ role admin
create or replace function is_admin() returns boolean
language sql stable security definer set search_path = public, extensions as $$
  select exists (select 1 from profiles where id = auth.uid() and role = 'admin' and status = 'active')
$$;
grant execute on function is_admin() to anon, authenticated;

create or replace function require_admin() returns uuid
language plpgsql stable security definer set search_path = public, extensions as $$
begin
  if not is_admin() then raise exception 'Jen pro správce.' using errcode = '42501'; end if;
  return auth.uid();
end $$;
revoke all on function require_admin() from public, anon, authenticated;

-- přehled všeho, co čeká na rozhodnutí
create or replace function api_admin_overview() returns jsonb
language plpgsql stable security definer set search_path = public, extensions as $$
declare has_vault boolean := to_regclass('vault.secrets') is not null; key_hint text;
begin
  perform require_admin();
  if has_vault then
    execute $q$select '…' || right(decrypted_secret, 4) from vault.decrypted_secrets where name = 'openai_api_key'$q$ into key_hint;
  end if;
  return jsonb_build_object(
    'operator', coalesce((select jsonb_agg(jsonb_build_object(
        'id', o.id, 'spot_id', o.spot_id, 'spot_name', e.name, 'spot_kind', e.spot_kind, 'data', o.data,
        'contact_name', o.contact_name, 'contact_email', o.contact_email, 'contact_role', o.contact_role,
        'created_at', o.created_at,
        'photos', (select jsonb_agg(jsonb_build_object('path', ph.path, 'category', ph.category))
                   from app.spot_photos ph where ph.submission_id = o.id)) order by o.created_at)
      from app.operator_submissions o join spot_effective e on e.id = o.spot_id where o.status = 'pending'), '[]'),
    'proposals', coalesce((select jsonb_agg(jsonb_build_object(
        'spot_id', p.spot_id, 'name', e.name, 'spot_kind', e.spot_kind, 'lat', st_y(e.geom::geometry), 'lon', st_x(e.geom::geometry),
        'note', p.note, 'overnight', p.overnight, 'author', coalesce(pr.display_name, 'uživatel'), 'created_at', p.created_at,
        'water', e.water, 'dump_station', e.dump_station, 'electricity', e.electricity, 'toilets', e.toilets,
        'showers', e.showers, 'fee', e.fee) order by p.created_at)
      from app.spot_proposals p join spot_effective e on e.id = p.spot_id left join profiles pr on pr.id = p.user_id
      where p.status = 'pending'), '[]'),
    'reports', coalesce((select jsonb_agg(jsonb_build_object(
        'id', r.id, 'spot_id', r.spot_id, 'spot_name', e.name, 'type', r.type, 'body', r.body,
        'contact', r.reporter_contact, 'created_at', r.created_at) order by r.created_at)
      from app.reports r left join spot_effective e on e.id = r.spot_id where r.status in ('open', 'in_progress')), '[]'),
    'ai', (select jsonb_build_object('enabled', s.enabled, 'daily_limit', s.daily_limit, 'model', s.model,
        'key_set', key_hint is not null, 'key_hint', key_hint,
        'runs_7d', (select coalesce(jsonb_object_agg(status, n), '{}') from (
            select status, count(*) n from ai.runs where started_at > now() - interval '7 days' group by status) x),
        'last_run', (select max(started_at) from ai.runs))
      from ai.settings s)
  );
end $$;

-- rozhodnutí: kind = operator | proposal | report
create or replace function api_admin_decide(p_kind text, p_id text, p_approve boolean, p_note text default null)
returns jsonb language plpgsql volatile security definer set search_path = public, extensions as $$
begin
  perform require_admin();
  if p_kind = 'operator' then
    if p_approve then perform operator_apply(p_id::bigint, p_note);
    else
      update app.operator_submissions set status = 'rejected', reviewed_at = now(), review_note = p_note
        where id = p_id::bigint and status = 'pending';
      update app.spot_photos set status = 'rejected' where submission_id = p_id::bigint;
      update moderation_queue set status = 'done' where reason = format('Provozovatel doplnil údaje (#%s)', p_id);
    end if;
  elsif p_kind = 'proposal' then
    if p_approve then perform spot_publish(p_id::uuid);
    else
      update app.spot_proposals set status = 'rejected', reviewed_at = now() where spot_id = p_id::uuid and status = 'pending';
      update spots set status = 'rejected', updated_at = now() where id = p_id::uuid and status = 'in_review';
      update moderation_queue set status = 'done' where object_id = p_id::uuid and reason = 'Návrh nového místa od uživatele';
    end if;
  elsif p_kind = 'report' then
    update app.reports set status = case when p_approve then 'resolved' else 'dismissed' end where id = p_id::uuid;
  else
    raise exception 'Neznámý druh.' using errcode = '22023';
  end if;
  insert into audit_log (actor, action, object_type, new_value)
  values (auth.uid(), case when p_approve then 'approve' else 'reject' end, p_kind, jsonb_build_object('id', p_id, 'note', p_note));
  return jsonb_build_object('ok', true);
end $$;

-- klíč OpenAI: uloží se šifrovaně do Vaultu; zpět se nikdy nevrací (jen poslední 4 znaky)
create or replace function api_admin_set_openai_key(p_key text) returns jsonb
language plpgsql volatile security definer set search_path = public, extensions as $$
declare k text := btrim(p_key); sid uuid;
begin
  perform require_admin();
  if k !~ '^sk-[A-Za-z0-9_-]{20,}$' or length(k) > 300 then
    raise exception 'Tohle nevypadá jako API klíč OpenAI (začíná „sk-“).' using errcode = '22023';
  end if;
  if to_regclass('vault.secrets') is null then raise exception 'Vault není k dispozici.'; end if;
  execute $q$select id from vault.secrets where name = 'openai_api_key'$q$ into sid;
  if sid is null then
    execute $q$select vault.create_secret($1, 'openai_api_key', 'OpenAI API klíč pro dohledávání míst (zadán v administraci)')$q$ using k;
  else
    execute $q$select vault.update_secret($1, $2)$q$ using sid, k;
  end if;
  insert into audit_log (actor, action, object_type, new_value)
  values (auth.uid(), 'set_openai_key', 'ai', jsonb_build_object('hint', '…' || right(k, 4)));
  return jsonb_build_object('ok', true, 'key_hint', '…' || right(k, 4));
end $$;

create or replace function api_admin_ai_settings(p_enabled boolean, p_daily_limit int) returns jsonb
language plpgsql volatile security definer set search_path = public, extensions as $$
begin
  perform require_admin();
  if p_daily_limit < 0 or p_daily_limit > 200 then raise exception 'Denní limit 0–200.' using errcode = '22023'; end if;
  update ai.settings set enabled = p_enabled, daily_limit = p_daily_limit;
  return jsonb_build_object('ok', true);
end $$;

-- klíč pro Edge Function (jen service_role)
create or replace function ai_openai_key() returns text
language plpgsql stable security definer set search_path = public, extensions as $$
declare k text;
begin
  if to_regclass('vault.secrets') is null then return null; end if;
  execute $q$select decrypted_secret from vault.decrypted_secrets where name = 'openai_api_key'$q$ into k;
  return k;
end $$;
revoke all on function ai_openai_key() from public, anon, authenticated;
grant execute on function ai_openai_key() to service_role;

revoke all on function api_admin_overview(), api_admin_decide(text, text, boolean, text),
  api_admin_set_openai_key(text), api_admin_ai_settings(boolean, int) from public, anon;
grant execute on function api_admin_overview(), api_admin_decide(text, text, boolean, text),
  api_admin_set_openai_key(text), api_admin_ai_settings(boolean, int) to authenticated;

-- správce vidí i neschválené fotky (náhled před schválením)
do $do$
begin
  if to_regclass('storage.objects') is null then return; end if;
  if not exists (select 1 from pg_policies where schemaname = 'storage' and policyname = 'spot_photos_read_admin') then
    execute $p$create policy spot_photos_read_admin on storage.objects for select to authenticated
      using (bucket_id = 'spot-photos' and public.is_admin())$p$;
  end if;
end $do$;
