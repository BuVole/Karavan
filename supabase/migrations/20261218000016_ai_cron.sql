-- Plánované spouštění Edge Function ai-research (pg_cron + pg_net). Token pro ověření volání je ve Vaultu,
-- Edge Function ho ověřuje přes ai_cron_ok() – nikde jinde se nekopíruje.
set search_path = public, extensions;

create or replace function public.ai_cron_ok(p_secret text) returns boolean
language plpgsql stable security definer set search_path = public, extensions as $$
declare s text;
begin
  if to_regclass('vault.decrypted_secrets') is null or coalesce(p_secret, '') = '' then return false; end if;
  execute 'select decrypted_secret from vault.decrypted_secrets where name = ''ai_cron_secret'' limit 1' into s;
  return s is not null and s = p_secret;
end $$;
revoke all on function public.ai_cron_ok(text) from public, anon, authenticated;
grant execute on function public.ai_cron_ok(text) to service_role;

do $$
begin
  if exists (select 1 from pg_available_extensions where name = 'pg_net') then
    create extension if not exists pg_net;
  end if;
  if to_regclass('vault.secrets') is not null then
    execute $v$
      select vault.create_secret(encode(extensions.gen_random_bytes(32), 'hex'), 'ai_cron_secret',
                                 'Token pro volání Edge Function ai-research z pg_cron')
      where not exists (select 1 from vault.secrets where name = 'ai_cron_secret')
    $v$;
  end if;
  if exists (select 1 from pg_extension where extname = 'pg_cron')
     and exists (select 1 from pg_extension where extname = 'pg_net') then
    -- v noci (UTC 1–4 = 2–5 h u nás) po dvou místech každých 10 minut; strop hlídá ai.settings.daily_limit
    perform cron.schedule('ai-research', '*/10 1-4 * * *', $job$
      select net.http_post(
        url := 'https://fyjasmvnnqczqedydonq.supabase.co/functions/v1/ai-research?n=2',
        headers := jsonb_build_object('Content-Type', 'application/json',
          'x-cron-secret', (select decrypted_secret from vault.decrypted_secrets where name = 'ai_cron_secret')),
        body := '{}'::jsonb,
        timeout_milliseconds := 150000)
    $job$);
  end if;
end $$;
