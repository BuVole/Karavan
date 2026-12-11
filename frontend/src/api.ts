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
