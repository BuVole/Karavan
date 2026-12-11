import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { configured, searchSpots, signOut } from "./api";
import ActionSheet, { type ActionKind } from "./components/ActionSheets";
import LoginSheet from "./components/LoginSheet";
import { useSession } from "./session";
import FilterBar from "./components/FilterBar";
import MapView from "./components/MapView";
import SpotCard from "./components/SpotCard";
import SpotDetail from "./components/SpotDetail";
import SpotList from "./components/SpotList";
import VehicleSheet from "./components/VehicleSheet";
import { LEGALITY } from "./labels";
import { load, save } from "./storage";
import type { Filters, SpotListItem } from "./types";

const MAX_BBOX_DEG2 = 16; // musí odpovídat MAX_BBOX_DEG2 v API

const DEFAULT_FILTERS: Filters = {
  services: [],
  legality: "allowed_or_unknown",
  showForbidden: false,
  vehicle: null,
  strictFit: false,
};

function clampBbox(b: [number, number, number, number]): { bbox: [number, number, number, number]; clamped: boolean } {
  const [w, s, e, n] = b;
  if ((e - w) * (n - s) <= MAX_BBOX_DEG2) return { bbox: b, clamped: false };
  const cx = (w + e) / 2, cy = (s + n) / 2, h = Math.sqrt(MAX_BBOX_DEG2) / 2;
  return { bbox: [cx - h, cy - h, cx + h, cy + h], clamped: true };
}

function haversine(a: { lat: number; lon: number }, b: { lat: number; lon: number }) {
  const R = 6371000, r = Math.PI / 180;
  const dLat = (b.lat - a.lat) * r, dLon = (b.lon - a.lon) * r;
  const x = Math.sin(dLat / 2) ** 2 + Math.cos(a.lat * r) * Math.cos(b.lat * r) * Math.sin(dLon / 2) ** 2;
  return 2 * R * Math.asin(Math.sqrt(x));
}

export default function App() {
  const [filters, setFilters] = useState<Filters>(() => ({ ...DEFAULT_FILTERS, ...load("filters", {}) }));
  const [raw, setRaw] = useState<SpotListItem[]>([]);
  const [bbox, setBbox] = useState<[number, number, number, number] | null>(null);
  const [clamped, setClamped] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [loading, setLoading] = useState(false);
  const [selected, setSelected] = useState<string | null>(null);
  const [detailId, setDetailId] = useState<string | null>(null);
  const [vehicleOpen, setVehicleOpen] = useState(false);
  const [view, setView] = useState<"map" | "list">("map");
  const [sort, setSort] = useState<"distance" | "freshness">("distance");
  const [offline, setOffline] = useState(!navigator.onLine);
  const [me, setMe] = useState<{ lat: number; lon: number } | null>(null); // jen v paměti, neukládá se (GDPR 11)
  const [geoInfo, setGeoInfo] = useState(false);
  const [flyTo, setFlyTo] = useState<{ lon: number; lat: number; zoom?: number; key: number } | null>(null);
  const [vehicleNudge, setVehicleNudge] = useState(() => !load("vehicleNudgeDone", false) && !filters.vehicle);
  const abort = useRef<AbortController | null>(null);
  const session = useSession();
  const [login, setLogin] = useState<{ reason?: string } | null>(null);
  const [action, setAction] = useState<{ kind: ActionKind; spot: { id: string; name: string } } | null>(null);
  const [pendingAction, setPendingAction] = useState<typeof action>(null);
  const [toast, setToast] = useState<string | null>(null);
  const [reloadKey, setReloadKey] = useState(0);
  const [menu, setMenu] = useState(false);

  const startAction = (kind: ActionKind, spot: { id: string; name: string }) => {
    // stížnost vlastníka jde i bez účtu, ostatní akce chtějí přihlášení
    if (!session && kind !== "report") {
      setPendingAction({ kind, spot });
      setLogin({ reason: "Pro hlášení a recenze se přihlaste. Stačí e-mail, žádné heslo." });
      return;
    }
    setAction({ kind, spot });
  };

  useEffect(() => {
    if (!toast) return;
    const t = setTimeout(() => setToast(null), 4000);
    return () => clearTimeout(t);
  }, [toast]);

  useEffect(() => save("filters", filters), [filters]);
  useEffect(() => {
    const on = () => setOffline(false), off = () => setOffline(true);
    window.addEventListener("online", on);
    window.addEventListener("offline", off);
    return () => {
      window.removeEventListener("online", on);
      window.removeEventListener("offline", off);
    };
  }, []);

  const fetchSpots = useCallback(() => {
    if (!bbox || offline || !configured) return;
    abort.current?.abort();
    const ac = new AbortController();
    abort.current = ac;
    const c = clampBbox(bbox);
    setClamped(c.clamped);
    setLoading(true);
    searchSpots(c.bbox, filters, ac.signal)
      .then((r) => {
        setRaw(r.items);
        setError(null);
      })
      .catch((e) => {
        if (e.name !== "AbortError") setError(e.message);
      })
      .finally(() => !ac.signal.aborted && setLoading(false));
  }, [bbox, filters, offline]);

  useEffect(() => {
    const t = setTimeout(fetchSpots, 250);
    return () => clearTimeout(t);
  }, [fetchSpots]);

  const spots = useMemo(
    () => (me ? raw.map((s) => ({ ...s, distance_m: haversine(me, s) })) : raw),
    [raw, me],
  );
  const selectedSpot = spots.find((s) => s.id === selected) ?? null;

  const locate = () => {
    if (!load("geoConsentShown", false)) {
      setGeoInfo(true);
      return;
    }
    navigator.geolocation?.getCurrentPosition(
      (p) => {
        const pos = { lat: p.coords.latitude, lon: p.coords.longitude };
        setMe(pos);
        setFlyTo({ ...pos, zoom: 10, key: Date.now() });
      },
      () => setError("Polohu se nepodařilo zjistit. Mapu můžete posouvat ručně."),
      { enableHighAccuracy: false, timeout: 10000, maximumAge: 60000 },
    );
  };

  return (
    <div className="app">
      <header className="top">
        <div className="brand">
          <img src={`${import.meta.env.BASE_URL}icon.svg`} alt="" width={28} height={28} />
          <span>Stání</span>
          <span className="beta">vývojová verze</span>
        </div>
        <div className="top-actions">
          {session ? (
            <div className="menu-wrap">
              <button className="btn small" onClick={() => setMenu(!menu)} aria-expanded={menu} aria-label="Účet">
                👤
              </button>
              {menu && (
                <div className="menu" role="menu">
                  <div className="muted small">{session.user.email}</div>
                  <button role="menuitem" onClick={() => { signOut(); setMenu(false); setToast("Odhlášeno."); }}>
                    Odhlásit
                  </button>
                </div>
              )}
            </div>
          ) : (
            <button className="btn small" onClick={() => setLogin({})}>Přihlásit</button>
          )}
          <button className="btn small" onClick={locate}>📍 V okolí</button>
          <button className="btn small" onClick={() => setView(view === "map" ? "list" : "map")}>
            {view === "map" ? "☰ Seznam" : "🗺 Mapa"}
          </button>
        </div>
      </header>

      <FilterBar filters={filters} onChange={setFilters} onVehicle={() => setVehicleOpen(true)} />

      {!configured && (
        <div className="banner error">Chybí nastavení Supabase. Doplňte VITE_SUPABASE_URL a VITE_SUPABASE_ANON_KEY (viz README).</div>
      )}
      {offline && <div className="banner offline">Jste offline. Offline balíčky regionů přijdou ve fázi 2.</div>}
      {error && <div className="banner error" onClick={() => setError(null)}>{error}</div>}
      {clamped && !error && <div className="banner info">Výřez je velký, ukazuji místa kolem středu mapy. Přibližte pro celé okolí.</div>}
      {vehicleNudge && (
        <div className="banner info">
          Jezdíte s karavanem nebo velkým vozem?{" "}
          <button className="link" onClick={() => { setVehicleOpen(true); setVehicleNudge(false); save("vehicleNudgeDone", true); }}>
            Zadejte rozměry
          </button>{" "}
          <button className="link muted" onClick={() => { setVehicleNudge(false); save("vehicleNudgeDone", true); }}>
            Teď ne
          </button>
        </div>
      )}

      <main className={`main view-${view}`}>
        <MapView
          spots={spots}
          selectedId={selected}
          flyTo={flyTo}
          onBounds={(b) => setBbox(b)}
          onSelect={(id) => setSelected(id)}
        />
        {loading && <div className="loading" aria-live="polite">Načítám místa…</div>}
        <Legend />
        {view === "list" && (
          <SpotList spots={spots} sort={sort} onSort={setSort} onOpen={(s) => { setSelected(s.id); setDetailId(s.id); }} />
        )}
        {selectedSpot && !detailId && view === "map" && (
          <SpotCard spot={selectedSpot} hasVehicle={!!filters.vehicle} onOpen={() => setDetailId(selectedSpot.id)} onClose={() => setSelected(null)} />
        )}
      </main>

      {detailId && (
        <SpotDetail
          id={detailId}
          filters={filters}
          offline={offline}
          reloadKey={reloadKey}
          onAction={startAction}
          onClose={() => setDetailId(null)}
          onPick={(a) => {
            setSelected(a.id);
            setDetailId(a.id);
            setFlyTo({ lon: a.lon, lat: a.lat, zoom: 12, key: Date.now() });
          }}
        />
      )}

      {login && (
        <LoginSheet
          reason={login.reason}
          onClose={() => { setLogin(null); setPendingAction(null); }}
          onDone={() => {
            setLogin(null);
            setToast("Jste přihlášen/a.");
            if (pendingAction) { setAction(pendingAction); setPendingAction(null); }
          }}
        />
      )}

      {action && (
        <ActionSheet
          kind={action.kind}
          spotId={action.spot.id}
          spotName={action.spot.name}
          loggedIn={!!session}
          onClose={() => setAction(null)}
          onSaved={(msg) => { setAction(null); setToast(msg); setReloadKey((k) => k + 1); fetchSpots(); }}
        />
      )}

      {toast && <div className="toast" role="status">{toast}</div>}

      {vehicleOpen && (
        <VehicleSheet
          vehicle={filters.vehicle}
          strict={filters.strictFit}
          onClose={() => setVehicleOpen(false)}
          onSave={(v, strict) => {
            setFilters({ ...filters, vehicle: v, strictFit: v ? strict : false });
            setVehicleOpen(false);
          }}
        />
      )}

      {geoInfo && (
        <div className="sheet-backdrop" onClick={() => setGeoInfo(false)}>
          <div className="sheet" role="dialog" aria-label="Poloha" onClick={(e) => e.stopPropagation()}>
            <h2>K čemu potřebujeme polohu</h2>
            <p>Poloha slouží jen k hledání míst ve vašem okolí a k výpočtu vzdálenosti. Zůstává v telefonu, neukládáme ji a nesledujeme pohyb.</p>
            <p className="muted">Bez polohy můžete mapu posouvat ručně.</p>
            <div className="actions">
              <button className="ghost" onClick={() => setGeoInfo(false)}>Teď ne</button>
              <button className="primary" onClick={() => { save("geoConsentShown", true); setGeoInfo(false); setTimeout(locate, 0); }}>
                Pokračovat
              </button>
            </div>
          </div>
        </div>
      )}
    </div>
  );
}

function Legend() {
  const [open, setOpen] = useState(false);
  return (
    <div className={`legend ${open ? "open" : ""}`}>
      <button className="btn small" onClick={() => setOpen(!open)} aria-expanded={open}>Legenda</button>
      {open && (
        <ul>
          {Object.entries(LEGALITY).map(([k, v]) => (
            <li key={k}>
              <span className="dot" style={{ background: v.color, borderColor: v.stroke }} /> {v.label}
            </li>
          ))}
          <li className="muted small">Průhledný pin = dnes hlášeno plno</li>
        </ul>
      )}
    </div>
  );
}
