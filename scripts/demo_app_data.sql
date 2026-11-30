-- DEMO data vlastní vrstvy (app.*) pro vývoj. Nejsou to skutečná hlášení.
-- Jen lokálně (náhrada auth.users ze supabase/local_stub.sql). Profil založí trigger.
insert into auth.users (id, email) values
  ('00000000-0000-4000-8000-000000000001', 'demo-moderator@example.invalid'),
  ('00000000-0000-4000-8000-000000000002', 'demo-user@example.invalid')
on conflict do nothing;
update profiles set display_name = 'Demo moderátor', role = 'moderator' where id = '00000000-0000-4000-8000-000000000001';
update profiles set display_name = 'Demo karavanista' where id = '00000000-0000-4000-8000-000000000002';

-- Redakce ověřila DEMO Stání 0 na místě (značka) -> plná zelená, čerstvé
with s as (select id from spot_effective where name = 'DEMO Stání 0'),
     m as (select '00000000-0000-4000-8000-000000000001'::uuid as id),
     old as (update app.spot_legality set is_current = false where spot_id = (select id from s) and is_current returning 1)
insert into app.spot_legality (spot_id, status, basis, note, verified_at, verified_by)
select s.id, 'overnight_allowed', 'official_sign', 'Řád stání vyvěšen u vjezdu (demo)', now() - interval '5 days', m.id
from s, m where (select count(*) from old) >= 0;

-- Obec zakázala nocování na DEMO Parkoviště obytné vozy 4 -> zakázáno, ve výchozím filtru skryté
with s as (select id from spot_effective where name = 'DEMO Parkoviště obytné vozy 4'),
     m as (select '00000000-0000-4000-8000-000000000001'::uuid as id),
     old as (update app.spot_legality set is_current = false where spot_id = (select id from s) and is_current returning 1)
insert into app.spot_legality (spot_id, status, basis, note, verified_at, verified_by)
select s.id, 'forbidden', 'municipal_list', 'Vyhláška obce, zákaz nocování (demo)', now() - interval '20 days', m.id
from s, m where (select count(*) from old) >= 0;

-- Ověření a recenze
insert into app.verifications (spot_id, user_id, visited_on, outcome, comment, moderation_status, created_at)
select id, '00000000-0000-4000-8000-000000000002'::uuid, current_date - 40, 'confirmed_overnight',
       'Stáli jsme dvě noci, klid (demo)', 'approved', now() - interval '40 days'
from spot_effective where name = 'DEMO Kemp 1';

insert into app.reviews (spot_id, user_id, rating, body, visited_on, created_at)
select id, '00000000-0000-4000-8000-000000000002'::uuid, 4,
       'Voda funguje, výlevka čistá. Na 10 m soupravu tak akorát. (demo)', current_date - 5, now() - interval '5 days'
from spot_effective where name = 'DEMO Stání 0';

-- Obsazenost: na DEMO Stání 0 dnes 3× plno -> plán B
insert into app.occupancy_reports (spot_id, state, created_at, expires_at)
select id, 'full', now() - (n || ' hours')::interval, now() - (n || ' hours')::interval + interval '24 hours'
from spot_effective, generate_series(1,3) n where name = 'DEMO Stání 0';

-- Bezpečnost
insert into app.safety_reports (spot_id, type, happened_on, body, status)
select id, 'attempted_theft', current_date - 12, 'Někdo zkoušel kliku u garáže vozu (demo)', 'approved'
from spot_effective where name = 'DEMO Kemp 1';
insert into app.safety_reports (spot_id, type, happened_on, status)
select id, 'felt_safe', current_date - 3, 'approved' from spot_effective where name = 'DEMO Kemp 1';

-- Pravidla země (zkrácená ukázka, není právní rada)
insert into app.rules_pages (country_code, title, body_md) values
('CZ', 'Přespání v obytném voze v Česku',
 E'**Ukázkový text, před spuštěním ho napíše a zkontroluje redakce.**\n\n- Řiďte se značkami a místními vyhláškami obcí.\n- V národních parcích a chráněných oblastech platí přísnější pravidla.\n- Tato appka není úřední povolení.');
