import { Loader2, MapPin, Search, X } from "lucide-react";
import { useEffect, useRef, useState } from "react";
import { findPlaces, findSpots, geocode, type Place } from "../api";
import { KindIcon } from "../icons";
import { KIND, spotTitle } from "../labels";
import type { SpotListItem } from "../types";

/**
 * Políčko „Hledat“: při psaní našeptává místa z naší databáze; obce a adresy (Nominatim)
 * až po Enteru / tlačítku – podmínky OSMF zakazují našeptávání nad Nominatimem.
 */
export default function SearchBox({
  onSpot,
  onPlace,
}: {
  onSpot: (s: SpotListItem) => void;
  onPlace: (p: Place) => void;
}) {
  const [q, setQ] = useState("");
  const [open, setOpen] = useState(false);
  const [spots, setSpots] = useState<SpotListItem[]>([]);
  const [towns, setTowns] = useState<Place[]>([]);
  const [places, setPlaces] = useState<Place[] | null>(null);
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState<string | null>(null);
  const [active, setActive] = useState(-1);
  const box = useRef<HTMLDivElement>(null);
  const input = useRef<HTMLInputElement>(null);

  // našeptávání míst (debounce 250 ms)
  useEffect(() => {
    setPlaces(null);
    setErr(null);
    setActive(-1);
    const t = q.trim();
    if (t.length < 2) {
      setSpots([]);
      setTowns([]);
      return;
    }
    const ac = new AbortController();
    const h = window.setTimeout(() => {
      findSpots(t, ac.signal)
        .then((r) => setSpots(r ?? []))
        .catch(() => {});
      findPlaces(t, ac.signal)
        .then((r) => setTowns(r.slice(0, 4)))
        .catch(() => setTowns([]));
    }, 250);
    return () => {
      ac.abort();
      window.clearTimeout(h);
    };
  }, [q]);

  // klik mimo zavře nabídku
  useEffect(() => {
    const onDoc = (e: MouseEvent) => {
      if (box.current && !box.current.contains(e.target as Node)) setOpen(false);
    };
    document.addEventListener("mousedown", onDoc);
    return () => document.removeEventListener("mousedown", onDoc);
  }, []);

  const searchPlaces = async () => {
    const t = q.trim();
    if (t.length < 2) return;
    setOpen(true);
    setBusy(true);
    setErr(null);
    try {
      setPlaces(await geocode(t));
    } catch (e) {
      setErr((e as Error).message);
    } finally {
      setBusy(false);
    }
  };

  const items: ({ t: "spot"; s: SpotListItem } | { t: "place"; p: Place })[] = [
    ...towns.map((p) => ({ t: "place" as const, p })),
    ...spots.map((s) => ({ t: "spot" as const, s })),
    ...(places ?? []).map((p) => ({ t: "place" as const, p })),
  ];

  const pick = (i: number) => {
    const it = items[i];
    if (!it) return;
    if (it.t === "spot") onSpot(it.s);
    else onPlace(it.p);
    setOpen(false);
    input.current?.blur();
  };

  const onKey = (e: React.KeyboardEvent) => {
    if (e.key === "ArrowDown") {
      e.preventDefault();
      setOpen(true);
      setActive((a) => Math.min(a + 1, items.length - 1));
    } else if (e.key === "ArrowUp") {
      e.preventDefault();
      setActive((a) => Math.max(a - 1, -1));
    } else if (e.key === "Enter") {
      e.preventDefault();
      if (active >= 0) pick(active);
      else searchPlaces();
    } else if (e.key === "Escape") {
      e.stopPropagation();
      setOpen(false);
    }
  };

  const showPanel = open && q.trim().length >= 2;

  return (
    <div className="search" ref={box}>
      <div className="search-field glass">
        <Search size={18} aria-hidden />
        <input
          ref={input}
          type="search"
          enterKeyHint="search"
          placeholder="Hledat kemp, stání nebo obec…"
          aria-label="Hledat"
          value={q}
          onChange={(e) => {
            setQ(e.target.value);
            setOpen(true);
          }}
          onFocus={() => setOpen(true)}
          onKeyDown={onKey}
        />
        {q && (
          <button className="icon-btn sm" aria-label="Smazat hledání" onClick={() => { setQ(""); input.current?.focus(); }}>
            <X size={16} />
          </button>
        )}
      </div>

      {showPanel && (
        <div className="search-panel glass" role="listbox">
          {towns.length > 0 && <div className="search-head">Obce</div>}
          {towns.map((p, i) => (
            <button key={`t${p.lat},${p.lon}`} role="option" aria-selected={active === i}
              className={`search-item ${active === i ? "on" : ""}`} onMouseEnter={() => setActive(i)} onClick={() => pick(i)}>
              <span className="kind-dot place"><MapPin size={13} /></span>
              <span className="search-text"><b>{p.name}</b><small>{p.detail}</small></span>
            </button>
          ))}
          {spots.length > 0 && <div className="search-head">Místa</div>}
          {spots.map((s, k) => { const i = towns.length + k; return (
            <button key={s.id} role="option" aria-selected={active === i}
              className={`search-item ${active === i ? "on" : ""}`} onMouseEnter={() => setActive(i)} onClick={() => pick(i)}>
              <span className="kind-dot" data-l={s.legality_display}><KindIcon k={s.spot_kind} size={13} /></span>
              <span className="search-text">
                <b>{spotTitle(s)}</b>
                <small>{KIND[s.spot_kind]}</small>
              </span>
            </button>
          ); })}

          {places && places.length > 0 && <div className="search-head">Obce a adresy</div>}
          {places?.map((p, j) => {
            const i = towns.length + spots.length + j;
            return (
              <button key={`${p.lat},${p.lon},${j}`} role="option" aria-selected={active === i}
                className={`search-item ${active === i ? "on" : ""}`} onMouseEnter={() => setActive(i)} onClick={() => pick(i)}>
                <span className="kind-dot place"><MapPin size={13} /></span>
                <span className="search-text">
                  <b>{p.name}</b>
                  <small>{p.detail}</small>
                </span>
              </button>
            );
          })}

          {places === null && (
            <button className="search-geo" onClick={searchPlaces} disabled={busy}>
              {busy ? <Loader2 size={16} className="spin" /> : <MapPin size={16} />}
              Hledat adresu „{q.trim()}“
              <kbd>Enter</kbd>
            </button>
          )}
          {places && places.length === 0 && !err && <p className="search-empty">Obec ani adresu jsme nenašli.</p>}
          {err && <p className="search-empty error">{err}</p>}
          {places && places.length > 0 && (
            <p className="search-attr">Obce: © OpenStreetMap, vyhledávání Nominatim</p>
          )}
        </div>
      )}
    </div>
  );
}
