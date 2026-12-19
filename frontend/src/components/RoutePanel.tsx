import { useState } from "react";
import { ArrowDownUp, LocateFixed, Route as RouteIcon, X } from "lucide-react";
import { geocode, type Place } from "../api";
import { computeRoute, type LonLat, type Route } from "../route";
import type { Vehicle } from "../types";

/** Plán cesty: odkud → kam, trasa podle rozměrů vozu, místa podél ní. */
type Pt = { label: string; at: LonLat } | null;

function PlaceInput({ label, value, onPick, me }: {
  label: string; value: Pt; onPick: (p: Pt) => void; me: { lat: number; lon: number } | null;
}) {
  const [q, setQ] = useState(value?.label ?? "");
  const [hits, setHits] = useState<Place[]>([]);
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState<string | null>(null);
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
        <input value={value ? value.label : q} placeholder="Obec nebo adresa, pak Enter"
          onChange={(e) => { setQ(e.target.value); if (value) onPick(null); setHits([]); }}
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
            <li key={i}><button type="button" onClick={() => { onPick({ label: h.name, at: [h.lon, h.lat] }); setHits([]); }}>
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
  onRoute: (r: Route | null) => void;
  onBuffer: (km: number) => void;
  onClose: () => void;
  onEditVehicle: () => void;
}

const dur = (m: number) => (m >= 60 ? `${Math.floor(m / 60)} h ${m % 60} min` : `${m} min`);
const cs = (n?: number) => (n == null ? "?" : String(n).replace(".", ","));

export default function RoutePanel({ vehicle, me, route, buffer, count, onRoute, onBuffer, onClose, onEditVehicle }: Props) {
  const [from, setFrom] = useState<Pt>(me ? { label: "Moje poloha", at: [me.lon, me.lat] } : null);
  const [to, setTo] = useState<Pt>(null);
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState<string | null>(null);
  const [open, setOpen] = useState(!route);

  const go = async () => {
    if (!from || !to) return;
    setBusy(true);
    setErr(null);
    try {
      onRoute(await computeRoute(from.at, to.at, vehicle));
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

  return (
    <div className="route-panel glass" role="dialog" aria-label="Plán cesty">
      <div className="rp-head">
        <b><RouteIcon size={17} /> Plán cesty</b>
        {route && !open && <button className="link small" onClick={() => setOpen(true)}>Změnit</button>}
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
      <small className="muted rp-attr">Trasa: Valhalla / FOSSGIS, data © OpenStreetMap. Omezení výšky a hmotnosti jsou jen tam, kde je má OSM – značení na místě má vždy přednost.</small>
    </div>
  );
}
