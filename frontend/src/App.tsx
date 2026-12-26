import { CloudDownload, Map as MapsIcon, Route as RouteIcon, CircleUser, Heart, ShieldCheck, Info, List, LocateFixed, LogOut, Map as MapIcon, MapPinPlus, Moon, Sun, SunMoon, X } from "lucide-react";
import { useFavorites } from "./favorites";
import { spotTitle } from "./labels";
import { lazy, Suspense, type ComponentType, useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from "react";
import { configured, deleteTrip, myProfile, myTrips, saveTrip, searchSpots, shareLink, shareTrip, sharedTrip, signOut, spotDetail, spotsAlong, tripGet, type TripEnd } from "./api";
import { localSearch, packs } from "./offline";
import { forQuery, type Route } from "./route";
import type { ActionKind } from "./components/ActionSheets";
import LoginSheet from "./components/LoginSheet";
import { useSession } from "./session";
import FilterBar from "./components/FilterBar";
import MapView from "./components/MapView";
import SpotCard from "./components/SpotCard";
import SpotDetail from "./components/SpotDetail";
import SpotList from "./components/SpotList";
import VehicleSheet from "./components/VehicleSheet";
import { KindIcon } from "./icons";
import SearchBox from "./components/SearchBox";
import { useTheme } from "./theme";
import { KIND, LEGALITY } from "./labels";
import { load, save } from "./storage";
import type { Filters, SpotListItem } from "./types";

// méně používané části se stahují až při otevření (rychlejší první načtení)
// eslint-disable-next-line @typescript-eslint/no-explicit-any
function lazyPart<P extends object>(f: () => Promise<{ default: ComponentType<P> }>) {
  const L = lazy(f);
  return (p: P) => <Suspense fallback={null}><L {...(p as any)} /></Suspense>;
}
const RoutePanel = lazyPart(() => import("./components/RoutePanel"));
const OfflineSheet = lazyPart(() => import("./components/OfflineSheet"));
const ProposeSheet = lazyPart(() => import("./components/ProposeSheet"));
const ActionSheet = lazyPart(() => import("./components/ActionSheets"));

const MAX_BBOX_DEG2 = 16; // musí odpovídat MAX_BBOX_DEG2 v API

const DEFAULT_FILTERS: Filters = {
  services: [],
  legality: "allowed_or_unknown",
  showForbidden: false,
  vehicle: null,
  strictFit: false,
  extra: [],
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

const DENIED_MSG =
  "Přístup k poloze je v prohlížeči zakázaný. Povolte ho v nastavení stránky (ikona vlevo od adresy, nebo v telefonu Nastavení → Soukromí → Polohové služby → prohlížeč). Mezitím najděte obec přes Hledat.";

export default function App() {
  const [filters, setFilters] = useState<Filters>(() => ({ ...DEFAULT_FILTERS, ...load("filters", {}) }));
  const [raw, setRaw] = useState<SpotListItem[]>([]);
  const [hovered, setHovered] = useState<string | null>(null);
  const theme = useTheme();
  const [locating, setLocating] = useState(false);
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
  const favs = useFavorites(session);
  const [routeOpen, setRouteOpen] = useState(false);
  const [offlineOpen, setOfflineOpen] = useState(false);
  const [localMode, setLocalMode] = useState(false);
  const [hasPacks, setHasPacks] = useState(false);
  useEffect(() => { packs().then((p) => setHasPacks(Object.keys(p).length > 0), () => {}); }, [offlineOpen]);

  // odkazy zvenku: ?misto=<id> otevře místo, ?trasa=<klíč> sdílenou trasu
  useEffect(() => {
    const q = new URLSearchParams(location.search);
    const misto = q.get("misto"), trasa = q.get("trasa");
    if (!misto && !trasa) return;
    history.replaceState(null, "", location.pathname);
    if (misto) {
      spotDetail(misto).then((d) => {
        setSelected(d.id);
        setDetailId(d.id);
        setFlyTo({ lon: d.lon, lat: d.lat, zoom: 13, key: Date.now() });
      }, () => setError("Odkazované místo se nepodařilo najít."));
    }
    if (trasa) {
      sharedTrip(trasa).then((t) => {
        setRoute({ coords: t.coords, km: Number(t.route_km), minutes: t.minutes, byVehicle: t.by_vehicle, warnings: [] });
        setBuffer(Number(t.buffer_km));
        setEnds({ from: t.from, to: t.to });
        setStopCache((c) => Object.fromEntries([...Object.entries(c), ...t.stops.map((s) => [s.id, s])]));
        setStopIds(t.stops.map((s) => s.id));
        setTripId(null);
        setTripName(`${t.name} (sdílená)`);
        setRouteOpen(true);
      }, (e) => setError(e.message));
    }
  // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);
  const [route, setRoute] = useState<Route | null>(null);
  const [buffer, setBuffer] = useState(5);
  const [along, setAlong] = useState<SpotListItem[] | null>(null);
  const [ends, setEnds] = useState<{ from: TripEnd | null; to: TripEnd | null }>({ from: null, to: null });
  const [stopIds, setStopIds] = useState<string[]>([]);
  const [tripId, setTripId] = useState<string | null>(null);
  const [tripName, setTripName] = useState<string | null>(null);
  const [tripsOpen, setTripsOpen] = useState(false);
  const [trips, setTrips] = useState<Awaited<ReturnType<typeof myTrips>> | null>(null);
  const [stopCache, setStopCache] = useState<Record<string, SpotListItem>>({});
  const closeRoute = () => {
    setRouteOpen(false); setRoute(null); setStopIds([]); setTripId(null); setTripName(null); setEnds({ from: null, to: null });
  };
  const toggleStop = (s: SpotListItem) => {
    setStopCache((c) => ({ ...c, [s.id]: s }));
    setStopIds((ids) => (ids.includes(s.id) ? ids.filter((x) => x !== s.id) : [...ids, s.id]));
  };
  const openTrip = async (id: string) => {
    try {
      const t = await tripGet(id);
      setTripsOpen(false);
      setMenu(false);
      setRoute({ coords: t.coords, km: Number(t.route_km), minutes: t.minutes, byVehicle: t.by_vehicle, warnings: [] });
      setBuffer(Number(t.buffer_km));
      setEnds({ from: t.from, to: t.to });
      setStopCache((c) => Object.fromEntries([...Object.entries(c), ...t.stops.map((s) => [s.id, s])]));
      setStopIds(t.stops.map((s) => s.id));
      setTripId(t.id);
      setTripName(t.name);
      setRouteOpen(true);
      setView("map");
    } catch (e) {
      setError((e as Error).message);
    }
  };
  const [isAdmin, setIsAdmin] = useState(false);
  useEffect(() => {
    if (!session) return setIsAdmin(false);
    myProfile().then((p) => setIsAdmin(p.role === "admin"), () => setIsAdmin(false));
  }, [session]);
  const [favOpen, setFavOpen] = useState(false);
  const [pendingFav, setPendingFav] = useState<string | null>(null);
  const [picking, setPicking] = useState(false);
  const [propose, setPropose] = useState<{ lat: number; lon: number } | null>(null);

  const toggleFav = (id: string) => {
    if (!session) {
      setPendingFav(id);
      setLogin({ reason: "Oblíbená místa se ukládají k vašemu účtu, takže je uvidíte v telefonu i v počítači. Stačí e-mail." });
      return;
    }
    favs.toggle(id).then(
      (on) => setToast(on ? "Přidáno do oblíbených." : "Odebráno z oblíbených."),
      (e) => setError(e.message),
    );
  };
  const startPropose = () => {
    setMenu(false);
    if (!session) {
      setLogin({ reason: "Nová místa můžou přidávat přihlášení uživatelé. Stačí e-mail." });
      return;
    }
    setDetailId(null);
    setSelected(null);
    setView("map");
    setPicking(true);
  };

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
    if (!bbox || !configured || route) return;
    abort.current?.abort();
    const ac = new AbortController();
    abort.current = ac;
    // offline: hledat v datech staženého balíčku
    const fromLocal = () => localSearch(bbox, filters).then((r) => {
      if (ac.signal.aborted) return;
      if (r) { setRaw(r); setError(null); setLocalMode(true); }
      else setError("Jste offline a nemáte stažený offline balíček. Stáhněte si ho příště přes „Offline mapy“.");
    });
    if (offline) { setClamped(false); fromLocal(); return; }
    setLocalMode(false);
    const c = clampBbox(bbox);
    setClamped(c.clamped);
    setLoading(true);
    searchSpots(c.bbox, filters, ac.signal)
      .then((r) => {
        setRaw(r.items);
        setError(null);
      })
      .catch((e) => {
        if (e.name === "AbortError") return;
        // výpadek sítě: zkusit offline data
        if (e instanceof TypeError || /fetch|network/i.test(e.message)) fromLocal();
        else setError(e.message);
      })
      .finally(() => !ac.signal.aborted && setLoading(false));
  }, [bbox, filters, offline, route]);

  // místa podél trasy
  useEffect(() => {
    if (!route) { setAlong(null); return; }
    const ac = new AbortController();
    setLoading(true);
    spotsAlong(forQuery(route.coords), buffer, filters, ac.signal)
      .then((r) => { setAlong(r.items); setError(null); })
      .catch((e) => { if (e.name !== "AbortError") setError(e.message); })
      .finally(() => !ac.signal.aborted && setLoading(false));
    return () => ac.abort();
  }, [route, buffer, filters]);

  useEffect(() => {
    const t = setTimeout(fetchSpots, 250);
    return () => clearTimeout(t);
  }, [fetchSpots]);

  const svcCounts = useMemo(() => {
    const yes = (v: string) => v === "yes" || v === "customers_only";
    const c = { water: 0, dump_station: 0, electricity: 0, laundry: 0, sanitary: 0 };
    for (const s of along ?? raw) {
      if (yes(s.water)) c.water++;
      if (yes(s.dump_station)) c.dump_station++;
      if (yes(s.electricity)) c.electricity++;
      if (yes(s.laundry)) c.laundry++;
      if (yes(s.toilets) || yes(s.showers)) c.sanitary++;
    }
    return c;
  }, [raw, along]);
  const spots = useMemo(
    () => (along ?? (me ? raw.map((s) => ({ ...s, distance_m: haversine(me, s) })) : raw)),
    [raw, me, along],
  );
  const selectedSpot = spots.find((s) => s.id === selected) ?? null;

  const locate = async () => {
    if (!load("geoConsentShown", false)) {
      setGeoInfo(true);
      return;
    }
    if (!navigator.geolocation || !window.isSecureContext) {
      setError("Tento prohlížeč polohu nenabízí. Najděte místo přes políčko Hledat (např. název obce).");
      return;
    }
    // zakázaný přístup -> rovnou poradit, jak ho povolit (dotaz by jinak tiše selhal)
    try {
      const st = await navigator.permissions?.query({ name: "geolocation" as PermissionName });
      if (st?.state === "denied") {
        setError(DENIED_MSG);
        return;
      }
    } catch {
      /* Permissions API chybí (Safari) – zkusíme rovnou */
    }
    setLocating(true);
    const ok = (p: GeolocationPosition) => {
      setLocating(false);
      const pos = { lat: p.coords.latitude, lon: p.coords.longitude };
      setMe(pos);
      setFlyTo({ ...pos, zoom: 11, key: Date.now() });
    };
    const fail = (e: GeolocationPositionError, retried: boolean) => {
      // časový limit / nedostupnost -> ještě jednou s přesnou polohou a delším čekáním
      if (!retried && e.code !== e.PERMISSION_DENIED) {
        navigator.geolocation.getCurrentPosition(ok, (e2) => fail(e2, true), { enableHighAccuracy: true, timeout: 20000, maximumAge: 300000 });
        return;
      }
      setLocating(false);
      setError(
        e.code === e.PERMISSION_DENIED
          ? DENIED_MSG
          : "Polohu se nepodařilo zjistit (slabý signál nebo vypnuté polohové služby). Zkuste to znovu, nebo najděte obec přes Hledat.",
      );
    };
    navigator.geolocation.getCurrentPosition(ok, (e) => fail(e, false), { enableHighAccuracy: false, timeout: 10000, maximumAge: 60000 });
  };

  // Esc zavře otevřený panel (formulář), jinak detail místa, jinak kartu
  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if (e.key !== "Escape") return;
      const backdrops = document.querySelectorAll<HTMLElement>(".sheet-backdrop");
      if (backdrops.length) backdrops[backdrops.length - 1].click();
      else if (detailId) setDetailId(null);
      else if (selected) setSelected(null);
    };
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [detailId, selected]);

  // výška plovoucí horní lišty -> CSS proměnná (seznam a ovládání mapy pod ní)
  const chrome = useRef<HTMLDivElement>(null);
  useLayoutEffect(() => {
    const el = chrome.current;
    if (!el) return;
    const ro = new ResizeObserver(() =>
      document.documentElement.style.setProperty("--chrome-h", `${el.getBoundingClientRect().bottom}px`),
    );
    ro.observe(el);
    return () => ro.disconnect();
  }, []);

  return (
    <div className="app">
      <main className={`main view-${view} ${selectedSpot && !detailId ? "has-card" : ""}`}>
        <MapView
          spots={spots}
          selectedId={selected}
          flyTo={flyTo}
          me={me}
          onBounds={(b) => setBbox(b)}
          onSelect={(id) => {
            setSelected(id);
            // na počítači rovnou detail v pravém panelu; na mobilu nejdřív malá karta (detail by zakryl mapu)
            if (id && window.matchMedia("(min-width: 900px)").matches) setDetailId(id);
            else if (!id) setDetailId(null);
          }}
          hoveredId={hovered}
          onHover={setHovered}
          route={route?.coords ?? null}
        />

        <div className="chrome" ref={chrome}>
          <header className="top glass">
            <div className="brand">
              <img src={`${import.meta.env.BASE_URL}icon.svg`} alt="" width={30} height={30} />
              <span className="brand-name">Stání</span>
              <span className="beta">beta</span>
            </div>
            <div className="top-actions">
              <div className="seg-toggle" role="tablist" aria-label="Zobrazení">
                <button role="tab" aria-selected={view === "map"} className={view === "map" ? "on" : ""} onClick={() => setView("map")}>
                  <MapIcon size={16} /> <span>Mapa</span>
                </button>
                <button role="tab" aria-selected={view === "list"} className={view === "list" ? "on" : ""} onClick={() => setView("list")}>
                  <List size={16} /> <span>Seznam</span>
                </button>
              </div>
              <button className={`icon-btn ${routeOpen ? "on" : ""}`} onClick={() => setRouteOpen(!routeOpen)}
                aria-pressed={routeOpen} aria-label="Plán cesty" title="Plán cesty podle rozměrů vozu">
                <RouteIcon size={19} />
              </button>
              <button className="icon-btn" onClick={theme.next}
                aria-label={`Vzhled: ${theme.pref === "auto" ? "podle systému" : theme.pref === "light" ? "světlý" : "tmavý"}`}
                title={`Vzhled: ${theme.pref === "auto" ? "podle systému" : theme.pref === "light" ? "světlý" : "tmavý"} (klepnutím přepnete)`}>
                {theme.pref === "auto" ? <SunMoon size={19} /> : theme.pref === "light" ? <Sun size={19} /> : <Moon size={19} />}
              </button>
              {session ? (
                <div className="menu-wrap">
                  <button className="icon-btn" onClick={() => setMenu(!menu)} aria-expanded={menu} aria-label="Účet">
                    <CircleUser size={20} />
                  </button>
                  {menu && (
                    <div className="menu glass" role="menu">
                      <div className="menu-email">{session.user.email}</div>
                      <button role="menuitem" onClick={() => { setFavOpen(true); setMenu(false); }}>
                        <Heart size={16} /> Oblíbená místa{favs.items.length ? ` (${favs.items.length})` : ""}
                      </button>
                      <button role="menuitem" onClick={() => { setTripsOpen(true); setMenu(false); myTrips().then(setTrips, (e) => setError(e.message)); }}>
                        <MapsIcon size={16} /> Moje trasy
                      </button>
                      <button role="menuitem" onClick={startPropose}>
                        <MapPinPlus size={16} /> Přidat nové místo
                      </button>
                      {isAdmin && (
                        <a role="menuitem" className="menu-link" href={`${location.pathname}?admin`}>
                          <ShieldCheck size={16} /> Administrace
                        </a>
                      )}
                      <button role="menuitem" onClick={() => { signOut(); setMenu(false); setToast("Odhlášeno."); }}>
                        <LogOut size={16} /> Odhlásit
                      </button>
                    </div>
                  )}
                </div>
              ) : (
                <button className="pill-btn" onClick={() => setLogin({})}>Přihlásit</button>
              )}
            </div>
          </header>

          <SearchBox
            onSpot={(sp) => {
              setView("map");
              setSelected(sp.id);
              if (window.matchMedia("(min-width: 900px)").matches) setDetailId(sp.id);
              setFlyTo({ lon: sp.lon, lat: sp.lat, zoom: 13, key: Date.now() });
            }}
            onPlace={(p) => {
              setView("map");
              setSelected(null);
              setFlyTo({ lon: p.lon, lat: p.lat, zoom: 11, key: Date.now() });
            }}
          />

          <FilterBar filters={filters} onChange={setFilters} onVehicle={() => setVehicleOpen(true)} counts={loading ? undefined : svcCounts} />
          {routeOpen && (
            <RoutePanel key={tripId ?? "new"} vehicle={filters.vehicle} me={me} route={route} buffer={buffer} count={along?.length ?? null}
              onRoute={(r, f, t) => { setRoute(r); setEnds({ from: f, to: t }); setSelected(null); }}
              onBuffer={setBuffer}
              onClose={closeRoute}
              onEditVehicle={() => setVehicleOpen(true)}
              ends={ends}
              stops={stopIds.map((id) => ({ ...(stopCache[id] ?? {}), ...(along?.find((a) => a.id === id) ?? {}) }) as SpotListItem)
                .filter((s) => s.id).sort((a, b) => (a.along_km ?? 0) - (b.along_km ?? 0))}
              onRemoveStop={(id) => setStopIds((x) => x.filter((y) => y !== id))}
              onOpenStop={(s) => { setSelected(s.id); setDetailId(s.id); setFlyTo({ lon: s.lon, lat: s.lat, zoom: 12, key: Date.now() }); }}
              tripName={tripName}
              onShare={tripId ? async () => {
                const r = await shareTrip(tripId);
                const res = await shareLink(tripName ?? "Trasa", `${location.origin}${location.pathname}?trasa=${r.token}`);
                if (res === "copied") setToast("Odkaz na trasu je zkopírovaný. Kdo ho má, uvidí trasu a zastávky.");
              } : undefined}
              onSave={async (name) => {
                if (!session) {
                  setLogin({ reason: "Trasy se ukládají k vašemu účtu. Stačí e-mail." });
                  throw new Error("login");
                }
                if (!route) return;
                const ordered = stopIds.map((id) => along?.find((a) => a.id === id) ?? stopCache[id]).filter(Boolean)
                  .sort((a, b) => (a!.along_km ?? 0) - (b!.along_km ?? 0)).map((s) => s!.id);
                const r = await saveTrip({ id: tripId, name, from: ends.from, to: ends.to, line: forQuery(route.coords),
                  km: route.km, minutes: route.minutes, byVehicle: route.byVehicle, bufferKm: buffer, stops: ordered });
                setTripId(r.id);
                setTripName(name);
                setToast("Trasa je uložená. Najdete ji v menu účtu pod „Moje trasy“.");
              }} />
          )}

          <div className="banners">
            {!configured && (
              <div className="banner error">Chybí nastavení Supabase. Doplňte VITE_SUPABASE_URL a VITE_SUPABASE_ANON_KEY (viz README).</div>
            )}
            {offline && (
              <div className="banner offline">
                {hasPacks ? "Jste offline – ukazuji místa a mapu ze staženého balíčku." : "Jste offline. Mapu a místa budete mít i bez signálu, když si předem stáhnete offline mapy."}
                {" "}<button className="link" onClick={() => setOfflineOpen(true)}>Offline mapy</button>
              </div>
            )}
            {!offline && localMode && <div className="banner offline">Server nedostupný – ukazuji místa ze staženého balíčku.</div>}
            {error && (
              <button className="banner error" onClick={() => setError(null)}>
                <span>{error}</span> <X size={16} />
              </button>
            )}
            {filters.vehicle && filters.strictFit && !loading && !error && raw.length === 0 && (
              <div className="banner nudge">
                <span>Zatím skoro žádné místo nemá v datech uvedenou max. délku, výšku ani hmotnost, takže filtr „určitě se vejdu“ skryl vše.</span>
                <span className="banner-actions">
                  <button className="pill-btn primary" onClick={() => setFilters({ ...filters, strictFit: false })}>
                    Ukázat i neznámé
                  </button>
                </span>
              </div>
            )}
            {clamped && !route && !error && view === "map" && (
              <div className="banner info">Velký výřez – ukazuji místa kolem středu. Přibližte pro celé okolí.</div>
            )}
            {vehicleNudge && (
              <div className="banner nudge">
                <span>Jezdíte s karavanem nebo velkým vozem?</span>
                <span className="banner-actions">
                  <button className="pill-btn primary" onClick={() => { setVehicleOpen(true); setVehicleNudge(false); save("vehicleNudgeDone", true); }}>
                    Zadat rozměry
                  </button>
                  <button className="icon-btn sm" aria-label="Teď ne" onClick={() => { setVehicleNudge(false); save("vehicleNudgeDone", true); }}>
                    <X size={16} />
                  </button>
                </span>
              </div>
            )}
          </div>
        </div>

        {loading && <div className="loading glass" aria-live="polite"><span className="spinner" /> Načítám místa…</div>}

        {picking && (
          <>
            <div className="crosshair" aria-hidden><span /></div>
            <div className="pick-bar glass" role="dialog" aria-label="Vyberte polohu">
              <span>Posuňte mapu tak, aby křížek byl přesně na místě.</span>
              <span className="banner-actions">
                <button className="pill-btn" onClick={() => setPicking(false)}>Zrušit</button>
                <button className="pill-btn primary" disabled={!bbox} onClick={() => {
                  if (!bbox) return;
                  setPropose({ lon: (bbox[0] + bbox[2]) / 2, lat: (bbox[1] + bbox[3]) / 2 });
                  setPicking(false);
                }}>Tady to je</button>
              </span>
            </div>
          </>
        )}

        {view === "map" && !picking && (
          <div className="fabs">
            <Legend />
            <button className="fab sm" onClick={() => setOfflineOpen(true)} aria-label="Offline mapy" title="Offline mapy – stáhnout kraje do telefonu">
              <CloudDownload size={20} />
            </button>
            <button className="fab sm" onClick={startPropose} aria-label="Přidat nové místo" title="Přidat nové místo">
              <MapPinPlus size={20} />
            </button>
            <button className={`fab ${locating ? "busy" : ""}`} onClick={locate} disabled={locating}
              aria-label="Moje poloha – místa v okolí" title="Moje poloha – místa v okolí">
              <LocateFixed size={22} />
            </button>
          </div>
        )}

        {view === "list" && (
          <SpotList spots={spots} sort={sort} onSort={setSort} hoveredId={hovered} onHover={setHovered} onOpen={(s) => { setSelected(s.id); setDetailId(s.id); setFlyTo({ lon: s.lon, lat: s.lat, zoom: 12, key: Date.now() }); }} />
        )}
        {selectedSpot && !detailId && view === "map" && (
          <SpotCard spot={selectedSpot} hasVehicle={!!filters.vehicle} onOpen={() => setDetailId(selectedSpot.id)} onClose={() => setSelected(null)} />
        )}
      </main>

      {detailId && (
        <SpotDetail
          onVehicle={() => setVehicleOpen(true)}
          id={detailId}
          filters={filters}
          offline={offline}
          reloadKey={reloadKey}
          onAction={startAction}
          inTrip={route ? stopIds.includes(detailId) : null}
          onTrip={() => { const s = spots.find((x) => x.id === detailId) ?? stopCache[detailId]; if (s) toggleStop(s); }}
          isFav={favs.ids.has(detailId)}
          onFav={() => toggleFav(detailId)}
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
          onClose={() => { setLogin(null); setPendingAction(null); setPendingFav(null); }}
          onDone={() => {
            setLogin(null);
            setToast("Jste přihlášen/a.");
            if (pendingAction) { setAction(pendingAction); setPendingAction(null); }
            if (pendingFav) {
              const id = pendingFav;
              setPendingFav(null);
              setTimeout(() => favs.toggle(id).then(() => setToast("Přidáno do oblíbených."), () => {}), 300);
            }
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

      {propose && (
        <ProposeSheet at={propose} onClose={() => setPropose(null)} onSaved={(m) => { setPropose(null); setToast(m); }} />
      )}

      {offlineOpen && <OfflineSheet offline={offline} onClose={() => setOfflineOpen(false)} />}

      {tripsOpen && (
        <div className="sheet-backdrop" onClick={() => setTripsOpen(false)}>
          <div className="sheet" role="dialog" aria-label="Moje trasy" onClick={(e) => e.stopPropagation()}>
            <h2><MapsIcon size={20} /> Moje trasy</h2>
            {trips === null && <p className="muted">Načítám…</p>}
            {trips?.length === 0 && <p className="muted">Zatím žádná. Naplánujte trasu tlačítkem se silnicí nahoře a uložte ji.</p>}
            <ul className="fav-list">
              {trips?.map((t) => (
                <li key={t.id}>
                  <button className="fav-item" onClick={() => openTrip(t.id)}>
                    <span><b>{t.name}</b><small className="muted"> · {String(t.route_km).replace(".", ",")} km · {t.stops} zastávek</small></span>
                  </button>
                  <button className="icon-btn sm" aria-label="Smazat trasu" onClick={() => {
                    if (!confirm(`Smazat trasu „${t.name}“?`)) return;
                    deleteTrip(t.id).then(() => { setTrips((x) => x?.filter((y) => y.id !== t.id) ?? null); if (tripId === t.id) closeRoute(); });
                  }}><X size={16} /></button>
                </li>
              ))}
            </ul>
            <div className="actions"><button className="ghost" onClick={() => setTripsOpen(false)}>Zavřít</button></div>
          </div>
        </div>
      )}

      {favOpen && (
        <div className="sheet-backdrop" onClick={() => setFavOpen(false)}>
          <div className="sheet" role="dialog" aria-label="Oblíbená místa" onClick={(e) => e.stopPropagation()}>
            <h2><Heart size={20} /> Oblíbená místa</h2>
            {favs.items.length === 0 && <p className="muted">Zatím nic. Srdíčkem v detailu místa si ho sem uložíte.</p>}
            <ul className="fav-list">
              {favs.items.map((s) => (
                <li key={s.id}>
                  <button className="fav-item" onClick={() => {
                    setFavOpen(false);
                    setView("map");
                    setSelected(s.id);
                    setDetailId(s.id);
                    setFlyTo({ lon: s.lon, lat: s.lat, zoom: 12, key: Date.now() });
                  }}>
                    <span className="kind-dot"><KindIcon k={s.spot_kind} size={13} /></span>
                    <span><b>{spotTitle(s)}</b><small className="muted"> · {KIND[s.spot_kind]}</small></span>
                  </button>
                  <button className="icon-btn sm" aria-label="Odebrat z oblíbených" onClick={() => toggleFav(s.id)}><X size={16} /></button>
                </li>
              ))}
            </ul>
            <div className="actions"><button className="ghost" onClick={() => setFavOpen(false)}>Zavřít</button></div>
          </div>
        </div>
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
    <div className="legend">
      {open && (
        <div className="legend-panel glass">
          <div className="legend-title">Druh místa</div>
          <ul className="legend-kinds">
            {(["campsite", "caravan_site", "parking", "private_host", "service_only", "dump_station", "user_tip", "user_mention"] as const).map((k) => (
              <li key={k}>
                <span className="kind-dot" data-kind={k}><KindIcon k={k} size={13} /></span> {KIND[k]}
              </li>
            ))}
          </ul>
          <div className="legend-title">Barva = přespání</div>
          <ul>
            {Object.entries(LEGALITY).map(([k, v]) => (
              <li key={k}>
                <span className="dot" style={{ background: v.color, borderColor: v.stroke }} /> {v.label}
              </li>
            ))}
            <li><span className="dot" style={{ background: "#b98ae0", borderColor: "#7b3fb3" }} /> Tip od karavanistů (někdo tu přespal)</li>
            <li><span className="dot" style={{ background: "#f2c46b", borderColor: "#b07d18" }} /> Zmínka z facebookových skupin</li>
            <li className="muted small">Průhledný pin = dnes hlášeno plno</li>
          </ul>
          <div className="muted small legend-ver">Verze {new Date(__BUILD__).toLocaleString("cs-CZ", { day: "numeric", month: "numeric", hour: "2-digit", minute: "2-digit" })}</div>
        </div>
      )}
      <button className={`fab sm ${open ? "on" : ""}`} onClick={() => setOpen(!open)} aria-expanded={open} aria-label="Legenda" title="Legenda">
        <Info size={20} />
      </button>
    </div>
  );
}
