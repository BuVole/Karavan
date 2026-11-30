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
