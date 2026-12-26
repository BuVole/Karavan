-- Nový druh místa: tip od karavanistů (neověřené místo, kde někdo přespal bez problémů). ROZHODNUTI.md bod 50.
set search_path = public, extensions;

alter type spot_kind add value if not exists 'user_tip';

do $do$
declare d text;
begin
  d := pg_get_functiondef('public.api_propose_spot'::regproc);
  if position('user_tip' in d) = 0 then
    d := replace(d, '''service_only'')', '''service_only'', ''user_tip'')');
    execute d;
  end if;
end $do$;
