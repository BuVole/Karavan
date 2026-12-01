-- Pevná search_path i u pomocných funkcí (doporučení Supabase security advisor).
alter function public.svc_ok(svc) set search_path = public, extensions;
alter function public.freshness_score(timestamptz, timestamptz) set search_path = public, extensions;
alter function public.veh_num(jsonb, text) set search_path = public, extensions;
alter function public.veh_need_len(jsonb) set search_path = public, extensions;
alter function public.vehicle_fit(numeric, numeric, numeric, numeric, tri, tri, jsonb) set search_path = public, extensions;
alter function public.legality_allowed(text, boolean) set search_path = public, extensions;
alter function public.check_services(text[]) set search_path = public, extensions;
alter function public.services_ok(spot_effective, text[]) set search_path = public, extensions;
