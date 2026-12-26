import { createClient } from "@supabase/supabase-js";
import type { Alternative, Filters, SpotDetail, SpotListItem, Vehicle } from "./types";

const url = import.meta.env.VITE_SUPABASE_URL as string | undefined;
const key = import.meta.env.VITE_SUPABASE_ANON_KEY as string | undefined;

export const configured = Boolean(url && key);

// Veřejný (publishable / anon) klíč smí být v prohlížeči: k tabulkám nepustí, jen k funkcím api_*.
export const supabase = configured ? createClient(url!, key!) : null;

async function rpc<T>(fn: string, params: Record<string, unknown>, signal?: AbortSignal): Promise<T> {
  if (!supabase) throw new Error("Chybí nastavení Supabase (VITE_SUPABASE_URL a VITE_SUPABASE_ANON_KEY).");
  let q = supabase.rpc(fn, params);
  if (signal) q = q.abortSignal(signal);
  const { data, error } = await q;
  if (error) {
    const e = new Error(error.message || "Chyba serveru");
    if (error.message?.includes("AbortError")) e.name = "AbortError";
    throw e;
  }
  return data as T;
}

function vehicleParam(v: Vehicle | null) {
  if (!v) return null;
  return {
    type: v.type,
    length: v.length,
    trailer_length: v.type === "car_trailer" ? v.trailer_length : undefined,
    height: v.height,
    width: v.width,
    weight: v.weight,
  };
}

function common(f: Filters) {
  return {
    p_services: f.services,
    p_legality: f.legality,
    p_show_forbidden: f.showForbidden,
    p_fit: f.strictFit ? "strict" : "soft",
    p_vehicle: vehicleParam(f.vehicle),
    p_extra: f.extra ?? [],
  };
}

export function searchSpots(bbox: [number, number, number, number], f: Filters, signal?: AbortSignal) {
  return rpc<{ items: SpotListItem[]; has_more: boolean }>(
    "api_search_spots",
    { p_bbox: bbox, ...common(f), p_limit: 500 },
    signal,
  );
}

export async function spotDetail(id: string): Promise<SpotDetail> {
  const d = await rpc<SpotDetail & { redirect_to?: string }>("api_spot_detail", { p_id: id });
  // po sloučení duplicit (7.2) následujeme přesměrování
  return d.redirect_to ? spotDetail(d.redirect_to) : d;
}

export function planB(id: string, f: Filters, radiusKm: number) {
  return rpc<{ origin: SpotListItem; items: Alternative[]; message: string | null }>("api_plan_b", {
    p_id: id,
    p_radius_km: radiusKm,
    p_services: f.services,
    p_vehicle: vehicleParam(f.vehicle),
  });
}

// ---------------------------------------------------------------- fáze 1: přihlášení a zápisy
export async function sendLoginEmail(email: string) {
  if (!supabase) throw new Error("Chybí nastavení Supabase.");
  const { error } = await supabase.auth.signInWithOtp({
    email,
    options: { shouldCreateUser: true, emailRedirectTo: window.location.origin + import.meta.env.BASE_URL },
  });
  if (error) {
    if (error.status === 429) throw new Error("Moc pokusů za sebou. Zkuste to za pár minut.");
    throw new Error(error.message);
  }
}

export async function verifyLoginCode(email: string, code: string) {
  if (!supabase) throw new Error("Chybí nastavení Supabase.");
  const { error } = await supabase.auth.verifyOtp({ email, token: code.replace(/\s/g, ""), type: "email" });
  if (error) throw new Error("Kód nesedí nebo vypršel. Zkuste si poslat nový.");
}

export async function signOut() {
  await supabase?.auth.signOut();
}

export function reportOccupancy(spotId: string, state: "full" | "some_free" | "empty") {
  return rpc<{ ok: boolean }>("api_report_occupancy", { p_spot_id: spotId, p_state: state });
}

export function addVerification(spotId: string, outcome: string, visitedOn: string, comment: string) {
  return rpc<{ ok: boolean; published: boolean }>("api_add_verification", {
    p_spot_id: spotId,
    p_outcome: outcome,
    p_visited_on: visitedOn,
    p_comment: comment || null,
  });
}

export function upsertReview(spotId: string, rating: number, body: string, visitedOn: string | null) {
  return rpc<{ ok: boolean }>("api_upsert_review", {
    p_spot_id: spotId,
    p_rating: rating,
    p_body: body || null,
    p_visited_on: visitedOn,
  });
}

export function reportProblem(spotId: string, type: string, body: string, contact: string) {
  return rpc<{ ok: boolean }>("api_report_problem", {
    p_spot_id: spotId,
    p_type: type,
    p_body: body || null,
    p_contact: contact || null,
  });
}

export function updateProfile(displayName: string) {
  return rpc<{ display_name: string | null }>("api_update_profile", { p_display_name: displayName });
}

// ---------------------------------------------------------------- hledání
export const findSpots = (q: string, signal?: AbortSignal) =>
  rpc<SpotListItem[]>("api_find_spots", { p_q: q, p_limit: 8 }, signal);

let configPromise: Promise<Record<string, unknown>> | null = null;
export const appConfig = () => (configPromise ??= rpc<Record<string, unknown>>("api_config", {}).catch(() => ({}) as Record<string, unknown>));

export type Place = { name: string; detail: string; lat: number; lon: number; bbox?: [number, number, number, number] };
const geoCache = new Map<string, Place[]>();
let lastGeo = 0;

/**
 * Obce a adresy přes Nominatim (OSMF). Podmínky: jen na výslovné hledání (Enter / tlačítko), žádné
 * našeptávání, max. 1 dotaz za sekundu, uvedení zdroje, musí jít vypnout na dálku (app.config.geocoder).
 */
export async function geocode(q: string): Promise<Place[]> {
  const key = q.trim().toLowerCase();
  if (key.length < 2) return [];
  if (geoCache.has(key)) return geoCache.get(key)!;
  const cfg = await appConfig();
  if (cfg.geocoder === "off") throw new Error("Hledání obcí je dočasně vypnuté.");
  const wait = 1100 - (Date.now() - lastGeo);
  if (wait > 0) await new Promise((r) => setTimeout(r, wait));
  lastGeo = Date.now();
  const url = new URL("https://nominatim.openstreetmap.org/search");
  url.search = new URLSearchParams({
    q, format: "jsonv2", limit: "5", countrycodes: "cz,sk,at,de,pl", "accept-language": "cs", addressdetails: "0",
  }).toString();
  const r = await fetch(url, { headers: { Accept: "application/json" } });
  if (!r.ok) throw new Error("Hledání obcí teď nefunguje, zkuste to za chvíli.");
  const rows = (await r.json()) as { display_name: string; name?: string; lat: string; lon: string; boundingbox?: string[] }[];
  const out = rows.map((x) => {
    const parts = x.display_name.split(", ");
    const b = x.boundingbox?.map(Number);
    return {
      name: x.name || parts[0],
      detail: parts.slice(1, 4).join(", "),
      lat: Number(x.lat),
      lon: Number(x.lon),
      bbox: b && b.length === 4 ? ([b[2], b[0], b[3], b[1]] as [number, number, number, number]) : undefined,
    };
  });
  // bez úředních obvodů („SO ORP …“, „SO POÚ …“) a duplicit jména
  const seen = new Set<string>();
  const clean = out.filter((p) => !/^SO (ORP|POÚ) /.test(p.name) && !seen.has(p.name + p.detail) && seen.add(p.name + p.detail));
  geoCache.set(key, clean);
  return clean;
}

export async function operatorSubmit(
  spotId: string,
  data: Record<string, string | number>,
  contact: { name: string; email: string; role: string; consent: boolean },
  hp: string,
  key: string | null = null,
) {
  return rpc<{ ok: boolean; id?: number; token?: string; verified?: boolean }>("api_operator_submit",
    { p_spot_id: spotId, p_data: data, p_contact: contact, p_hp: hp || null, p_token: key });
}
export function operatorMode(spotId: string, key: string | null) {
  return rpc<{ verified: boolean }>("api_operator_mode", { p_spot_id: spotId, p_token: key });
}

// ---------------------------------------------------------------- oblíbená místa, návrh místa, fotky
export function setFavorite(spotId: string, on: boolean) {
  return rpc<{ ok: boolean }>("api_set_favorite", { p_spot_id: spotId, p_on: on });
}
export function myFavorites() {
  return rpc<SpotListItem[]>("api_my_favorites", {});
}
export function proposeSpot(p: {
  lat: number; lon: number; kind: string; name: string; data: Record<string, string>; note: string; overnight: string;
}) {
  return rpc<{ ok: boolean; id: string }>("api_propose_spot", {
    p_lat: p.lat, p_lon: p.lon, p_kind: p.kind, p_name: p.name, p_data: p.data, p_note: p.note || null, p_overnight: p.overnight,
  });
}
export async function uploadSpotPhoto(spotId: string, blob: Blob): Promise<string> {
  if (!supabase) throw new Error("Chybí nastavení Supabase.");
  const path = `inbox/${spotId}/${crypto.randomUUID()}.jpg`;
  const { error } = await supabase.storage.from("spot-photos").upload(path, blob, { contentType: "image/jpeg", upsert: false });
  if (error) throw new Error("Fotku se nepodařilo nahrát: " + error.message);
  return path;
}
export function addPhoto(spotId: string, path: string, category: string, caption: string) {
  return rpc<{ ok: boolean; id: number }>("api_add_photo", { p_spot_id: spotId, p_path: path, p_category: category, p_caption: caption || null });
}
export type AdminPhoto = { id: number; path: string; category: string; caption: string | null; spot_id: string; spot_name: string | null; author: string; created_at: string };
export const adminPhotos = () => rpc<AdminPhoto[]>("api_admin_photos", {});
export function attachOperatorPhotos(id: number, token: string, photos: { path: string; category: string }[]) {
  return rpc<{ ok: boolean; photos: number }>("api_operator_photos", { p_submission_id: id, p_token: token, p_photos: photos });
}
export async function signedPhotoUrls(paths: string[]): Promise<Record<string, string>> {
  if (!supabase || !paths.length) return {};
  const { data } = await supabase.storage.from("spot-photos").createSignedUrls(paths, 3600);
  return Object.fromEntries((data ?? []).filter((x) => x.signedUrl && x.path).map((x) => [x.path as string, x.signedUrl as string]));
}

// ---------------------------------------------------------------- administrace (role admin)
export type AdminOverview = {
  operator: { id: number; verified?: boolean; spot_id: string; spot_name: string | null; spot_kind: string; data: Record<string, string | number>;
    contact_name: string; contact_email: string; contact_role: string | null; created_at: string;
    photos: { path: string; category: string }[] | null }[];
  proposals: { spot_id: string; name: string | null; spot_kind: string; lat: number; lon: number; note: string | null;
    overnight: string; author: string; created_at: string; [k: string]: unknown }[];
  reports: { id: string; spot_id: string | null; spot_name: string | null; type: string; body: string | null; contact: string | null; created_at: string }[];
  ai: { enabled: boolean; daily_limit: number; model: string; key_set: boolean; key_hint: string | null;
    runs_7d: Record<string, number>; last_run: string | null };
};
export function myProfile() {
  return rpc<{ id: string; role: string; display_name: string | null }>("api_me", {});
}
export function adminOverview() {
  return rpc<AdminOverview>("api_admin_overview", {});
}
export function adminDecide(kind: "operator" | "proposal" | "report" | "photo", id: string, approve: boolean, note?: string) {
  return rpc<{ ok: boolean }>("api_admin_decide", { p_kind: kind, p_id: id, p_approve: approve, p_note: note ?? null });
}
export function adminSetOpenAiKey(key: string) {
  return rpc<{ ok: boolean; key_hint: string }>("api_admin_set_openai_key", { p_key: key });
}
export function adminSetPublicKey(name: "google_maps_key" | "mapillary_token", value: string) {
  return rpc<{ ok: boolean }>("api_admin_set_public_key", { p_name: name, p_value: value });
}
/** Veřejný klíč z konfigurace (Google Maps, Mapillary), nebo null. */
export async function publicKey(name: "google_maps_key" | "mapillary_token"): Promise<string | null> {
  const v = (await appConfig())[name];
  return typeof v === "string" && v ? v : null;
}
export function adminAiSettings(enabled: boolean, dailyLimit: number) {
  return rpc<{ ok: boolean }>("api_admin_ai_settings", { p_enabled: enabled, p_daily_limit: dailyLimit });
}
export function adminStats() {
  return rpc<Record<string, any>>("api_admin_stats", {});
}
export function adminAiRunNow(n = 1) {
  return rpc<{ ok: boolean }>("api_admin_ai_run_now", { p_n: n });
}
export function adminAiRuns() {
  return rpc<{ id: number; spot_id: string; spot_name: string | null; status: string; started_at: string; finished_at: string | null;
    applied: number | null; error: string | null; website: string | null; facts_found: number; web_searches: string | null }[]>("api_admin_ai_runs", { p_limit: 30 });
}
export function adminAiLegality() {
  return rpc<{ queue_id: number; spot_id: string; spot_name: string | null; spot_kind: string; current: string; suggested: string | null;
    confidence: string | null; source_url: string | null; created_at: string }[]>("api_admin_ai_legality", {});
}
export function adminAiLegalityDecide(queueId: number, approve: boolean) {
  return rpc<{ ok: boolean }>("api_admin_ai_legality_decide", { p_queue_id: queueId, p_approve: approve });
}
export function adminFindSpots(q: string) {
  return rpc<{ id: string; name: string | null; spot_kind: string; status: string }[]>("api_admin_find_spots", { p_q: q });
}
export function adminSpotGet(id: string) {
  return rpc<{ id: string; status: string; spot_kind: string; name: string | null; lat: number; lon: number;
    effective: Record<string, any>; overlay: Record<string, any> | null;
    legality: { status: string; basis: string | null; note: string | null; verified_at: string | null } | null }>("api_admin_spot_get", { p_id: id });
}
export function adminSpotSave(id: string, overlay: Record<string, string>, legality: { status: string; note: string; verified: boolean } | null,
  status: string | null, kind: string | null) {
  return rpc<{ ok: boolean }>("api_admin_spot_save", { p_id: id, p_overlay: overlay, p_legality: legality, p_status: status, p_kind: kind });
}
export function adminUsers() {
  return rpc<{ id: string; email: string | null; display_name: string | null; role: string; status: string; created_at: string;
    last_sign_in_at: string | null; reviews: number; verifications: number; proposals: number; favorites: number }[]>("api_admin_users", {});
}
export function adminUserSet(id: string, role: string, status: string) {
  return rpc<{ ok: boolean }>("api_admin_user_set", { p_id: id, p_role: role, p_status: status });
}

// ---------------------------------------------------------------- plán cesty
export function spotsAlong(line: [number, number][], bufferKm: number, f: Filters, signal?: AbortSignal) {
  return rpc<{ items: SpotListItem[]; route_km: number }>("api_spots_along", {
    p_line: line, p_buffer_km: bufferKm, ...common(f), p_limit: 400,
  }, signal);
}
export type TripEnd = { label: string; lon: number; lat: number };
export function saveTrip(p: { id: string | null; name: string; from: TripEnd | null; to: TripEnd | null; line: [number, number][];
  km: number; minutes: number; byVehicle: boolean; bufferKm: number; stops: string[] }) {
  return rpc<{ ok: boolean; id: string }>("api_save_trip", {
    p_id: p.id, p_name: p.name, p_from: p.from ?? {}, p_to: p.to ?? {}, p_line: p.line, p_km: p.km, p_minutes: p.minutes,
    p_by_vehicle: p.byVehicle, p_buffer_km: p.bufferKm, p_stops: p.stops,
  });
}
export function myTrips() {
  return rpc<{ id: string; name: string; from_label: string | null; to_label: string | null; route_km: number; minutes: number;
    updated_at: string; stops: number }[]>("api_my_trips", {});
}
export function tripGet(id: string) {
  return rpc<{ id: string; name: string; route_km: number; minutes: number; by_vehicle: boolean; buffer_km: number;
    from: TripEnd; to: TripEnd; coords: [number, number][]; stops: SpotListItem[] }>("api_trip_get", { p_id: id });
}
export function deleteTrip(id: string) {
  return rpc<{ ok: boolean }>("api_delete_trip", { p_id: id });
}

// ---------------------------------------------------------------- našeptávač obcí (vlastní tabulka z OSM)
export const rpcPublic = rpc;
const PLACE_KIND: Record<string, string> = { city: "město", town: "město", village: "obec", hamlet: "osada", suburb: "část obce" };
export async function findPlaces(q: string, signal?: AbortSignal): Promise<Place[]> {
  const r = await rpc<{ name: string; place: string; county: string | null; lat: number; lon: number }[]>(
    "api_find_places", { p_q: q, p_limit: 6 }, signal);
  return r.map((x) => ({ name: x.name, detail: [PLACE_KIND[x.place] ?? x.place, x.county].filter(Boolean).join(" · "), lat: x.lat, lon: x.lon }));
}
export function shareTrip(id: string, on = true) {
  return rpc<{ ok: boolean; token: string | null }>("api_share_trip", { p_id: id, p_on: on });
}
export function sharedTrip(token: string) {
  return rpc<{ name: string; route_km: number; minutes: number; by_vehicle: boolean; buffer_km: number;
    from: TripEnd; to: TripEnd; coords: [number, number][]; stops: SpotListItem[] }>("api_shared_trip", { p_token: token });
}
/** Sdílení: systémový dialog (mobil), jinak zkopírovat do schránky. Vrací, co se stalo. */
export async function shareLink(title: string, url: string): Promise<"shared" | "copied" | "failed"> {
  try {
    if (navigator.share) { await navigator.share({ title, url }); return "shared"; }
  } catch (e) {
    if ((e as Error).name === "AbortError") return "failed";
  }
  try { await navigator.clipboard.writeText(url); return "copied"; } catch { return "failed"; }
}
