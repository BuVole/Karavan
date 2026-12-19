// Offline režim: mapové dlaždice po krajích + data všech míst ČR v telefonu (IndexedDB).
// Dlaždice se berou z našeho cz.pmtiles po kouscích (HTTP range), takže netřeba další hosting.
import { PMTiles } from "pmtiles";
import { rpcPublic } from "./api";
import type { Filters, SpotDetail, SpotListItem } from "./types";

export const PMTILES_URL = import.meta.env.VITE_PMTILES_URL as string | undefined;
const MAXZ = 13;
const AVG_TILE_KB = 40; // odhad pro zobrazení velikosti před stažením

export type Region = { id: string; name: string; bbox: [number, number, number, number] };
export const REGIONS: Region[] = [
  { id: "praha", name: "Praha", bbox: [14.22, 49.94, 14.71, 50.18] },
  { id: "stc", name: "Středočeský", bbox: [13.40, 49.52, 15.53, 50.63] },
  { id: "jhc", name: "Jihočeský", bbox: [13.50, 48.55, 15.60, 49.62] },
  { id: "plk", name: "Plzeňský", bbox: [12.40, 49.05, 13.85, 50.10] },
  { id: "kvk", name: "Karlovarský", bbox: [12.09, 49.93, 13.30, 50.47] },
  { id: "ulk", name: "Ústecký", bbox: [13.00, 50.15, 14.80, 51.06] },
  { id: "lbk", name: "Liberecký", bbox: [14.40, 50.48, 15.50, 51.03] },
  { id: "hkk", name: "Královéhradecký", bbox: [15.20, 49.95, 16.60, 50.78] },
  { id: "pak", name: "Pardubický", bbox: [15.35, 49.45, 16.85, 50.20] },
  { id: "vys", name: "Vysočina", bbox: [14.90, 49.00, 16.40, 49.85] },
  { id: "jhm", name: "Jihomoravský", bbox: [15.55, 48.55, 17.65, 49.65] },
  { id: "olk", name: "Olomoucký", bbox: [16.65, 49.25, 17.85, 50.45] },
  { id: "zlk", name: "Zlínský", bbox: [17.10, 48.85, 18.45, 49.55] },
  { id: "msk", name: "Moravskoslezský", bbox: [17.10, 49.40, 18.86, 50.35] },
];
const CZ: [number, number, number, number] = [12.09, 48.55, 18.86, 51.06];

// ---------------------------------------------------------------- IndexedDB
const DB = "stani-offline";
let dbp: Promise<IDBDatabase> | null = null;
function db(): Promise<IDBDatabase> {
  dbp ??= new Promise((res, rej) => {
    const r = indexedDB.open(DB, 1);
    r.onupgradeneeded = () => {
      const d = r.result;
      d.createObjectStore("tiles");
      d.createObjectStore("packs");
      d.createObjectStore("data");
    };
    r.onsuccess = () => res(r.result);
    r.onerror = () => rej(r.error);
  });
  return dbp;
}
async function idb<T>(store: string, mode: IDBTransactionMode, fn: (s: IDBObjectStore) => IDBRequest | void): Promise<T> {
  const d = await db();
  return new Promise((res, rej) => {
    const tx = d.transaction(store, mode);
    const req = fn(tx.objectStore(store));
    tx.oncomplete = () => res((req ? (req as IDBRequest).result : undefined) as T);
    tx.onerror = () => rej(tx.error);
    tx.onabort = () => rej(tx.error ?? new Error("Zápis do úložiště se nepovedl (plné úložiště?)"));
  });
}
const get = <T>(store: string, key: string) => idb<T | undefined>(store, "readonly", (s) => s.get(key));
const put = (store: string, key: string, v: unknown) => idb<void>(store, "readwrite", (s) => { s.put(v, key); });

// ---------------------------------------------------------------- dlaždice
function lon2x(lon: number, z: number) { return Math.floor(((lon + 180) / 360) * 2 ** z); }
function lat2y(lat: number, z: number) {
  const r = (lat * Math.PI) / 180;
  return Math.floor(((1 - Math.log(Math.tan(r) + 1 / Math.cos(r)) / Math.PI) / 2) * 2 ** z);
}
export function tileKeys(bbox: [number, number, number, number], minz = 0, maxz = MAXZ): string[] {
  const out: string[] = [];
  for (let z = minz; z <= maxz; z++) {
    const [x0, x1] = [lon2x(bbox[0], z), lon2x(bbox[2], z)];
    const [y0, y1] = [lat2y(bbox[3], z), lat2y(bbox[1], z)];
    for (let x = x0; x <= x1; x++) for (let y = y0; y <= y1; y++) out.push(`${z}/${x}/${y}`);
  }
  return out;
}
/** klíče regionu: celá ČR do z8 (malé, potřeba pro přehled) + kraj z9–13 */
export function regionKeys(r: Region) {
  return [...new Set([...tileKeys(CZ, 0, 8), ...tileKeys(r.bbox, 9, MAXZ)])];
}
export const estimateMb = (r: Region) => Math.round((regionKeys(r).length * AVG_TILE_KB) / 1024);

export function getTile(key: string) {
  return get<ArrayBuffer>("tiles", key);
}

export type PackInfo = { id: string; tiles: number; bytes: number; at: string };
export async function packs(): Promise<Record<string, PackInfo>> {
  const d = await db();
  return new Promise((res, rej) => {
    const out: Record<string, PackInfo> = {};
    const tx = d.transaction("packs", "readonly");
    const c = tx.objectStore("packs").openCursor();
    c.onsuccess = () => {
      const cur = c.result;
      if (cur) { out[cur.key as string] = cur.value; cur.continue(); }
    };
    tx.oncomplete = () => res(out);
    tx.onerror = () => rej(tx.error);
  });
}

let pm: PMTiles | null = null;
const source = () => (pm ??= new PMTiles(PMTILES_URL!));

/** Stáhne region (mapa + data míst). onProgress(hotovo, celkem). Lze přerušit signálem. */
export async function downloadRegion(r: Region, onProgress: (done: number, total: number) => void, signal: AbortSignal) {
  if (!PMTILES_URL) throw new Error("Mapový podklad není nastavený.");
  try { await navigator.storage?.persist?.(); } catch { /* nevadí */ }
  const keys = regionKeys(r);
  let done = 0, bytes = 0;
  const queue = [...keys];
  const worker = async () => {
    while (queue.length) {
      if (signal.aborted) throw new DOMException("Zrušeno", "AbortError");
      const k = queue.shift()!;
      if (!(await getTile(k))) {
        const [z, x, y] = k.split("/").map(Number);
        let res;
        for (let a = 0; a < 3; a++) {
          try { res = await source().getZxy(z, x, y, signal); break; } catch (e) {
            if (signal.aborted) throw e;
            await new Promise((ok) => setTimeout(ok, 800 * (a + 1)));
          }
        }
        // prázdná dlaždice (moře/mimo) se uloží jako 0 bajtů, ať ji offline neshledáváme
        const buf = res?.data ?? new ArrayBuffer(0);
        bytes += buf.byteLength;
        await put("tiles", k, buf);
      }
      onProgress(++done, keys.length);
    }
  };
  await Promise.all(Array.from({ length: 6 }, worker));
  await updateData();
  await prefetchStyleAssets();
  await put("packs", r.id, { id: r.id, tiles: keys.length, bytes, at: new Date().toISOString() } satisfies PackInfo);
}

export async function removeRegion(id: string) {
  const all = await packs();
  const keep = new Set<string>();
  for (const p of Object.keys(all)) if (p !== id) {
    const rr = REGIONS.find((x) => x.id === p);
    if (rr) regionKeys(rr).forEach((k) => keep.add(k));
  }
  const r = REGIONS.find((x) => x.id === id);
  if (r) {
    const del = regionKeys(r).filter((k) => !keep.has(k));
    for (let i = 0; i < del.length; i += 500) {
      const chunk = del.slice(i, i + 500);
      await idb("tiles", "readwrite", (s) => { chunk.forEach((k) => s.delete(k)); });
    }
  }
  await idb("packs", "readwrite", (s) => { s.delete(id); });
  if (Object.keys(all).length <= 1) await idb("data", "readwrite", (s) => { s.delete("spots"); });
}

/** písma a ikony podkladu do mezipaměti service workeru (runtime cache) */
async function prefetchStyleAssets() {
  const fonts = ["Noto Sans Regular", "Noto Sans Medium", "Noto Sans Italic"];
  const ranges = ["0-255", "256-511", "8192-8447"];
  const base = "https://protomaps.github.io/basemaps-assets";
  const urls = [
    ...fonts.flatMap((f) => ranges.map((r) => `${base}/fonts/${encodeURIComponent(f)}/${r}.pbf`)),
    ...["light", "dark"].flatMap((t) => ["", "@2x"].flatMap((s) => [`${base}/sprites/v4/${t}${s}.json`, `${base}/sprites/v4/${t}${s}.png`])),
  ];
  await Promise.all(urls.map((u) => fetch(u).catch(() => null)));
}

// ---------------------------------------------------------------- data míst
type Item = SpotDetail & { year_round?: boolean };
let mem: { at: string; items: Item[] } | null = null;

export async function updateData() {
  const r = await rpcPublic<{ generated_at?: string; items: Item[] }>("api_offline_pack", {});
  mem = { at: r.generated_at ?? new Date().toISOString(), items: r.items };
  await put("data", "spots", mem);
}
export async function localData() {
  mem ??= (await get<{ at: string; items: Item[] }>("data", "spots")) ?? null;
  return mem;
}

const svcOk = (v?: string) => v === "yes" || v === "customers_only";
const LEG: Record<string, string[]> = {
  allowed: ["overnight_allowed", "osm_hint"],
  allowed_or_unknown: ["overnight_allowed", "osm_hint", "unknown"],
  all: ["overnight_allowed", "osm_hint", "unknown", "day_only"],
};
function fit(s: Item, v: Filters["vehicle"]): 0 | 1 | 2 {
  if (!v) return 1;
  const len = v.type === "car_trailer" ? (v.length ?? 0) + (v.trailer_length ?? 0) || undefined : v.length;
  const h = v.height, w = v.width, wt = v.weight;
  if (len == null && h == null && w == null && wt == null && !["car_trailer", "motorhome", "van"].includes(v.type)) return 1;
  const over = (val?: number, max?: number | null) => val != null && max != null && Number(max) < val;
  if (over(len, s.max_length_m) || over(h, s.max_height_m) || over(w, s.max_width_m) || over(wt, s.max_weight_t)
    || (v.type === "car_trailer" && s.allows_caravan === "no") || (["motorhome", "van"].includes(v.type) && s.allows_motorhome === "no")) return 0;
  const unk = (val?: number, max?: number | null) => val != null && max == null;
  if (unk(len, s.max_length_m) || unk(h, s.max_height_m) || unk(w, s.max_width_m) || unk(wt, s.max_weight_t)
    || (v.type === "car_trailer" && s.allows_caravan === "unknown") || (["motorhome", "van"].includes(v.type) && s.allows_motorhome === "unknown")) return 1;
  return 2;
}

/** Stejné filtry jako server, jen nad daty v telefonu. */
export async function localSearch(bbox: [number, number, number, number], f: Filters): Promise<SpotListItem[] | null> {
  const d = await localData();
  if (!d) return null;
  const allowed = new Set([...(LEG[f.legality] ?? LEG.allowed_or_unknown), ...(f.showForbidden ? ["forbidden"] : [])]);
  const ex = f.extra ?? [];
  const out: SpotListItem[] = [];
  for (const s of d.items) {
    if (s.lon < bbox[0] || s.lon > bbox[2] || s.lat < bbox[1] || s.lat > bbox[3]) continue;
    if (!allowed.has(s.legality_display)) continue;
    if (f.services.includes("water") && !svcOk(s.water)) continue;
    if (f.services.includes("dump_station") && !svcOk(s.dump_station)) continue;
    if (f.services.includes("electricity") && !svcOk(s.electricity)) continue;
    if (f.services.includes("laundry") && !svcOk(s.laundry)) continue;
    if (f.services.includes("sanitary") && !svcOk(s.toilets) && !svcOk(s.showers)) continue;
    if (ex.includes("free") && s.fee !== "free") continue;
    if (ex.includes("pets") && (s as unknown as { pets?: string }).pets !== "yes") continue;
    if (ex.includes("year_round") && !s.year_round) continue;
    const vf = fit(s, f.vehicle);
    if (vf < (f.strictFit ? 2 : 1)) continue;
    out.push({ ...s, vehicle_fit: vf, distance_m: null });
    if (out.length >= 500) break;
  }
  return out;
}

export async function localDetail(id: string): Promise<SpotDetail | null> {
  const d = await localData();
  const s = d?.items.find((x) => x.id === id);
  if (!s) return null;
  return { ...s, reviews: s.reviews ?? [], occupancy_24h: s.occupancy_24h ?? [], safety_12m: s.safety_12m ?? [],
    sources: s.sources ?? [], rules: s.rules ?? null,
    disclaimer: "Offline data z telefonu. Před přespáním zkontrolujte značky a pravidla místa." };
}

// ---------------------------------------------------------------- MapLibre: dlaždice nejdřív z telefonu
type Proto = (params: { url: string }, ac: AbortController) => Promise<{ data: unknown }>;
export function offlineFirst(inner: Proto): Proto {
  return async (params, ac) => {
    const m = params.url.match(/\/(\d+)\/(\d+)\/(\d+)$/);
    if (m) {
      const t = await getTile(`${m[1]}/${m[2]}/${m[3]}`).catch(() => undefined);
      if (t) return { data: new Uint8Array(t) };
      if (!navigator.onLine) return { data: new Uint8Array(0) };
      return inner(params, ac);
    }
    // TileJSON: online ze serveru a uložit; offline z úložiště
    try {
      const r = await inner(params, ac);
      put("data", "tilejson", r.data).catch(() => {});
      return r;
    } catch (e) {
      const tj = await get("data", "tilejson");
      if (tj) return { data: tj };
      throw e;
    }
  };
}

export async function storageInfo() {
  try {
    const e = await navigator.storage?.estimate?.();
    const persisted = await navigator.storage?.persisted?.();
    return { usedMb: Math.round((e?.usage ?? 0) / 1048576), quotaMb: Math.round((e?.quota ?? 0) / 1048576), persisted: !!persisted };
  } catch {
    return null;
  }
}
