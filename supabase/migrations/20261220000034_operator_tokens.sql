-- Osobní odkazy pro provozovatele (tajný klíč na místo) vs. veřejné návrhy úprav. ROZHODNUTI.md bod 43.
-- Odkaz s klíčem dostane jen kemp e-mailem → údaje „ověřeno provozovatelem“. Bez klíče = návrh úpravy od kohokoli.
-- Obojí jde přes moderaci; ověřené se v administraci odliší.
set search_path = public, extensions;

create table if not exists app.operator_tokens (
  spot_id    uuid primary key references spots(id),
  token      uuid not null unique default gen_random_uuid(),
  created_at timestamptz not null default now(),
  revoked_at timestamptz
);
alter table app.operator_tokens enable row level security;
revoke all on app.operator_tokens from anon, authenticated;

alter table app.operator_submissions add column if not exists verified boolean not null default false;

create or replace function operator_token_ok(p_spot_id uuid, p_token uuid) returns boolean
language sql stable security definer set search_path = public, extensions as $$
  select p_token is not null and exists (select 1 from app.operator_tokens
    where spot_id = p_spot_id and token = p_token and revoked_at is null)
$$;
revoke all on function operator_token_ok(uuid, uuid) from public, anon, authenticated;

-- formulář se zeptá, v jakém režimu je (bez prozrazení čehokoli dalšího)
create or replace function api_operator_mode(p_spot_id uuid, p_token uuid default null) returns jsonb
language sql stable security definer set search_path = public, extensions as $$
  select jsonb_build_object('verified', operator_token_ok(p_spot_id, p_token))
$$;
revoke all on function api_operator_mode(uuid, uuid) from public;
grant execute on function api_operator_mode(uuid, uuid) to anon, authenticated;

-- klíče pro místa (správce / service_role); vrací odkazové údaje pro rozesílku
create or replace function app.ensure_operator_tokens(p_spot_ids uuid[]) returns table (spot_id uuid, token uuid)
language sql volatile security definer set search_path = public, extensions as $$
  insert into app.operator_tokens (spot_id) select unnest(p_spot_ids) on conflict (spot_id) do nothing;
  select t.spot_id, t.token from app.operator_tokens t where t.spot_id = any(p_spot_ids) and t.revoked_at is null;
$$;
revoke all on function app.ensure_operator_tokens(uuid[]) from public, anon, authenticated;

-- odeslání formuláře s volitelným klíčem
drop function if exists api_operator_submit(uuid, jsonb, jsonb, text);
create or replace function api_operator_submit(p_spot_id uuid, p_data jsonb, p_contact jsonb, p_hp text default null,
                                               p_token uuid default null)
returns jsonb language plpgsql volatile security definer set search_path = public, extensions as $$
declare d jsonb; k text; nid bigint; tok uuid; ver boolean := operator_token_ok(p_spot_id, p_token);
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

  insert into app.operator_submissions (spot_id, data, contact_name, contact_email, contact_role, verified)
  values (p_spot_id, d, left(trim(p_contact->>'name'), 120), lower(trim(p_contact->>'email')), left(p_contact->>'role', 80), ver)
  returning id, token into nid, tok;
  insert into moderation_queue (object_type, object_id, reason, priority)
  values ('spot', p_spot_id, format('Provozovatel doplnil údaje (#%s)', nid), case when ver then 1 else 3 end);
  return jsonb_build_object('ok', true, 'id', nid, 'token', tok, 'verified', ver);
exception when invalid_text_representation or numeric_value_out_of_range then
  raise exception 'Neplatné číslo ve formuláři';
end $$;
revoke all on function api_operator_submit(uuid, jsonb, jsonb, text, uuid) from public;
grant execute on function api_operator_submit(uuid, jsonb, jsonb, text, uuid) to anon, authenticated;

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
  values (r.spot_id, 'editorial', case when r.verified then 'Provozovatel (ověřený odkaz)' else 'Návrh úpravy od uživatele' end,
          'operator:' || p_id, case when r.verified then 'poskytnuto provozovatelem' else 'příspěvek uživatele' end)
  on conflict do nothing;
  update app.spot_photos set status = 'approved' where submission_id = p_id and status = 'pending';
  update app.operator_submissions set status = 'approved', reviewed_at = now(), review_note = p_note where id = p_id;
  update moderation_queue set status = 'done' where object_id = r.spot_id and reason = format('Provozovatel doplnil údaje (#%s)', p_id);
  return jsonb_build_object('ok', true, 'spot_id', r.spot_id);
end $$;
revoke all on function operator_apply(bigint, text) from public, anon, authenticated;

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
        'verified', o.verified, 'contact_name', o.contact_name, 'contact_email', o.contact_email, 'contact_role', o.contact_role,
        'created_at', o.created_at,
        'photos', (select jsonb_agg(jsonb_build_object('path', ph.path, 'category', ph.category))
                   from app.spot_photos ph where ph.submission_id = o.id)) order by o.verified desc, o.created_at)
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
