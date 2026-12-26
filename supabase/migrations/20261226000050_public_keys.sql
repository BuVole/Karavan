-- Veřejné klíče pro prohlížeč (Google Maps Places UI Kit, Mapillary). Nejsou tajné: prohlížeč je
-- musí znát. Chrání je omezení na doménu (Google) a samotný účet (Mapillary). Zadává je admin v administraci.
set search_path = public, extensions;

create or replace function public.api_admin_set_public_key(p_name text, p_value text)
 returns jsonb language plpgsql security definer set search_path to 'public', 'extensions'
as $f$
declare v text := btrim(coalesce(p_value, ''));
begin
  perform require_admin();
  if p_name not in ('google_maps_key', 'mapillary_token') then
    raise exception 'Neznámý klíč.' using errcode = '22023';
  end if;
  if v = '' then
    delete from app.config where key = p_name;
  elsif p_name = 'google_maps_key' and v !~ '^AIza[0-9A-Za-z_-]{35}$' then
    raise exception 'Tohle nevypadá jako klíč Google Maps (začíná „AIza“).' using errcode = '22023';
  elsif p_name = 'mapillary_token' and v !~ '^MLY\|[0-9]+\|[0-9a-f]{20,}$' then
    raise exception 'Tohle nevypadá jako klientský token Mapillary (začíná „MLY|“).' using errcode = '22023';
  else
    insert into app.config(key, value) values (p_name, to_jsonb(v))
    on conflict (key) do update set value = excluded.value;
  end if;
  insert into audit_log (actor, action, object_type, new_value)
  values (auth.uid(), 'set_public_key', 'config', jsonb_build_object('name', p_name, 'hint', case when v = '' then 'smazáno' else '…' || right(v, 4) end));
  return jsonb_build_object('ok', true);
end $f$;
