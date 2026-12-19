import { useEffect, useRef, useState } from "react";
import { Check, CloudDownload, Trash2, X } from "lucide-react";
import { REGIONS, downloadRegion, estimateMb, packs, removeRegion, storageInfo, localData, updateData, type PackInfo } from "../offline";

/** Offline balíčky: mapa po krajích + data všech míst ČR do telefonu. */
export default function OfflineSheet({ onClose, offline }: { onClose: () => void; offline: boolean }) {
  const [have, setHave] = useState<Record<string, PackInfo>>({});
  const [prog, setProg] = useState<{ id: string; done: number; total: number } | null>(null);
  const [err, setErr] = useState<string | null>(null);
  const [store, setStore] = useState<Awaited<ReturnType<typeof storageInfo>>>(null);
  const [dataAt, setDataAt] = useState<string | null>(null);
  const ac = useRef<AbortController | null>(null);

  const refresh = () => {
    packs().then(setHave, () => {});
    storageInfo().then(setStore);
    localData().then((d) => setDataAt(d?.at ?? null), () => {});
  };
  useEffect(refresh, []);

  const get = async (id: string) => {
    const r = REGIONS.find((x) => x.id === id)!;
    setErr(null);
    ac.current = new AbortController();
    setProg({ id, done: 0, total: 1 });
    try {
      await downloadRegion(r, (done, total) => setProg({ id, done, total }), ac.current.signal);
    } catch (e) {
      if ((e as Error).name !== "AbortError") setErr((e as Error).message || "Stažení se nepovedlo.");
    } finally {
      setProg(null);
      refresh();
    }
  };

  const when = (s: string) => new Date(s).toLocaleDateString("cs-CZ", { day: "numeric", month: "numeric", year: "numeric" });
  const count = Object.keys(have).length;

  return (
    <div className="sheet-backdrop" onClick={() => !prog && onClose()}>
      <div className="sheet offline-sheet" role="dialog" aria-label="Offline mapy" onClick={(e) => e.stopPropagation()}>
        <h2><CloudDownload size={20} /> Offline mapy</h2>
        <p className="muted small">
          Stáhněte si kraje, kam jedete. Mapa, všechna místa v Česku a jejich detaily pak fungují i bez signálu.
          Stahujte ideálně přes Wi‑Fi. {offline && <b>Teď jste offline – stahovat půjde po připojení.</b>}
        </p>
        {err && <p className="error small">{err}</p>}

        <ul className="offline-list">
          {REGIONS.map((r) => {
            const p = have[r.id];
            const busy = prog?.id === r.id;
            return (
              <li key={r.id}>
                <span className="ol-name">
                  <b>{r.name}</b>
                  <small className="muted">
                    {p ? <><Check size={12} /> staženo {when(p.at)} · {Math.round(p.bytes / 1048576) || "<1"} MB</> : `cca ${estimateMb(r)} MB`}
                  </small>
                  {busy && (
                    <span className="ol-bar"><span style={{ width: `${Math.round((prog!.done / prog!.total) * 100)}%` }} /></span>
                  )}
                </span>
                {busy ? (
                  <button className="icon-btn sm" aria-label="Zastavit stahování" onClick={() => ac.current?.abort()}><X size={16} /></button>
                ) : p ? (
                  <button className="icon-btn sm" aria-label={`Smazat ${r.name}`} disabled={!!prog}
                    onClick={() => removeRegion(r.id).then(refresh)}><Trash2 size={16} /></button>
                ) : (
                  <button className="btn sm" disabled={!!prog || offline} onClick={() => get(r.id)}>Stáhnout</button>
                )}
              </li>
            );
          })}
        </ul>

        <div className="ol-foot small muted">
          {count > 0 && dataAt && (
            <p>Data míst z {when(dataAt)}.{" "}
              {!offline && <button className="link" onClick={() => updateData().then(refresh, (e) => setErr(e.message))}>Aktualizovat</button>}
            </p>
          )}
          {store && <p>Obsazeno {store.usedMb} MB z {store.quotaMb} MB.{store.persisted ? "" : " Prohlížeč může při nedostatku místa offline data smazat – appka pak ukáže, že chybí."}</p>}
          <p>Mapové podklady © OpenStreetMap contributors, Protomaps.</p>
        </div>
        <div className="actions"><button className="ghost" disabled={!!prog} onClick={onClose}>Zavřít</button></div>
      </div>
    </div>
  );
}
