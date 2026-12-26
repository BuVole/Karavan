-- Poznámky k místům z ověřených podkladů (tabulky provozovatele aplikace, tipy karavanistů). ROZHODNUTI.md bod 51.
set search_path = public, extensions;

create table if not exists app.spot_notes (
  spot_id    uuid primary key references spots(id) on delete cascade,
  note       text not null check (length(note) <= 1200),
  source     text not null,
  updated_at timestamptz not null default now()
);
alter table app.spot_notes enable row level security;
revoke all on app.spot_notes from anon, authenticated;

do $do$
begin
  if to_regprocedure('public.spot_info_base(uuid)') is null then
    alter function public.spot_info(uuid) rename to spot_info_base;
  end if;
end $do$;

create or replace function public.spot_info(p_id uuid) returns jsonb
language sql stable security definer set search_path = public, extensions as $$
  select coalesce(spot_info_base(p_id), '{}'::jsonb)
    || coalesce((select jsonb_build_object('note', n.note, 'note_source', n.source) from app.spot_notes n where n.spot_id = p_id), '{}'::jsonb)
$$;
revoke all on function public.spot_info(uuid) from public, anon, authenticated;
