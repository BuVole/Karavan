import { Camera, ChevronDown, ExternalLink, Route } from "lucide-react";
import { createElement, useEffect, useRef, useState } from "react";
import { publicKey } from "../api";

function dist(a: number, b: number, c: number, d: number) {
  const R = 6371000, r = Math.PI / 180;
  const x = (d - b) * r * Math.cos(((a + c) / 2) * r), y = (c - a) * r;
  return Math.round(Math.sqrt(x * x + y * y) * R);
}

type Mly = { id: string; thumb_1024_url?: string; captured_at?: number; creator?: { username?: string }; computed_geometry?: { coordinates: [number, number] } };

/** Pohled z ulice: komunitní fotky Mapillary (CC BY-SA 4.0) do zhruba 150 m. Hodí se na vjezd, příjezd, mosty, značky. */
export function MapillarySection({ lat, lon }: { lat: number; lon: number }) {
  const [items, setItems] = useState<(Mly & { m: number })[] | null>(null);
  useEffect(() => {
    const ac = new AbortController();
    (async () => {
      const token = await publicKey("mapillary_token");
      if (!token) return setItems([]);
      const d = 0.0015, dl = d / Math.cos((lat * Math.PI) / 180);
      const u = new URL("https://graph.mapillary.com/images");
      u.search = new URLSearchParams({
        access_token: token, limit: "60",
        fields: "id,thumb_1024_url,captured_at,creator,computed_geometry",
        bbox: [lon - dl, lat - d, lon + dl, lat + d].map((x) => x.toFixed(6)).join(","),
      }).toString();
      const j = await fetch(u, { signal: ac.signal }).then((r) => r.json());
      const all = ((j?.data ?? []) as Mly[])
        .filter((x) => x.thumb_1024_url && x.computed_geometry)
        .map((x) => ({ ...x, m: dist(lat, lon, x.computed_geometry!.coordinates[1], x.computed_geometry!.coordinates[0]) }))
        .sort((a, b) => a.m - b.m);
      // rozprostřít: nebrat šest snímků z jednoho místa po sobě
      const pick: typeof all = [];
      for (const x of all) if (pick.every((p) => Math.abs(p.m - x.m) > 12 || p.creator?.username !== x.creator?.username)) pick.push(x);
      setItems(pick.slice(0, 6));
    })().catch(() => setItems([]));
    return () => ac.abort();
  }, [lat, lon]);
  if (!items?.length) return null;
  return (
    <details className="veh-box street-box">
      <summary>
        <span className="veh-box-ic"><Route size={16} /></span>
        <span className="veh-box-txt">
          <small>Příjezd z ulice · Mapillary</small>
          <b>{items.length === 1 ? "1 snímek" : items.length < 5 ? `${items.length} snímky` : `${items.length} snímků`} do 150 m</b>
          <small className="veh-box-fit">Jak široký je příjezd, mosty, značky</small>
        </span>
        <ChevronDown size={18} className="veh-box-chev" />
      </summary>
      <div className="veh-box-body street-body">
        <div className="photos">
          {items.map((x) => (
            <a key={x.id} href={`https://www.mapillary.com/app/?pKey=${x.id}&focus=photo`} target="_blank" rel="noopener" className="photo">
              <img src={x.thumb_1024_url} alt="Snímek z ulice" loading="lazy" />
              <span className="photo-cap">{x.m} m · {x.creator?.username ?? "Mapillary"}{x.captured_at ? ` · ${new Date(x.captured_at).getFullYear()}` : ""}</span>
            </a>
          ))}
        </div>
        <small className="muted">Snímky z ulice od komunity Mapillary, licence CC BY-SA 4.0. Klepnutím otevřete prohlížení a můžete se projít po příjezdové cestě.</small>
      </div>
    </details>
  );
}

let gmapsLoading: Promise<void> | null = null;
/** Oficiální zavaděč Google Maps JS (bootstrap loader), načte se až po kliknutí. */
function loadGoogle(key: string) {
  if (gmapsLoading) return gmapsLoading;
  gmapsLoading = new Promise<void>((resolve, reject) => {
    const w = window as unknown as { google?: { maps?: { importLibrary?: unknown } } };
    if (w.google?.maps?.importLibrary) return resolve();
    const cb = "__gmapsReady" + Math.random().toString(36).slice(2);
    (window as unknown as Record<string, unknown>)[cb] = () => resolve();
    const s = document.createElement("script");
    s.src = `https://maps.googleapis.com/maps/api/js?key=${encodeURIComponent(key)}&v=weekly&loading=async&language=cs&region=CZ&callback=${cb}`;
    s.async = true;
    s.onerror = () => { gmapsLoading = null; reject(new Error("Google Maps se nenačetly")); };
    document.head.appendChild(s);
  });
  return gmapsLoading;
}

/** Tlačítko „Další fotografie z Googlu“: komponenta Places UI Kit se načte až po kliknutí (kvůli nákladům).
 *  Fotky ani recenze neukládáme, jen je zobrazí oficiální komponenta Googlu. */
export function GooglePhotosButton({ lat, lon, name }: { lat: number; lon: number; name?: string | null }) {
  const [key, setKey] = useState<string | null>(null);
  const [state, setState] = useState<"idle" | "loading" | "shown" | "none" | "error">("idle");
  const box = useRef<HTMLDivElement>(null);
  useEffect(() => { publicKey("google_maps_key").then(setKey); }, []);
  useEffect(() => { setState("idle"); }, [lat, lon]);
  if (!key || !name) return null;

  const open = async () => {
    setState("loading");
    try {
      await loadGoogle(key);
      const g = (window as any).google.maps;
      await g.importLibrary("places");
      const host = box.current!;
      host.innerHTML = "";
      const search = document.createElement("gmp-place-search") as any;
      search.style.display = "none";
      const req = document.createElement("gmp-place-text-search-request") as any;
      req.textQuery = name;
      req.locationBias = { center: { lat, lng: lon }, radius: 400 };
      req.maxResultCount = 3;
      search.appendChild(document.createElement("gmp-place-all-content"));
      search.appendChild(req);
      host.appendChild(search);
      search.addEventListener("gmp-load", () => {
        const best = (search.places ?? [])
          .map((p: any) => ({ p, m: p.location ? dist(lat, lon, p.location.lat(), p.location.lng()) : 99999 }))
          .sort((a: any, b: any) => a.m - b.m)[0];
        // jen když Google našel stejné místo (do 400 m), jinak bychom ukazovali cizí provozovnu
        if (!best || best.m > 400) { setState("none"); return; }
        const det = document.createElement("gmp-place-details") as any;
        const preq = document.createElement("gmp-place-details-place-request") as any;
        preq.place = best.p;
        det.appendChild(preq);
        const cfg = document.createElement("gmp-place-content-config");
        for (const t of ["gmp-place-media", "gmp-place-rating", "gmp-place-reviews"]) {
          const el = document.createElement(t);
          if (t === "gmp-place-media") el.setAttribute("lightbox-preferred", "");
          cfg.appendChild(el);
        }
        det.appendChild(cfg);
        host.appendChild(det);
        setState("shown");
      }, { once: true });
      search.addEventListener("gmp-error", () => setState("error"), { once: true });
    } catch {
      setState("error");
    }
  };

  return (
    <section className="gphotos">
      {state !== "shown" && (
        <button className="btn" onClick={open} disabled={state === "loading"}>
          <Camera size={16} /> {state === "loading" ? "Načítám…" : "Další fotografie z Googlu"}
        </button>
      )}
      {state === "none" && <p className="muted small">Google toto místo v okolí nenašel.</p>}
      {state === "error" && <p className="muted small">Fotky z Googlu se teď nepodařilo načíst.</p>}
      {createElement("div", { ref: box, className: "gplace" })}
      {state === "shown" && (
        <p className="muted small src-note">Fotky a hodnocení zobrazuje přímo Google. Stání je neukládá. <a href={`https://www.google.com/maps/search/?api=1&query=${lat},${lon}`} target="_blank" rel="noopener">Otevřít v Mapách Google <ExternalLink size={12} /></a></p>
      )}
    </section>
  );
}
