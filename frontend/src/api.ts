import type { Alternative, Filters, SpotDetail, SpotListItem, Vehicle } from "./types";

const BASE = import.meta.env.VITE_API_URL ?? "";

function vehicleParams(p: URLSearchParams, v: Vehicle | null) {
  if (!v) return;
  p.set("veh_type", v.type);
  if (v.length) p.set("veh_length", String(v.length));
  if (v.type === "car_trailer" && v.trailer_length) p.set("trailer_length", String(v.trailer_length));
  if (v.height) p.set("veh_height", String(v.height));
  if (v.width) p.set("veh_width", String(v.width));
  if (v.weight) p.set("veh_weight", String(v.weight));
}

async function get<T>(path: string, p: URLSearchParams, signal?: AbortSignal): Promise<T> {
  const r = await fetch(`${BASE}${path}?${p}`, { signal });
  if (!r.ok) {
    let msg = `Chyba ${r.status}`;
    try {
      const body = await r.json();
      if (typeof body.detail === "string") msg = body.detail;
    } catch {
      /* ignore */
    }
    throw new Error(msg);
  }
  return r.json();
}

export function searchSpots(
  bbox: [number, number, number, number],
  f: Filters,
  signal?: AbortSignal,
) {
  const p = new URLSearchParams();
  p.set("bbox", bbox.map((n) => n.toFixed(5)).join(","));
  if (f.services.length) p.set("services", f.services.join(","));
  p.set("legality", f.legality);
  if (f.showForbidden) p.set("show_forbidden", "true");
  if (f.strictFit) p.set("fit", "strict");
  vehicleParams(p, f.vehicle);
  p.set("limit", "500");
  return get<{ items: SpotListItem[]; has_more: boolean }>("/v1/spots", p, signal);
}

export function nearSpots(lat: number, lon: number, radiusKm: number, f: Filters, signal?: AbortSignal) {
  const p = new URLSearchParams({ lat: String(lat), lon: String(lon), radius_km: String(radiusKm) });
  if (f.services.length) p.set("services", f.services.join(","));
  p.set("legality", f.legality);
  if (f.strictFit) p.set("fit", "strict");
  vehicleParams(p, f.vehicle);
  return get<{ items: SpotListItem[] }>("/v1/spots", p, signal);
}

export function spotDetail(id: string, v: Vehicle | null) {
  const p = new URLSearchParams();
  vehicleParams(p, v);
  return get<SpotDetail>(`/v1/spots/${id}`, p);
}

export function planB(id: string, f: Filters, radiusKm: number) {
  const p = new URLSearchParams({ radius_km: String(radiusKm) });
  if (f.services.length) p.set("services", f.services.join(","));
  vehicleParams(p, f.vehicle);
  return get<{ items: Alternative[]; message: string | null }>(`/v1/spots/${id}/alternatives`, p);
}
