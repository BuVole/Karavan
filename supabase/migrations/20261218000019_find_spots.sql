-- Hledání míst podle názvu (políčko „Hledat“). Bez ohledu na diakritiku a velikost písmen,
-- snese i drobné překlepy (trigramová podobnost). Hledá i v názvu kempu, ke kterému místo patří.
set search_path = public, extensions;

create or replace function api_find_spots(p_q text, p_limit int default 8) returns jsonb
language plpgsql stable security definer set search_path = public, extensions as $$
declare
  q text := lower(unaccent(btrim(coalesce(p_q, ''))));
begin
  if length(q) < 2 then return '[]'::jsonb; end if;
  if length(q) > 80 then q := left(q, 80); end if;
  return coalesce((
    select jsonb_agg(spot_list_item(x.e) order by x.score desc)
    from (
      select e, greatest(
               similarity(lower(unaccent(coalesce(e.name, ''))), q),
               case when lower(unaccent(coalesce(e.name, ''))) like q || '%' then 1.0
                    when lower(unaccent(coalesce(e.name, ''))) like '%' || q || '%' then 0.8 else 0 end,
               case when lower(unaccent(coalesce(c.parent_name, ''))) like '%' || q || '%' then 0.5 else 0 end
             ) as score
      from spot_effective e
      left join app.spot_context c on c.spot_id = e.id and c.active
      where e.status = 'published' and not e.is_demo
        and (lower(unaccent(coalesce(e.name, ''))) like '%' || q || '%'
             or lower(unaccent(coalesce(c.parent_name, ''))) like '%' || q || '%'
             or similarity(lower(unaccent(coalesce(e.name, ''))), q) > 0.35)
      order by score desc
      limit least(greatest(p_limit, 1), 20)
    ) x), '[]'::jsonb);
end $$;

revoke all on function api_find_spots(text, int) from public;
grant execute on function api_find_spots(text, int) to anon, authenticated;
