-- Administrace II: přehled, ChatGPT (spustit teď, výsledky, návrhy legality), úprava míst, uživatelé.
-- Všechno jen pro roli admin (require_admin), každá změna do audit_log. ROZHODNUTI.md bod 36.
set search_path = public, extensions;

-- ------------------------------------------------------------ přehled
create or replace function api_admin_stats() returns jsonb
language plpgsql stable security definer set search_path = public, extensions as $$
begin
  perform require_admin();
  return jsonb_build_object(
    'spots_published', (select count(*) from spots where status = 'published' and not is_demo),
    'spots_by_kind', (select jsonb_object_agg(spot_kind, n) from (
        select spot_kind, count(*) n from spots where status = 'published' and not is_demo group by 1) x),
    'legality_known', (select count(*) from spot_effective where status = 'published' and legality_display <> 'unknown'),
    'motorhome_unknown', (select count(*) from spot_effective where status = 'published' and allows_motorhome = 'unknown'),
    'users', (select count(*) from profiles where status = 'active'),
    'users_7d', (select count(*) from profiles where created_at > now() - interval '7 days'),
    'favorites', (select count(*) from app.favorites),
    'reviews', (select count(*) from app.reviews where deleted_at is null),
    'verifications_30d', (select count(*) from app.verifications where created_at > now() - interval '30 days'),
    'occupancy_7d', (select count(*) from app.occupancy_reports where created_at > now() - interval '7 days'),
    'pending', jsonb_build_object(
      'operator', (select count(*) from app.operator_submissions where status = 'pending'),
      'proposals', (select count(*) from app.spot_proposals where status = 'pending'),
      'reports', (select count(*) from app.reports where status in ('open', 'in_progress')),
      'ai_legality', (select count(*) from moderation_queue where status = 'open' and reason like 'AI návrh legality%')),
    'operator_approved', (select count(*) from app.operator_submissions where status = 'approved'),
    'ai_filled_spots', (select count(*) from ai.objects)
  );
end $$;

-- ------------------------------------------------------------ ChatGPT
-- Spustí dohledávání hned (1–3 místa) stejným voláním jako noční cron.
create or replace function api_admin_ai_run_now(p_n int default 1) returns jsonb
language plpgsql volatile security definer set search_path = public, extensions as $$
declare cmd text;
begin
  perform require_admin();
  if p_n < 1 or p_n > 3 then raise exception 'Najednou 1 až 3 místa.' using errcode = '22023'; end if;
  if to_regclass('cron.job') is null then raise exception 'Plánovač není k dispozici.'; end if;
  execute $q$select command from cron.job where jobname = 'ai-research'$q$ into cmd;
  if cmd is null then raise exception 'Úloha ai-research nenalezena.'; end if;
  execute replace(cmd, 'ai-research?n=2', 'ai-research?n=' || p_n);
  insert into audit_log (actor, action, object_type, new_value) values (auth.uid(), 'ai_run_now', 'ai', jsonb_build_object('n', p_n));
  return jsonb_build_object('ok', true);
end $$;

create or replace function api_admin_ai_runs(p_limit int default 30) returns jsonb
language plpgsql stable security definer set search_path = public, extensions as $$
begin
  perform require_admin();
  return coalesce((select jsonb_agg(x order by x.started_at desc) from (
    select r.id, r.spot_id, e.name as spot_name, r.status, r.started_at, r.finished_at, r.applied, r.error,
           r.result->>'website' as website,
           (select count(*) from jsonb_each(coalesce(r.result->'facts', '{}')) f where f.value->>'value' is not null) as facts_found,
           r.usage->>'web_searches' as web_searches
    from ai.runs r left join spot_effective e on e.id = r.spot_id
    order by r.started_at desc limit least(greatest(p_limit, 1), 100)) x), '[]'::jsonb);
end $$;

-- návrhy legality od AI (z ai_save_result do moderation_queue)
create or replace function api_admin_ai_legality() returns jsonb
language plpgsql stable security definer set search_path = public, extensions as $$
begin
  perform require_admin();
  return coalesce((select jsonb_agg(jsonb_build_object(
      'queue_id', q.id, 'spot_id', q.object_id, 'spot_name', e.name, 'spot_kind', e.spot_kind,
      'current', e.legality_display, 'suggested', r.result->'legality'->>'value',
      'confidence', r.result->'legality'->>'confidence', 'source_url', r.result->'legality'->>'source_url',
      'created_at', q.created_at) order by q.created_at)
    from moderation_queue q
    join spot_effective e on e.id = q.object_id
    left join lateral (select result from ai.runs where spot_id = q.object_id and result ? 'legality'
                       order by started_at desc limit 1) r on true
    where q.status = 'open' and q.reason like 'AI návrh legality%'), '[]'::jsonb);
end $$;

create or replace function api_admin_ai_legality_decide(p_queue_id bigint, p_approve boolean) returns jsonb
language plpgsql volatile security definer set search_path = public, extensions as $$
declare q moderation_queue; r jsonb;
begin
  perform require_admin();
  select * into q from moderation_queue where id = p_queue_id and status = 'open' for update;
  if not found then raise exception 'Návrh už je vyřízený.'; end if;
  if p_approve then
    select result->'legality' into r from ai.runs where spot_id = q.object_id and result ? 'legality'
      order by started_at desc limit 1;
    if r->>'value' not in ('overnight_allowed', 'day_only', 'forbidden') then raise exception 'Návrh nemá platnou hodnotu.'; end if;
    update app.spot_legality set is_current = false where spot_id = q.object_id and is_current;
    insert into app.spot_legality (spot_id, status, basis, note)
    values (q.object_id, (r->>'value')::legality, 'editorial',
            'Podle webu ' || coalesce(r->>'source_url', '?') || ' (dohledala AI, schválil správce). Neověřeno na místě.');
  end if;
  update moderation_queue set status = 'done' where id = p_queue_id;
  insert into audit_log (actor, action, object_type, object_id, new_value)
  values (auth.uid(), case when p_approve then 'approve' else 'reject' end, 'ai_legality', q.object_id, r);
  return jsonb_build_object('ok', true);
end $$;

-- ------------------------------------------------------------ úprava míst (redakční vrstva)
create or replace function api_admin_spot_get(p_id uuid) returns jsonb
language plpgsql stable security definer set search_path = public, extensions as $$
begin
  perform require_admin();
  return (select jsonb_build_object(
    'id', s.id, 'status', s.status, 'spot_kind', s.spot_kind, 'name', e.name,
    'lat', st_y(s.geom::geometry), 'lon', st_x(s.geom::geometry),
    'effective', to_jsonb(e) - 'geom',
    'overlay', (select to_jsonb(o) from app.spot_overlay o where o.spot_id = s.id),
    'legality', (select jsonb_build_object('status', l.status, 'basis', l.basis, 'note', l.note, 'verified_at', l.verified_at)
                 from app.spot_legality l where l.spot_id = s.id and l.is_current))
    from spots s join spot_effective e on e.id = s.id where s.id = p_id);
end $$;

-- p_overlay: jen vyplněná pole se přepíšou; hodnota null nebo "" pole v redakční vrstvě vyčistí.
create or replace function api_admin_spot_save(p_id uuid, p_overlay jsonb default '{}', p_legality jsonb default null,
                                               p_status text default null, p_kind text default null)
returns jsonb language plpgsql volatile security definer set search_path = public, extensions as $$
declare d jsonb := coalesce(p_overlay, '{}'); k text; v text;
  tri_f text[] := array['allows_motorhome', 'allows_caravan', 'year_round'];
  svc_f text[] := array['water', 'dump_station', 'electricity', 'laundry', 'toilets', 'showers', 'wifi', 'waste_bins', 'shop', 'pets'];
  num_f text[] := array['max_length_m', 'max_height_m', 'max_width_m', 'max_weight_t', 'maxstay_hours'];
  txt_f text[] := array['name', 'price_note', 'opening_hours'];
begin
  perform require_admin();
  if not exists (select 1 from spots where id = p_id) then raise exception 'Místo nenalezeno.'; end if;
  insert into app.spot_overlay (spot_id) values (p_id) on conflict (spot_id) do nothing;
  for k, v in select key, value #>> '{}' from jsonb_each(d) loop
    if k = any(tri_f) then
      execute format('update app.spot_overlay set %I = $1::tri where spot_id = $2', k) using coalesce(nullif(v, ''), 'unknown'), p_id;
    elsif k = any(svc_f) then
      execute format('update app.spot_overlay set %I = $1::svc where spot_id = $2', k) using coalesce(nullif(v, ''), 'unknown'), p_id;
    elsif k = 'fee' then
      update app.spot_overlay set fee = coalesce(nullif(v, ''), 'unknown')::fee_kind where spot_id = p_id;
    elsif k = any(num_f) then
      execute format('update app.spot_overlay set %I = $1 where spot_id = $2', k)
        using case when nullif(v, '') is null then null else replace(v, ',', '.')::numeric end, p_id;
    elsif k = any(txt_f) then
      if length(v) > 200 then raise exception 'Text % je moc dlouhý.', k; end if;
      execute format('update app.spot_overlay set %I = $1 where spot_id = $2', k) using nullif(btrim(v), ''), p_id;
    else
      raise exception 'Neznámé pole %', k using errcode = '22023';
    end if;
  end loop;
  update app.spot_overlay set set_by = auth.uid(), updated_at = now() where spot_id = p_id;

  if p_legality is not null then
    if p_legality->>'status' not in ('overnight_allowed', 'day_only', 'forbidden', 'unknown') then
      raise exception 'Neplatná legalita.' using errcode = '22023';
    end if;
    update app.spot_legality set is_current = false where spot_id = p_id and is_current;
    insert into app.spot_legality (spot_id, status, basis, note, verified_at, verified_by)
    values (p_id, (p_legality->>'status')::legality, 'editorial', nullif(btrim(p_legality->>'note'), ''),
            case when (p_legality->>'verified')::boolean then now() end,
            case when (p_legality->>'verified')::boolean then auth.uid() end);
  end if;
  if p_status is not null then
    if p_status not in ('published', 'archived') then raise exception 'Stav jen published / archived.' using errcode = '22023'; end if;
    update spots set status = p_status::spot_status, updated_at = now(),
      published_at = case when p_status = 'published' then coalesce(published_at, now()) else published_at end
    where id = p_id;
  end if;
  if p_kind is not null then
    update spots set spot_kind = p_kind::spot_kind, updated_at = now() where id = p_id;
  end if;
  insert into audit_log (actor, action, object_type, object_id, new_value)
  values (auth.uid(), 'edit_spot', 'spot', p_id,
          jsonb_build_object('overlay', d, 'legality', p_legality, 'status', p_status, 'kind', p_kind));
  return jsonb_build_object('ok', true);
exception when invalid_text_representation then
  raise exception 'Neplatná hodnota ve formuláři.' using errcode = '22023';
end $$;

-- hledání pro správce (i skrytá a čekající místa)
create or replace function api_admin_find_spots(p_q text) returns jsonb
language plpgsql stable security definer set search_path = public, extensions as $$
begin
  perform require_admin();
  if length(btrim(coalesce(p_q, ''))) < 2 then return '[]'::jsonb; end if;
  return coalesce((select jsonb_agg(x) from (
    select s.id, ef.name, s.spot_kind, s.status
    from spots s join spot_effective ef on ef.id = s.id
    where s.redirect_to is null and not s.is_demo
      and (unaccent(lower(coalesce(ef.name, ''))) like '%' || unaccent(lower(btrim(p_q))) || '%'
           or s.id::text = btrim(p_q))
    order by (s.status = 'published') desc, ef.name limit 30) x), '[]'::jsonb);
end $$;

-- ------------------------------------------------------------ uživatelé
create or replace function api_admin_users() returns jsonb
language plpgsql stable security definer set search_path = public, extensions as $$
begin
  perform require_admin();
  return coalesce((select jsonb_agg(x order by x.created_at desc) from (
    select p.id, u.email, p.display_name, p.role, p.status, p.created_at, to_jsonb(u)->>'last_sign_in_at' as last_sign_in_at,
      (select count(*) from app.reviews r where r.user_id = p.id and r.deleted_at is null) reviews,
      (select count(*) from app.verifications v where v.user_id = p.id) verifications,
      (select count(*) from app.spot_proposals sp where sp.user_id = p.id) proposals,
      (select count(*) from app.favorites f where f.user_id = p.id) favorites
    from profiles p left join auth.users u on u.id = p.id
    order by p.created_at desc limit 500) x), '[]'::jsonb);
end $$;

create or replace function api_admin_user_set(p_id uuid, p_role text, p_status text) returns jsonb
language plpgsql volatile security definer set search_path = public, extensions as $$
declare me uuid := require_admin();
begin
  if p_role not in ('user', 'moderator', 'admin') or p_status not in ('active', 'suspended') then
    raise exception 'Neplatná role nebo stav.' using errcode = '22023';
  end if;
  if p_id = me and (p_role <> 'admin' or p_status <> 'active') then
    raise exception 'Sám sobě práva správce neodeberete.' using errcode = '22023';
  end if;
  update profiles set role = p_role::user_role, status = p_status::user_status, updated_at = now() where id = p_id;
  insert into audit_log (actor, action, object_type, object_id, new_value)
  values (me, 'set_user', 'profile', p_id, jsonb_build_object('role', p_role, 'status', p_status));
  return jsonb_build_object('ok', true);
end $$;

revoke all on function api_admin_stats(), api_admin_ai_run_now(int), api_admin_ai_runs(int), api_admin_ai_legality(),
  api_admin_ai_legality_decide(bigint, boolean), api_admin_spot_get(uuid), api_admin_spot_save(uuid, jsonb, jsonb, text, text),
  api_admin_find_spots(text), api_admin_users(), api_admin_user_set(uuid, text, text) from public, anon;
grant execute on function api_admin_stats(), api_admin_ai_run_now(int), api_admin_ai_runs(int), api_admin_ai_legality(),
  api_admin_ai_legality_decide(bigint, boolean), api_admin_spot_get(uuid), api_admin_spot_save(uuid, jsonb, jsonb, text, text),
  api_admin_find_spots(text), api_admin_users(), api_admin_user_set(uuid, text, text) to authenticated;
