import { useEffect, useState } from "react";
import { ArrowDownUp, LocateFixed, Navigation, Route as RouteIcon, Save, Share2, X } from "lucide-react";
import { findPlaces, geocode, type Place, type TripEnd } from "../api";
import { spotTitle } from "../labels";
import { computeRoute, type LonLat, type Route } from "../route";
import type { SpotListItem, Vehicle } from "../types";

/** Plán cesty: odkud → kam, trasa podle rozměrů vozu, místa podél ní. */
type Pt = { label: string; at: LonLat } | null;

function PlaceInput({ label, value, onPick, me }: {
  label: string; value: Pt; onPick: (p: Pt) => void; me: { lat: number; lon: number } | null;
}) {
  const [q, setQ] = useState(value?.label ?? "");
  const [hits, setHits] = useState<Place[]>([]);
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState<string | null>(null);
  const [typing, setTyping] = useState(false);
  // našeptávač obcí při psaní (vlastní data, ne Nominatim)
  useEffect(() => {
    if (!typing || value || q.trim().length < 2) return;
    const ac = new AbortController();
    const h = setTimeout(() => findPlaces(q.trim(), ac.signal).then(setHits, () => {}), 200);
    return () => { ac.abort(); clearTimeout(h); };
  }, [q, typing, value]);
  const find = async () => {
    setErr(null);
    setBusy(true);
    try {
      const r = await geocode(q);
      setHits(r);
      if (!r.length) setErr("Nic nenalezeno.");
    } catch (e) {
      setErr((e as Error).message);
    } finally {
      setBusy(false);
    }
  };
  return (
    <div className="rp-field">
      <small>{label}</small>
      <div className="rp-input">
        <input value={value ? value.label : q} placeholder="Začněte psát obec…"
          onChange={(e) => { setQ(e.target.value); setTyping(true); if (value) onPick(null); if (e.target.value.trim().length < 2) setHits([]); }}
          onKeyDown={(e) => { if (e.key === "Enter") { e.preventDefault(); find(); } }} />
        {me && !value && (
          <button type="button" className="icon-btn sm" title="Moje poloha" aria-label="Moje poloha"
            onClick={() => onPick({ label: "Moje poloha", at: [me.lon, me.lat] })}><LocateFixed size={16} /></button>
        )}
        {value && <button type="button" className="icon-btn sm" aria-label="Smazat" onClick={() => { onPick(null); setQ(""); }}><X size={16} /></button>}
      </div>
      {busy && <small className="muted">Hledám…</small>}
      {err && <small className="error">{err}</small>}
      {hits.length > 0 && !value && (
        <ul className="rp-hits">
          {hits.map((h, i) => (
            <li key={i}><button type="button" onClick={() => { onPick({ label: h.name, at: [h.lon, h.lat] }); setHits([]); setTyping(false); }}>
              <b>{h.name}</b> <small className="muted">{h.detail}</small></button></li>
          ))}
        </ul>
      )}
    </div>
  );
}

interface Props {
  vehicle: Vehicle | null;
  me: { lat: number; lon: number } | null;
  route: Route | null;
  buffer: number;
  count: number | null;
  onRoute: (r: Route | null, from: TripEnd | null, to: TripEnd | null) => void;
  ends: { from: TripEnd | null; to: TripEnd | null };
  stops: SpotListItem[];
  onRemoveStop: (id: string) => void;
  onOpenStop: (s: SpotListItem) => void;
  tripName: string | null;
  onSave: (name: string) => Promise<void>;
  onShare?: () => Promise<void>;
  onBuffer: (km: number) => void;
  onClose: () => void;
  onEditVehicle: () => void;
}

const dur = (m: number) => (m >= 60 ? `${Math.floor(m / 60)} h ${m % 60} min` : `${m} min`);
const cs = (n?: number) => (n == null ? "?" : String(n).replace(".", ","));

export default function RoutePanel({ vehicle, me, route, buffer, count, onRoute, onBuffer, onClose, onEditVehicle,
  ends, stops, onRemoveStop, onOpenStop, tripName, onSave, onShare }: Props) {
  const toPt = (e: TripEnd | null): Pt => (e && e.lon != null ? { label: e.label, at: [e.lon, e.lat] } : null);
  const [from, setFrom] = useState<Pt>(toPt(ends.from) ?? (me ? { label: "Moje poloha", at: [me.lon, me.lat] } : null));
  const [to, setTo] = useState<Pt>(toPt(ends.to));
  const [name, setName] = useState<string | null>(null);
  const [saving, setSaving] = useState(false);
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState<string | null>(null);
  const [open, setOpen] = useState(!route);
  // na mobilu po výpočtu panel sbalit, ať je vidět mapa
  const narrow = typeof window !== "undefined" && window.matchMedia("(max-width: 700px)").matches;
  const [mini, setMini] = useState(!!route && narrow);

  const go = async () => {
    if (!from || !to) return;
    setBusy(true);
    setErr(null);
    try {
      if (narrow) setMini(true);
      onRoute(await computeRoute(from.at, to.at, vehicle),
        { label: from.label, lon: from.at[0], lat: from.at[1] }, { label: to.label, lon: to.at[0], lat: to.at[1] });
      setOpen(false);
    } catch (e) {
      setErr((e as Error).message);
    } finally {
      setBusy(false);
    }
  };

  const vText = vehicle && (vehicle.height || vehicle.weight || vehicle.width || vehicle.length)
    ? `výška ${cs(vehicle.height)} m · ${cs(vehicle.weight)} t · šířka ${cs(vehicle.width)} m · délka ${cs((vehicle.length ?? 0) + (vehicle.type === "car_trailer" ? vehicle.trailer_length ?? 0 : 0) || undefined)} m`
    : null;

  if (route && mini)
    return (
      <div className="route-panel glass mini" role="dialog" aria-label="Plán cesty">
        <button className="rp-mini" onClick={() => setMini(false)} aria-expanded={false}>
          <RouteIcon size={16} /> <b>{cs(route.km)} km</b> · {dur(route.minutes)} · {count ?? "…"} míst
          {stops.length ? ` · ${stops.length} zastávek` : ""} <span className="link small">Upravit</span>
        </button>
        <button className="icon-btn sm" onClick={onClose} aria-label="Zavřít plán cesty"><X size={16} /></button>
      </div>
    );

  return (
    <div className="route-panel glass" role="dialog" aria-label="Plán cesty">
      <div className="rp-head">
        <b><RouteIcon size={17} /> Plán cesty</b>
        {route && !open && <button className="link small" onClick={() => setOpen(true)}>Změnit</button>}
        {route && narrow && <button className="link small" onClick={() => setMini(true)}>Sbalit</button>}
        <button className="icon-btn sm" onClick={onClose} aria-label="Zavřít plán cesty"><X size={16} /></button>
      </div>

      {open && (
        <>
          <PlaceInput label="Odkud" value={from} onPick={setFrom} me={me} />
          <button type="button" className="icon-btn sm rp-swap" aria-label="Prohodit" onClick={() => { setFrom(to); setTo(from); }}><ArrowDownUp size={15} /></button>
          <PlaceInput label="Kam" value={to} onPick={setTo} me={me} />
          <p className="small rp-vehicle">
            {vText ? <>Trasa podle vozu: {vText}. </> : <>Bez rozměrů vozu počítám trasu jako pro osobní auto. </>}
            <button className="link" onClick={onEditVehicle}>{vText ? "Upravit" : "Zadat vozidlo"}</button>
          </p>
          {err && <p className="error small">{err}</p>}
          <button className="btn primary" disabled={!from || !to || busy} onClick={go}>{busy ? "Počítám…" : "Najít trasu a místa"}</button>
        </>
      )}

      {route && (
        <div className="rp-sum">
          <span><b>{cs(route.km)} km</b> · {dur(route.minutes)}{route.byVehicle ? " · podle rozměrů vozu" : ""}</span>
          <label className="small">Místa do
            <select value={buffer} onChange={(e) => onBuffer(Number(e.target.value))}>
              {[2, 5, 10, 20].map((k) => <option key={k} value={k}>{k} km</option>)}
            </select>
            od trasy{count != null ? `: ${count}` : ""}
          </label>
          {route.warnings.length > 0 && <small className="muted">{route.warnings[0]}</small>}
        </div>
      )}

      {route && (
        <div className="rp-stops">
          <small><b>Zastávky</b>{tripName ? ` · ${tripName}` : ""}</small>
          {stops.length === 0 && <small className="muted">Otevřete místo podél trasy a dejte „Přidat do trasy“.</small>}
          <ol>
            {stops.map((s) => (
              <li key={s.id}>
                <button className="link" onClick={() => onOpenStop(s)}>{spotTitle(s)}</button>
                {s.along_km != null && <small className="muted"> · km {String(s.along_km).replace(".", ",")}</small>}
                <button className="icon-btn sm" aria-label="Odebrat zastávku" onClick={() => onRemoveStop(s.id)}><X size={14} /></button>
              </li>
            ))}
          </ol>
          <div className="rp-actions">
            {from && to && (
              <a className="btn" target="_blank" rel="noopener"
                href={`https://www.google.com/maps/dir/?api=1&travelmode=driving&origin=${from.at[1]},${from.at[0]}&destination=${to.at[1]},${to.at[0]}${stops.length ? `&waypoints=${stops.slice(0, 9).map((s) => `${s.lat},${s.lon}`).join("|")}` : ""}`}>
                <Navigation size={15} /> Navigovat přes zastávky
              </a>
            )}
            {onShare && name === null && (
              <button className="btn" onClick={() => onShare().catch(() => {})}><Share2 size={15} /> Sdílet</button>
            )}
            {name === null ? (
              <button className="btn primary" onClick={() => setName(tripName ?? (from && to ? `${from.label} → ${to.label}` : "Moje trasa"))}>
                <Save size={15} /> {tripName ? "Uložit změny" : "Uložit trasu"}
              </button>
            ) : (
              <form className="rp-save" onSubmit={async (e) => {
                e.preventDefault();
                setSaving(true);
                try { await onSave(name); setName(null); } catch { /* přihlášení nebo chyba se ukáže jinde */ } finally { setSaving(false); }
              }}>
                <input value={name} maxLength={80} autoFocus onChange={(e) => setName(e.target.value)} aria-label="Název trasy" />
                <button className="btn primary" disabled={saving || !name.trim()}>{saving ? "Ukládám…" : "Uložit"}</button>
              </form>
            )}
          </div>
          {stops.length > 9 && <small className="muted">Google Mapy vezmou jen prvních 9 zastávek.</small>}
        </div>
      )}
      <small className="muted rp-attr">Trasa: Valhalla / FOSSGIS, data © OpenStreetMap. Omezení výšky a hmotnosti jsou jen tam, kde je má OSM – značení na místě má vždy přednost.</small>
    </div>
  );
}
