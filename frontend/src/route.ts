// Výpočet trasy pro obytný vůz / soupravu podle rozměrů (Valhalla, profil "truck").
// Veřejný server FOSSGIS (valhalla1.openstreetmap.de) – férové používání, jen na kliknutí, s uvedením zdroje.
// Vypínač: app.config.router = "off".
import { appConfig } from "./api";
import type { Vehicle } from "./types";

export type LonLat = [number, number];
export interface Route {
  coords: LonLat[];
  km: number;
  minutes: number;
  byVehicle: boolean; // počítáno s rozměry vozu
  warnings: string[];
}

/** Dekódování polyline s přesností 6 (Valhalla). */
function decode(str: string, precision = 6): LonLat[] {
  const f = 10 ** precision;
  const out: LonLat[] = [];
  let i = 0, lat = 0, lon = 0;
  while (i < str.length) {
    for (const which of [0, 1]) {
      let shift = 0, res = 0, b: number;
      do {
        b = str.charCodeAt(i++) - 63;
        res |= (b & 0x1f) << shift;
        shift += 5;
      } while (b >= 0x20);
      const d = res & 1 ? ~(res >> 1) : res >> 1;
      if (which === 0) lat += d;
      else lon += d;
    }
    out.push([lon / f, lat / f]);
  }
  return out;
}

/** Douglas–Peucker; tolerance ve stupních. */
export function simplify(pts: LonLat[], tol: number): LonLat[] {
  if (pts.length < 3) return pts;
  const keep = new Uint8Array(pts.length);
  keep[0] = keep[pts.length - 1] = 1;
  const stack: [number, number][] = [[0, pts.length - 1]];
  while (stack.length) {
    const [a, b] = stack.pop()!;
    const [x1, y1] = pts[a], [x2, y2] = pts[b];
    const dx = x2 - x1, dy = y2 - y1, len = dx * dx + dy * dy || 1e-12;
    let best = -1, bi = -1;
    for (let i = a + 1; i < b; i++) {
      const [x, y] = pts[i];
      const t = Math.max(0, Math.min(1, ((x - x1) * dx + (y - y1) * dy) / len));
      const ex = x1 + t * dx - x, ey = y1 + t * dy - y;
      const d = ex * ex + ey * ey;
      if (d > best) { best = d; bi = i; }
    }
    if (best > tol * tol) {
      keep[bi] = 1;
      stack.push([a, bi], [bi, b]);
    }
  }
  return pts.filter((_, i) => keep[i]);
}

/** Linie pro dotaz na místa podél trasy: max ~500 bodů. */
export function forQuery(coords: LonLat[]): LonLat[] {
  let tol = 0.0005;
  let s = simplify(coords, tol);
  while (s.length > 500) {
    tol *= 2;
    s = simplify(coords, tol);
  }
  return s.map(([x, y]) => [Math.round(x * 1e5) / 1e5, Math.round(y * 1e5) / 1e5]);
}

export async function computeRoute(from: LonLat, to: LonLat, v: Vehicle | null): Promise<Route> {
  const cfg = await appConfig();
  if (cfg.router === "off") throw new Error("Plánování trasy je dočasně vypnuté.");
  const hasDims = !!(v && (v.height || v.weight || v.width || v.length));
  const totalLen = v ? (v.length ?? 0) + (v.type === "car_trailer" ? v.trailer_length ?? 0 : 0) : 0;
  const body = {
    locations: [{ lon: from[0], lat: from[1] }, { lon: to[0], lat: to[1] }],
    costing: hasDims ? "truck" : "auto",
    costing_options: hasDims
      ? {
          truck: {
            height: v!.height ?? 3.0,
            width: v!.width ?? 2.3,
            length: totalLen || 7,
            weight: v!.weight ?? 3.5,
            axle_load: Math.min(10, Math.max(1, (v!.weight ?? 3.5) / 2)),
            hazmat: false,
            // obytňák není kamion: nevyhýbat se okreskám zbytečně
            use_truck_route: 0,
          },
        }
      : {},
    units: "kilometers",
    language: "cs-CZ",
    directions_type: "none",
  };
  const r = await fetch("https://valhalla1.openstreetmap.de/route", {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify(body),
  });
  const j = await r.json().catch(() => ({}));
  if (!r.ok || !j.trip) {
    const msg = String(j.error ?? "");
    if (/No path could be found|Path distance exceeds/i.test(msg))
      throw new Error("Trasu se nepodařilo najít. Zkuste jiný cíl, nebo zkontrolujte rozměry vozu.");
    if (r.status === 429) throw new Error("Služba pro trasy je teď přetížená. Zkuste to za chvíli.");
    throw new Error("Trasu se teď nepodařilo spočítat. Zkuste to za chvíli.");
  }
  const coords = j.trip.legs.flatMap((l: { shape: string }) => decode(l.shape));
  return {
    coords,
    km: Math.round(j.trip.summary.length * 10) / 10,
    minutes: Math.round(j.trip.summary.time / 60),
    byVehicle: hasDims,
    warnings: (j.trip.warnings ?? []).map((w: { text?: string }) => w.text ?? "").filter(Boolean),
  };
}
