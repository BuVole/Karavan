-- Fáze 1: zápisy přihlášených uživatelů (zadání 8.4, 9).
-- Vše jde přes funkce api_* (security definer); tabulky zůstávají pro anon/authenticated zamčené.
-- Limity proti zneužití jsou přímo ve funkcích. Moderace je následná (moderation_queue).
set search_path = public, extensions;

-- Přihlášený a aktivní uživatel, jinak chyba. Profil dozaloží, kdyby trigger chyběl.
create or replace function require_user() returns uuid
language plpgsql volatile security definer set search_path = public, extensions as $$
declare u uuid := auth.uid();
begin
  if u is null then
    raise exception 'Pro tuto akci se přihlaste.' using errcode = '28000';
  end if;
  insert into profiles (id) values (u) on conflict (id) do nothing;
  if exists (select 1 from profiles where id = u and status <> 'active') then
    raise exception 'Účet není aktivní.' using errcode = '28000';
  end if;
  return u;
end $$;

create or replace function require_published_spot(p_spot_id uuid) returns spots
language plpgsql stable security definer set search_path = public, extensions as $$
declare s spots;
begin
  select * into s from spots where id = p_spot_id and status = 'published';
  if not found then raise exception 'Místo nenalezeno.' using errcode = 'P0002'; end if;
  return s;
end $$;

create or replace function check_text(v text, max_len int, what text) returns text
language plpgsql immutable set search_path = public, extensions as $$
begin
  v := nullif(btrim(v), '');
  if v is not null and char_length(v) > max_len then
    raise exception '% je moc dlouhý (max % znaků).', what, max_len using errcode = '22023';
  end if;
  return v;
end $$;

-- ------------------------------------------------------------ obsazenost („je plno“, 2 klepnutí)
create or replace function api_report_occupancy(p_spot_id uuid, p_state text) returns jsonb
language plpgsql volatile security definer set search_path = public, extensions as $$
declare
  u uuid := require_user();
  s spots := require_published_spot(p_spot_id);
  ttl interval := case when s.spot_kind in ('campsite', 'caravan_site') then interval '12 hours' else interval '24 hours' end;
  existing uuid;
begin
  if p_state not in ('full', 'some_free', 'empty', 'unknown_pass_by') then
    raise exception 'Neznámý stav obsazenosti.' using errcode = '22023';
  end if;
  -- během 30 minut jde hlášení jen opravit, ne přidat další (proti spamu)
  select id into existing from app.occupancy_reports
  where spot_id = p_spot_id and user_id = u and created_at > now() - interval '30 minutes'
  order by created_at desc limit 1;
  if existing is not null then
    update app.occupancy_reports set state = p_state::occupancy, expires_at = now() + ttl where id = existing;
  else
    if (select count(*) from app.occupancy_reports where user_id = u and created_at > now() - interval '1 day') >= 30 then
      raise exception 'Dnes už jste poslali hodně hlášení. Zkuste to zítra.' using errcode = '54000';
    end if;
    insert into app.occupancy_reports (spot_id, user_id, state, expires_at)
    values (p_spot_id, u, p_state::occupancy, now() + ttl);
  end if;
  return jsonb_build_object('ok', true, 'expires_in_hours', extract(epoch from ttl) / 3600);
end $$;

-- ------------------------------------------------------------ „byl/a jsem tu“ (ověření návštěvou)
create or replace function api_add_verification(
  p_spot_id uuid, p_outcome text, p_visited_on date default current_date, p_comment text default null
) returns jsonb
language plpgsql volatile security definer set search_path = public, extensions as $$
declare
  u uuid := require_user();
  s spots := require_published_spot(p_spot_id);
  c text := check_text(p_comment, 1000, 'Komentář');
  negative boolean := p_outcome in ('now_forbidden', 'closed', 'services_broken');
  st moderation_status;
  vid uuid;
begin
  if p_outcome not in ('confirmed_overnight', 'confirmed_day_only', 'now_forbidden', 'closed',
                       'ok_services', 'services_broken', 'other') then
    raise exception 'Neznámý výsledek návštěvy.' using errcode = '22023';
  end if;
  if p_visited_on is null or p_visited_on > current_date or p_visited_on < current_date - 365 then
    raise exception 'Datum návštěvy musí být v posledním roce.' using errcode = '22023';
  end if;
  if (select count(*) from app.verifications where user_id = u and created_at > now() - interval '1 day') >= 20 then
    raise exception 'Dnes už jste poslali hodně ověření. Zkuste to zítra.' using errcode = '54000';
  end if;
  -- potvrzení bez textu se zveřejní hned; negativní zprávy a texty jdou nejdřív na kontrolu
  st := case when not negative and c is null and p_outcome <> 'other' then 'approved' else 'pending' end;

  select id into vid from app.verifications
  where spot_id = p_spot_id and user_id = u and visited_on = p_visited_on;
  if vid is not null then
    update app.verifications set outcome = p_outcome, comment = c, moderation_status = st, created_at = now()
    where id = vid;
  else
    insert into app.verifications (spot_id, user_id, visited_on, outcome, comment, moderation_status)
    values (p_spot_id, u, p_visited_on, p_outcome, c, st) returning id into vid;
  end if;

  if p_outcome in ('now_forbidden', 'closed') then
    -- otevřené hlášení hned sníží čerstvost a upozorní ostatní (7.3)
    insert into app.reports (spot_id, user_id, type, body, status)
    values (p_spot_id, u, case p_outcome when 'now_forbidden' then 'forbidden' else 'closed' end, c, 'open');
  end if;
  if st = 'pending' then
    insert into moderation_queue (object_type, object_id, reason, priority)
    values ('verification', vid, 'Ověření: ' || p_outcome, case when negative then 2 else 3 end);
  end if;
  return jsonb_build_object('ok', true, 'published', st = 'approved');
end $$;

-- ------------------------------------------------------------ recenze (1 na uživatele a místo)
create or replace function api_upsert_review(
  p_spot_id uuid, p_rating int, p_body text default null, p_visited_on date default null
) returns jsonb
language plpgsql volatile security definer set search_path = public, extensions as $$
declare
  u uuid := require_user();
  s spots := require_published_spot(p_spot_id);
  b text := check_text(p_body, 2000, 'Text recenze');
  rid uuid;
begin
  if p_rating is null or p_rating < 1 or p_rating > 5 then
    raise exception 'Hodnocení musí být 1 až 5 hvězd.' using errcode = '22023';
  end if;
  if p_visited_on is not null and (p_visited_on > current_date or p_visited_on < current_date - 730) then
    raise exception 'Datum návštěvy nesedí.' using errcode = '22023';
  end if;
  if (select count(*) from app.reviews where user_id = u and created_at > now() - interval '1 day') >= 20 then
    raise exception 'Dnes už jste napsali hodně recenzí. Zkuste to zítra.' using errcode = '54000';
  end if;
  select id into rid from app.reviews where spot_id = p_spot_id and user_id = u and deleted_at is null;
  if rid is not null then
    update app.reviews set rating = p_rating, body = b, visited_on = p_visited_on, updated_at = now()
    where id = rid;
  else
    insert into app.reviews (spot_id, user_id, rating, body, visited_on, status)
    values (p_spot_id, u, p_rating, b, p_visited_on, 'approved') returning id into rid;
  end if;
  return jsonb_build_object('ok', true, 'id', rid);
end $$;

-- ------------------------------------------------------------ nahlášení chyby / stížnost vlastníka
-- Stížnost vlastníka pozemku jde poslat i bez účtu, ale s kontaktem (zadání 9).
create or replace function api_report_problem(
  p_spot_id uuid, p_type text, p_body text default null, p_contact text default null
) returns jsonb
language plpgsql volatile security definer set search_path = public, extensions as $$
declare
  u uuid := auth.uid();
  s spots := require_published_spot(p_spot_id);
  b text := check_text(p_body, 2000, 'Popis');
  c text := check_text(p_contact, 200, 'Kontakt');
  rid uuid;
begin
  if p_type not in ('wrong_location', 'closed', 'forbidden', 'fake', 'owner_complaint', 'photo_privacy', 'abuse', 'other') then
    raise exception 'Neznámý typ hlášení.' using errcode = '22023';
  end if;
  if u is null and p_type <> 'owner_complaint' then
    raise exception 'Pro nahlášení se přihlaste. Stížnost vlastníka pozemku jde poslat i bez účtu.' using errcode = '28000';
  end if;
  if u is not null then perform require_user(); end if;
  if p_type = 'owner_complaint' and c is null then
    raise exception 'U stížnosti vlastníka vyplňte kontakt.' using errcode = '22023';
  end if;
  if b is null and p_type in ('owner_complaint', 'other', 'abuse') then
    raise exception 'Popište prosím, o co jde.' using errcode = '22023';
  end if;
  if u is not null and (select count(*) from app.reports where user_id = u and created_at > now() - interval '1 day') >= 20 then
    raise exception 'Dnes už jste poslali hodně hlášení. Zkuste to zítra.' using errcode = '54000';
  end if;
  if u is null and (select count(*) from app.reports where user_id is null and type = 'owner_complaint'
                    and created_at > now() - interval '1 hour') >= 20 then
    raise exception 'Teď je přijímáno moc stížností. Zkuste to za hodinu.' using errcode = '54000';
  end if;
  insert into app.reports (spot_id, user_id, type, body, reporter_contact, status, due_at)
  values (p_spot_id, u, p_type, b, c, 'open',
          case when p_type in ('owner_complaint', 'photo_privacy') then now() + interval '72 hours' end)
  returning id into rid;
  insert into moderation_queue (object_type, object_id, reason, priority)
  values ('report', rid, 'Hlášení: ' || p_type,
          case when p_type in ('owner_complaint', 'photo_privacy') then 1
               when p_type in ('forbidden', 'closed', 'fake') then 2 else 3 end);
  return jsonb_build_object('ok', true);
end $$;

-- ------------------------------------------------------------ můj profil
create or replace function api_me() returns jsonb
language plpgsql volatile security definer set search_path = public, extensions as $$
declare u uuid := require_user();
begin
  return (select jsonb_build_object(
    'id', p.id, 'display_name', p.display_name, 'role', p.role,
    'reviews', (select count(*) from app.reviews r where r.user_id = u and r.deleted_at is null),
    'verifications', (select count(*) from app.verifications v where v.user_id = u))
  from profiles p where p.id = u);
end $$;

create or replace function api_update_profile(p_display_name text) returns jsonb
language plpgsql volatile security definer set search_path = public, extensions as $$
declare
  u uuid := require_user();
  n text := check_text(p_display_name, 40, 'Přezdívka');
begin
  if n is not null and char_length(n) < 2 then
    raise exception 'Přezdívka musí mít aspoň 2 znaky.' using errcode = '22023';
  end if;
  update profiles set display_name = n, updated_at = now() where id = u;
  return api_me();
end $$;

-- ------------------------------------------------------------ práva
revoke execute on function require_user(), require_published_spot(uuid), check_text(text, int, text)
  from public, anon, authenticated;
revoke execute on function
  api_report_occupancy(uuid, text), api_add_verification(uuid, text, date, text),
  api_upsert_review(uuid, int, text, date), api_report_problem(uuid, text, text, text),
  api_me(), api_update_profile(text)
  from public;
grant execute on function
  api_report_occupancy(uuid, text), api_add_verification(uuid, text, date, text),
  api_upsert_review(uuid, int, text, date), api_report_problem(uuid, text, text, text),
  api_me(), api_update_profile(text)
  to authenticated;
-- stížnost vlastníka pozemku i bez účtu
grant execute on function api_report_problem(uuid, text, text, text) to anon;
-- Supabase dává novým funkcím právo spuštění i roli anon; zápisy jen pro přihlášené
revoke execute on function
  api_report_occupancy(uuid, text), api_add_verification(uuid, text, date, text),
  api_upsert_review(uuid, int, text, date), api_me(), api_update_profile(text)
  from anon;
