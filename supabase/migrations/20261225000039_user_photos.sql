-- Fotky od přihlášených uživatelů (karavanistů) + hlídání importů v administraci. ROZHODNUTI.md bod 47.
set search_path = public, extensions;

alter table app.spot_photos add column if not exists user_id uuid references profiles(id);
alter table app.spot_photos add column if not exists caption text;

create or replace function api_add_photo(p_spot_id uuid, p_path text, p_category text, p_caption text default null)
returns jsonb language plpgsql volatile security definer set search_path = public, extensions as $$
declare u uuid := require_user(); has_storage boolean := to_regclass('storage.objects') is not null; ok boolean; nid bigint;
begin
  perform require_published_spot(p_spot_id);
  if p_category not in ('showers', 'toilets', 'dump_station', 'pitch', 'access', 'reception', 'other') then
    raise exception 'Neznámá kategorie fotky.' using errcode = '22023';
  end if;
  if p_path !~ ('^inbox/' || p_spot_id || '/[0-9a-f-]{36}\.(jpg|jpeg|png|webp)$') then
    raise exception 'Neplatná cesta k fotce.' using errcode = '22023';
  end if;
  if (select count(*) from app.spot_photos where user_id = u and created_at > now() - interval '1 day') >= 30 then
    raise exception 'Dnes jste nahráli hodně fotek. Zkuste to zítra.' using errcode = '54000';
  end if;
  if has_storage then
    execute 'select exists (select 1 from storage.objects where bucket_id = ''spot-photos'' and name = $1)' into ok using p_path;
    if not ok then raise exception 'Fotka nebyla nahrána.'; end if;
  end if;
  insert into app.spot_photos (spot_id, path, category, user_id, caption)
  values (p_spot_id, p_path, p_category, u, nullif(left(btrim(coalesce(p_caption, '')), 200), ''))
  returning id into nid;
  return jsonb_build_object('ok', true, 'id', nid);
end $$;
revoke all on function api_add_photo(uuid, text, text, text) from public, anon;
grant execute on function api_add_photo(uuid, text, text, text) to authenticated;

create or replace function api_admin_photos() returns jsonb
language plpgsql stable security definer set search_path = public, extensions as $$
begin
  perform require_admin();
  return coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'path', p.path, 'category', p.category, 'caption', p.caption,
      'spot_id', p.spot_id, 'spot_name', e.name, 'author', coalesce(pr.display_name, 'uživatel'), 'created_at', p.created_at)
      order by p.created_at)
    from app.spot_photos p join spot_effective e on e.id = p.spot_id left join profiles pr on pr.id = p.user_id
    where p.status = 'pending' and p.submission_id is null), '[]'::jsonb);
end $$;
revoke all on function api_admin_photos() from public, anon;
grant execute on function api_admin_photos() to authenticated;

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
      'ai_legality', (select count(*) from moderation_queue where status = 'open' and reason like 'AI návrh legality%'),
      'photos', (select count(*) from app.spot_photos where status = 'pending' and submission_id is null)),
    'operator_approved', (select count(*) from app.operator_submissions where status = 'approved'),
    'ai_filled_spots', (select count(*) from ai.objects),
    'imports', (select coalesce(jsonb_agg(jsonb_build_object('job', job, 'last_ok', last_ok, 'last_try', last_try, 'error', last_error)
                 order by job), '[]') from app.import_state),
    'photos_pending', (select count(*) from app.spot_photos where status = 'pending' and submission_id is null)
  );
end $$;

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
  elsif p_kind = 'photo' then
    update app.spot_photos set status = case when p_approve then 'approved' else 'rejected' end::moderation_status
    where id = p_id::bigint and status = 'pending';
  elsif p_kind = 'report' then
    update app.reports set status = case when p_approve then 'resolved' else 'dismissed' end where id = p_id::uuid;
  else
    raise exception 'Neznámý druh.' using errcode = '22023';
  end if;
  insert into audit_log (actor, action, object_type, new_value)
  values (auth.uid(), case when p_approve then 'approve' else 'reject' end, p_kind, jsonb_build_object('id', p_id, 'note', p_note));
  return jsonb_build_object('ok', true);
end $$;
