-- Velká obytná auta: evidence jednotlivých údajů se zdrojem, důvěryhodností, schválením a historií.
-- docs/VELKA_AUTA.md, ROZHODNUTI.md bod 56.
set search_path = public, extensions;

-- Které údaje evidujeme. Číselné jsou v metrech, tunách nebo m². Ano/ne je 'yes'/'no'. Text je krátký popis.
create table if not exists app.vehicle_fields (
  field  text primary key,
  kind   text not null check (kind in ('num', 'bool', 'text')),
  unit   text,
  label  text not null,
  -- fyzický limit vozidla / parcela / provoz kempu / příjezdová komunikace
  grp    text not null check (grp in ('vehicle', 'pitch', 'operation', 'access'))
);
insert into app.vehicle_fields values
  ('max_length_m',      'num',  'm',  'Max. délka vozidla',        'vehicle'),
  ('max_height_m',      'num',  'm',  'Max. výška',                'vehicle'),
  ('max_width_m',       'num',  'm',  'Max. šířka',                'vehicle'),
  ('max_weight_t',      'num',  't',  'Max. hmotnost',             'vehicle'),
  ('over_3_5t',         'bool', null, 'Vozidla nad 3,5 t',         'vehicle'),
  ('over_7_5t',         'bool', null, 'Vozidla nad 7,5 t',         'vehicle'),
  ('big_rig_friendly',  'bool', null, 'Vhodné pro velká obytná auta', 'vehicle'),
  ('pitch_length_m',    'num',  'm',  'Délka parcely',             'pitch'),
  ('pitch_width_m',     'num',  'm',  'Šířka parcely',             'pitch'),
  ('pitch_area_m2',     'num',  'm²', 'Plocha parcely',            'pitch'),
  ('xxl_pitch',         'bool', null, 'XXL parcely',               'pitch'),
  ('drive_through',     'bool', null, 'Průjezdné stání',           'pitch'),
  ('surface',           'text', null, 'Povrch stání',              'pitch'),
  ('reservation_required','bool', null, 'Nutná rezervace',         'operation'),
  ('big_by_arrangement','bool', null, 'Velká auta po domluvě',     'operation'),
  ('gate_width_m',      'num',  'm',  'Šířka vjezdové brány',      'access'),
  ('turning_space',     'bool', null, 'Prostor pro otočení',       'access'),
  ('access_ok',         'bool', null, 'Příjezd vhodný pro velká auta', 'access'),
  ('recommended_access','text', null, 'Doporučený příjezd',        'access'),
  ('access_restriction','text', null, 'Omezení příjezdu',          'access')
on conflict (field) do update set label = excluded.label, unit = excluded.unit, grp = excluded.grp;
alter table app.vehicle_fields enable row level security;
revoke all on app.vehicle_fields from anon, authenticated;

-- Důvěryhodnost zdroje (0–100). Vyšší vyhrává, při shodě novější.
create table if not exists app.vehicle_trust (
  source_kind text primary key,
  trust smallint not null,
  label text not null
);
insert into app.vehicle_trust values
  ('admin',    95, 'ověřeno administrátorem'),
  ('operator', 90, 'ověřeno provozovatelem'),
  ('visitors', 75, 'potvrzeno návštěvníky'),
  ('web',      70, 'z webu provozovatele'),
  ('osm',      55, 'OpenStreetMap'),
  ('import',   50, 'podklady Stání'),
  ('ai_web',   45, 'dohledáno automaticky na webu'),
  ('aerial',   25, 'orientační odhad z leteckého snímku')
on conflict (source_kind) do update set trust = excluded.trust, label = excluded.label;
alter table app.vehicle_trust enable row level security;
revoke all on app.vehicle_trust from anon, authenticated;

create table if not exists app.vehicle_facts (
  id          bigserial primary key,
  spot_id     uuid not null references spots(id) on delete cascade,
  field       text not null references app.vehicle_fields(field),
  value_num   numeric(7,2),
  value_text  text check (length(value_text) <= 300),
  source_kind text not null references app.vehicle_trust(source_kind),
  source_url  text,
  evidence    text check (length(evidence) <= 300),   -- krátký podklad vlastními slovy nebo krátká citace
  method      text not null,                          -- operator_form, web_crawl, ai_web, manual, aerial_estimate, visit, layer_seed
  status      text not null default 'pending' check (status in ('pending', 'approved', 'rejected', 'superseded')),
  observed_at timestamptz not null default now(),     -- kdy byl údaj získán
  decided_at  timestamptz,
  decided_by  uuid,
  note        text,
  check (value_num is not null or value_text is not null)
);
create index if not exists vehicle_facts_spot on app.vehicle_facts (spot_id, field);
create index if not exists vehicle_facts_pending on app.vehicle_facts (status) where status = 'pending';
alter table app.vehicle_facts enable row level security;
revoke all on app.vehicle_facts from anon, authenticated;

-- historie: každá změna stavu nebo hodnoty se uloží
create table if not exists app.vehicle_facts_history (
  id bigserial primary key,
  fact_id bigint not null,
  changed_at timestamptz not null default now(),
  old jsonb, new jsonb
);
alter table app.vehicle_facts_history enable row level security;
revoke all on app.vehicle_facts_history from anon, authenticated;

create or replace function app.vehicle_facts_log() returns trigger language plpgsql as $$
begin
  insert into app.vehicle_facts_history (fact_id, old, new)
  values (coalesce(new.id, old.id), case when tg_op <> 'INSERT' then to_jsonb(old) end, case when tg_op <> 'DELETE' then to_jsonb(new) end);
  return coalesce(new, old);
end $$;
drop trigger if exists vehicle_facts_log on app.vehicle_facts;
create trigger vehicle_facts_log after insert or update or delete on app.vehicle_facts
  for each row execute function app.vehicle_facts_log();

-- nejlepší schválený údaj pro každé místo a pole (důvěryhodnost, pak novější)
create or replace view app.vehicle_best as
select distinct on (f.spot_id, f.field)
  f.spot_id, f.field, f.value_num, f.value_text, f.source_kind, t.trust, t.label as source_label,
  f.source_url, f.evidence, f.observed_at, f.id as fact_id
from app.vehicle_facts f join app.vehicle_trust t using (source_kind)
where f.status = 'approved'
order by f.spot_id, f.field, t.trust desc, f.observed_at desc;
revoke all on app.vehicle_best from anon, authenticated;

-- rozpory: dva schválené nebo čekající číselné údaje se liší o víc než 10 %
create or replace view app.vehicle_conflicts as
select a.spot_id, a.field, a.id as fact_a, b.id as fact_b, a.value_num as a_val, b.value_num as b_val, a.source_kind as a_src, b.source_kind as b_src
from app.vehicle_facts a join app.vehicle_facts b
  on a.spot_id = b.spot_id and a.field = b.field and a.id < b.id
where a.status in ('approved', 'pending') and b.status in ('approved', 'pending')
  and a.value_num is not null and b.value_num is not null
  and abs(a.value_num - b.value_num) > 0.1 * greatest(a.value_num, b.value_num);
revoke all on app.vehicle_conflicts from anon, authenticated;

-- Schválený údaj se propíše do 4 základních limitů v app.spot_overlay, jen když je důvěryhodnější
-- než to, co tam je (nebo tam nic není). Tím se méně důvěryhodný zdroj nikdy nepřepíše přes lepší.
create or replace function app.vehicle_apply(p_spot uuid) returns void
language plpgsql security definer set search_path = public, extensions as $$
declare b record;
begin
  insert into app.spot_overlay (spot_id) values (p_spot) on conflict (spot_id) do nothing;
  for b in select * from app.vehicle_best where spot_id = p_spot and field in ('max_length_m','max_height_m','max_width_m','max_weight_t') loop
    execute format('update app.spot_overlay set %I = $1 where spot_id = $2', b.field) using b.value_num, p_spot;
  end loop;
end $$;
revoke all on function app.vehicle_apply(uuid) from public, anon, authenticated;

-- Údaj od kohokoli (crawler, formulář, admin) přidávat jen přes tuto funkci.
create or replace function app.vehicle_add(p_spot uuid, p_field text, p_num numeric, p_text text, p_source text,
  p_url text, p_evidence text, p_method text, p_status text default 'pending') returns bigint
language plpgsql security definer set search_path = public, extensions as $$
declare nid bigint; dup bigint;
begin
  -- stejný údaj ze stejného zdroje už máme: neukládat znovu, jen obnovit datum
  select id into dup from app.vehicle_facts
  where spot_id = p_spot and field = p_field and source_kind = p_source
    and coalesce(value_num, -1) = coalesce(p_num, -1) and coalesce(value_text, '') = coalesce(p_text, '')
    and status in ('pending', 'approved') limit 1;
  if dup is not null then
    update app.vehicle_facts set observed_at = now() where id = dup;
    return dup;
  end if;
  insert into app.vehicle_facts (spot_id, field, value_num, value_text, source_kind, source_url, evidence, method, status, decided_at)
  values (p_spot, p_field, p_num, left(p_text, 300), p_source, p_url, left(p_evidence, 300), p_method, p_status,
          case when p_status <> 'pending' then now() end)
  returning id into nid;
  if p_status = 'approved' then perform app.vehicle_apply(p_spot); end if;
  return nid;
end $$;
revoke all on function app.vehicle_add(uuid, text, numeric, text, text, text, text, text, text) from public, anon, authenticated;

-- Výchozí stav: limity, které už v datech jsou, se zapíšou jako schválené údaje se svým zdrojem.
do $do$
declare r record; f text; v numeric; s text;
begin
  if exists (select 1 from app.vehicle_facts where method = 'layer_seed') then return; end if;
  for r in select * from spot_effective where status = 'published'
            and coalesce(max_length_m, max_height_m, max_width_m, max_weight_t) is not null loop
    foreach f in array array['max_length_m','max_height_m','max_width_m','max_weight_t'] loop
      v := (to_jsonb(r)->>f)::numeric;
      s := to_jsonb(r)->>(f || '_src');
      if v is not null then
        insert into app.vehicle_facts (spot_id, field, value_num, source_kind, method, status, decided_at, evidence)
        values (r.id, f, v, case s when 'osm' then 'osm' when 'editorial' then 'import' when 'ai' then 'web' when 'partner' then 'operator' else 'import' end,
                'layer_seed', 'approved', now(), 'Údaj, který už byl v datech Stání (' || coalesce(s, '?') || ').');
      end if;
    end loop;
  end loop;
end $do$;

-- Detail místa: údaje pro velká auta se zdrojem a důvěryhodností
create or replace function public.spot_info(p_id uuid) returns jsonb
language sql stable security definer set search_path = public, extensions as $$
  select coalesce(spot_info_base(p_id), '{}'::jsonb)
    || coalesce((select jsonb_build_object('note', n.note, 'note_source', n.source) from app.spot_notes n where n.spot_id = p_id), '{}'::jsonb)
    || coalesce((select jsonb_build_object('vehicle', jsonb_object_agg(b.field, jsonb_strip_nulls(jsonb_build_object(
          'num', b.value_num, 'text', b.value_text, 'src', b.source_kind, 'src_label', b.source_label, 'trust', b.trust,
          'url', b.source_url, 'at', b.observed_at::date))))
        from app.vehicle_best b where b.spot_id = p_id), '{}'::jsonb)
$$;
revoke all on function public.spot_info(uuid) from public, anon, authenticated;

-- Administrace: čekající údaje a rozhodnutí
create or replace function public.api_admin_vehicle_facts(p_status text default 'pending', p_limit int default 200) returns jsonb
language plpgsql stable security definer set search_path = public, extensions as $$
begin
  perform require_admin();
  return coalesce((select jsonb_agg(x order by x->>'observed_at') from (
    select jsonb_build_object('id', f.id, 'spot_id', f.spot_id, 'spot_name', e.name, 'field', f.field, 'label', vf.label, 'unit', vf.unit,
      'num', f.value_num, 'text', f.value_text, 'source', f.source_kind, 'trust', t.trust, 'url', f.source_url, 'evidence', f.evidence,
      'method', f.method, 'observed_at', f.observed_at,
      'current', (select jsonb_build_object('num', b.value_num, 'text', b.value_text, 'source', b.source_kind) from app.vehicle_best b
                  where b.spot_id = f.spot_id and b.field = f.field)) x
    from app.vehicle_facts f join app.vehicle_fields vf using (field) join app.vehicle_trust t using (source_kind)
    join spot_effective e on e.id = f.spot_id
    where f.status = p_status order by f.observed_at limit p_limit) q), '[]'::jsonb);
end $$;
revoke all on function public.api_admin_vehicle_facts(text, int) from public, anon;
grant execute on function public.api_admin_vehicle_facts(text, int) to authenticated;

create or replace function public.api_admin_vehicle_decide(p_id bigint, p_approve boolean, p_num numeric default null, p_text text default null)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare f record; me uuid := require_admin();
begin
  select * into f from app.vehicle_facts where id = p_id;
  if f.id is null then raise exception 'Údaj nenalezen.'; end if;
  -- ruční oprava hodnoty: původní údaj se zamítne a uloží se nový od administrátora
  if p_approve and (p_num is not null or p_text is not null) then
    update app.vehicle_facts set status = 'rejected', decided_at = now(), decided_by = me, note = 'opraveno administrátorem' where id = p_id;
    perform app.vehicle_add(f.spot_id, f.field, p_num, p_text, 'admin', f.source_url, f.evidence, 'manual', 'approved');
  else
    update app.vehicle_facts set status = case when p_approve then 'approved' else 'rejected' end, decided_at = now(), decided_by = me
    where id = p_id;
    if p_approve then perform app.vehicle_apply(f.spot_id); end if;
  end if;
  return jsonb_build_object('ok', true);
end $$;
revoke all on function public.api_admin_vehicle_decide(bigint, boolean, numeric, text) from public, anon;
grant execute on function public.api_admin_vehicle_decide(bigint, boolean, numeric, text) to authenticated;

create or replace function public.api_admin_vehicle_stats() returns jsonb
language plpgsql stable security definer set search_path = public, extensions as $$
begin
  perform require_admin();
  return jsonb_build_object(
    'places', (select count(*) from spot_effective where status = 'published' and spot_kind in ('campsite','caravan_site','aire','private_host','parking')),
    'len', (select count(distinct spot_id) from app.vehicle_best where field = 'max_length_m'),
    'height', (select count(distinct spot_id) from app.vehicle_best where field = 'max_height_m'),
    'weight', (select count(distinct spot_id) from app.vehicle_best where field = 'max_weight_t'),
    'over8', (select count(distinct spot_id) from app.vehicle_best where field = 'max_length_m' and value_num >= 8),
    'over35', (select count(distinct spot_id) from app.vehicle_best where (field = 'max_weight_t' and value_num > 3.5) or (field = 'over_3_5t' and value_text = 'yes')),
    'operator', (select count(distinct spot_id) from app.vehicle_best where source_kind = 'operator'),
    'visitors', (select count(distinct spot_id) from app.vehicle_best where source_kind = 'visitors'),
    'pending', (select count(*) from app.vehicle_facts where status = 'pending'),
    'conflicts', (select count(*) from app.vehicle_conflicts),
    'auto', (select count(*) from app.vehicle_facts where method in ('web_crawl', 'ai_web', 'aerial_estimate')),
    'contacted', (select count(*) from app.operator_tokens),
    'answered', (select count(*) from app.operator_submissions where verified));
end $$;
revoke all on function public.api_admin_vehicle_stats() from public, anon;
grant execute on function public.api_admin_vehicle_stats() to authenticated;
