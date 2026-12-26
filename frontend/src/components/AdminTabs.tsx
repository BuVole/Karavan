import { useEffect, useState } from "react";
import { Camera, Check, ExternalLink, KeyRound, Play, Save, Search, X } from "lucide-react";
import {
  supabase, adminSetPublicKey,
  adminAiLegality, adminAiLegalityDecide, adminAiRunNow, adminAiRuns, adminFindSpots, adminSpotGet, adminSpotSave,
  adminStats, adminUserSet, adminUsers, adminPhotos, adminDecide, signedPhotoUrls,
} from "../api";
import { KIND, LEGALITY } from "../labels";

const when = (s: string | null) =>
  s ? new Date(s).toLocaleString("cs-CZ", { day: "numeric", month: "numeric", year: "2-digit", hour: "2-digit", minute: "2-digit" }) : "–";

type Act = (id: string, fn: () => Promise<unknown>, done: string) => Promise<void>;

// ------------------------------------------------------------ přehled
export function StatsTab({ onGo }: { onGo: (tab: string) => void }) {
  const [s, setS] = useState<Record<string, any> | null>(null);
  const [err, setErr] = useState<string | null>(null);
  useEffect(() => { adminStats().then(setS, (e) => setErr(e.message)); }, []);
  if (err) return <p className="error">{err}</p>;
  if (!s) return <p className="muted">Načítám…</p>;
  const p = s.pending ?? {};
  const todo = (p.operator ?? 0) + (p.proposals ?? 0) + (p.reports ?? 0) + (p.ai_legality ?? 0) + (p.photos ?? 0);
  return (
    <>
      <section>
        <h3>Čeká na vás</h3>
        {todo === 0 ? <p className="muted">Nic, všechno je vyřízené.</p> : (
          <ul className="admin-todo">
            {p.operator > 0 && <li><button className="link" onClick={() => onGo("queue")}>Údaje od kempů: <b>{p.operator}</b></button></li>}
            {p.proposals > 0 && <li><button className="link" onClick={() => onGo("queue")}>Nová místa od lidí: <b>{p.proposals}</b></button></li>}
            {p.reports > 0 && <li><button className="link" onClick={() => onGo("queue")}>Nahlášené problémy: <b>{p.reports}</b></button></li>}
            {p.photos > 0 && <li><button className="link" onClick={() => onGo("queue")}>Fotky od lidí: <b>{p.photos}</b></button></li>}
            {p.ai_legality > 0 && <li><button className="link" onClick={() => onGo("queue")}>Návrhy legality od AI: <b>{p.ai_legality}</b></button></li>}
          </ul>
        )}
      </section>
      <section>
        <h3>Čísla</h3>
        <div className="admin-kpis">
          <Kpi n={s.spots_published} l="zveřejněných míst" />
          <Kpi n={s.legality_known} l="se známou legalitou" />
          <Kpi n={s.motorhome_unknown} l="neví se, zda obytné vozy" />
          <Kpi n={s.ai_filled_spots} l="doplnila AI" />
          <Kpi n={s.operator_approved} l="údajů od kempů" />
          <Kpi n={s.users} l={`uživatelů (+${s.users_7d} za 7 dní)`} />
          <Kpi n={s.reviews} l="recenzí" />
          <Kpi n={s.verifications_30d} l="ověření za 30 dní" />
          <Kpi n={s.occupancy_7d} l="hlášení obsazenosti za 7 dní" />
          <Kpi n={s.favorites} l="oblíbených" />
        </div>
        <p className="muted small">Podle druhu: {Object.entries(s.spots_by_kind ?? {}).map(([k, v]) => `${KIND[k] ?? k} ${v}`).join(" · ")}</p>
      </section>
      <ImportsSection imports={s.imports ?? []} />
    </>
  );
}

const JOB: Record<string, [string, number]> = {
  "osm-import-cz": ["Místa z OpenStreetMap", 6], "osm-pois-cz": ["Služby v okolí (OSM)", 6],
  "osm-restrictions-cz": ["Omezení na silnicích", 6], "osm-places-cz": ["Obce pro hledání", 27], "csu-huz-import": ["Kempy z ČSÚ", 27],
};
function ImportsSection({ imports }: { imports: { job: string; last_ok: string | null; last_try: string | null; error: string | null }[] }) {
  const ageDays = (s: string | null) => (s ? (Date.now() - new Date(s).getTime()) / 864e5 : Infinity);
  return (
    <section>
      <h3>Importy dat</h3>
      <ul className="admin-imports">
        {imports.map((i) => {
          const [name, every] = JOB[i.job] ?? [i.job, 7];
          const late = ageDays(i.last_ok) > every + 3;
          const bad = late || !!i.error;
          return (
            <li key={i.job} className={bad ? "bad" : "ok"}>
              <b>{bad ? "⚠️" : "✓"} {name}</b>
              <small>naposledy v pořádku {when(i.last_ok)} · pokus {when(i.last_try)}{late ? " · zpožděné" : ""}</small>
              {i.error && <small className="error">{i.error.slice(0, 200)}</small>}
            </li>
          );
        })}
      </ul>
      <p className="muted small">Neúspěšný import se sám zkouší znovu každý den.</p>
    </section>
  );
}

// ------------------------------------------------------------ fotky od uživatelů
const PHOTO_CAT: Record<string, string> = {
  showers: "Sprchy", toilets: "WC", dump_station: "Výlevka", pitch: "Stání", access: "Příjezd", reception: "Areál", other: "Jiné",
};
export function UserPhotosList({ act, busy, reloadKey }: { act: Act; busy: string | null; reloadKey: number }) {
  const [items, setItems] = useState<Awaited<ReturnType<typeof adminPhotos>> | null>(null);
  const [urls, setUrls] = useState<Record<string, string>>({});
  useEffect(() => {
    adminPhotos().then((x) => {
      setItems(x);
      if (x.length) signedPhotoUrls(x.map((p) => p.path)).then(setUrls, () => setUrls({}));
    }, () => setItems([]));
  }, [reloadKey]);
  return (
    <section>
      <h3>Fotky od lidí <span className="count">{items?.length ?? 0}</span></h3>
      {!items?.length && <p className="muted">Nic nečeká.</p>}
      {items?.map((x) => (
        <article key={x.id} className="admin-item">
          <header><b>{x.spot_name ?? "(místo)"}</b> <span className="muted">· {PHOTO_CAT[x.category] ?? x.category} · {x.author} · {when(x.created_at)}</span></header>
          {urls[x.path] && <a className="op-thumb big" href={urls[x.path]} target="_blank" rel="noopener"><img src={urls[x.path]} alt="" /></a>}
          {x.caption && <p className="small">„{x.caption}“</p>}
          <div className="actions">
            <button className="ghost" disabled={busy === `p${x.id}`} onClick={() => act(`p${x.id}`, () => adminDecide("photo", String(x.id), false), "Fotka zamítnuta.")}><X size={16} /> Zamítnout</button>
            <button className="primary" disabled={busy === `p${x.id}`} onClick={() => act(`p${x.id}`, () => adminDecide("photo", String(x.id), true), "Fotka zveřejněna.")}><Check size={16} /> Zveřejnit</button>
          </div>
        </article>
      ))}
    </section>
  );
}
function Kpi({ n, l }: { n: number; l: string }) {
  return <div className="kpi"><b>{(n ?? 0).toLocaleString("cs-CZ")}</b><small>{l}</small></div>;
}

// ------------------------------------------------------------ návrhy legality od AI (do fronty ke schválení)
export function AiLegalityList({ act, busy, reloadKey }: { act: Act; busy: string | null; reloadKey: number }) {
  const [items, setItems] = useState<Awaited<ReturnType<typeof adminAiLegality>> | null>(null);
  useEffect(() => { adminAiLegality().then(setItems, () => setItems([])); }, [reloadKey]);
  return (
    <section>
      <h3>Návrhy legality od AI <span className="count">{items?.length ?? 0}</span></h3>
      {!items?.length && <p className="muted">Nic nečeká.</p>}
      {items?.map((x) => (
        <article key={x.queue_id} className="admin-item">
          <header><b>{x.spot_name ?? "(bez názvu)"}</b> <span className="muted">· {KIND[x.spot_kind]} · {when(x.created_at)}</span></header>
          <p className="small">
            Teď: <b>{LEGALITY[x.current as keyof typeof LEGALITY]?.label ?? x.current}</b> → návrh:{" "}
            <b>{LEGALITY[x.suggested as keyof typeof LEGALITY]?.label ?? x.suggested ?? "?"}</b> (jistota {x.confidence ?? "?"})
          </p>
          {x.source_url && <p className="small"><a href={x.source_url} target="_blank" rel="noopener">Zdroj <ExternalLink size={12} /></a> – před schválením si ho prosím otevřete.</p>}
          <div className="actions">
            <button className="ghost" disabled={busy === `l${x.queue_id}`} onClick={() => act(`l${x.queue_id}`, () => adminAiLegalityDecide(x.queue_id, false), "Návrh zamítnut.")}><X size={16} /> Zamítnout</button>
            <button className="primary" disabled={busy === `l${x.queue_id}`} onClick={() => act(`l${x.queue_id}`, () => adminAiLegalityDecide(x.queue_id, true), "Legalita změněna.")}><Check size={16} /> Schválit</button>
          </div>
        </article>
      ))}
    </section>
  );
}

// ------------------------------------------------------------ ChatGPT: spustit teď + poslední běhy
export function AiRunsPanel({ act, busy, keySet }: { act: Act; busy: string | null; keySet: boolean }) {
  const [runs, setRuns] = useState<Awaited<ReturnType<typeof adminAiRuns>> | null>(null);
  const load = () => adminAiRuns().then(setRuns, () => setRuns([]));
  useEffect(() => { load(); }, []);
  const ST: Record<string, string> = { done: "hotovo", failed: "chyba", nothing_found: "nenalezeno", running: "běží…" };
  return (
    <section>
      <h3>Poslední dohledávání</h3>
      <div className="actions" style={{ justifyContent: "flex-start" }}>
        <button className="btn primary" disabled={!keySet || busy === "run"}
          title={keySet ? "" : "Nejdřív uložte klíč OpenAI"}
          onClick={() => act("run", () => adminAiRunNow(1), "Spuštěno pro 1 místo. Výsledek tu bude asi za minutu.").then(() => setTimeout(load, 60000))}>
          <Play size={16} /> Spustit teď (1 místo)
        </button>
        <button className="btn" onClick={load}>Obnovit</button>
      </div>
      {!runs?.length && <p className="muted">Zatím žádné běhy.</p>}
      {!!runs?.length && (
        <div className="table-wrap">
          <table className="admin-table">
            <thead><tr><th>Kdy</th><th>Místo</th><th>Stav</th><th>Nalezeno</th><th>Použito</th></tr></thead>
            <tbody>
              {runs.map((r) => (
                <tr key={r.id} title={r.error ?? ""}>
                  <td>{when(r.started_at)}</td>
                  <td>{r.spot_name ?? "?"}{r.website && <> · <a href={r.website} target="_blank" rel="noopener">web</a></>}</td>
                  <td className={r.status === "failed" ? "error" : ""}>{ST[r.status] ?? r.status}</td>
                  <td>{r.facts_found}</td>
                  <td>{r.applied ?? "–"}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
    </section>
  );
}

// ------------------------------------------------------------ úprava míst
const TRI_F: [string, string][] = [["allows_motorhome", "Obytné vozy"], ["allows_caravan", "Karavany"], ["year_round", "Celoročně"]];
const SVC_F: [string, string][] = [["water", "Voda"], ["dump_station", "Výlevka"], ["electricity", "Elektřina"], ["toilets", "Toalety"],
  ["showers", "Sprchy"], ["laundry", "Prádelna"], ["wifi", "Wi-Fi"], ["shop", "Obchod"], ["pets", "Psi"], ["waste_bins", "Odpadky"]];
const NUM_F: [string, string][] = [["max_length_m", "Max. délka (m)"], ["max_height_m", "Max. výška (m)"], ["max_width_m", "Max. šířka (m)"],
  ["max_weight_t", "Max. hmotnost (t)"], ["maxstay_hours", "Max. pobyt (h)"]];
const TXT_F: [string, string][] = [["name", "Název"], ["price_note", "Cena"], ["opening_hours", "Provoz / sezóna"]];
const SV: [string, string][] = [["", "nechat"], ["yes", "ano"], ["customers_only", "jen hosté"], ["no", "ne"]];
const TV: [string, string][] = [["", "nechat"], ["yes", "ano"], ["no", "ne"]];

export function SpotsTab({ act, busy }: { act: Act; busy: string | null }) {
  const [q, setQ] = useState("");
  const [hits, setHits] = useState<Awaited<ReturnType<typeof adminFindSpots>>>([]);
  const [spot, setSpot] = useState<Awaited<ReturnType<typeof adminSpotGet>> | null>(null);
  const [f, setF] = useState<Record<string, string>>({});
  const [leg, setLeg] = useState<{ status: string; note: string; verified: boolean } | null>(null);
  const [st, setSt] = useState<string | null>(null);
  const [err, setErr] = useState<string | null>(null);

  useEffect(() => {
    const t = setTimeout(() => { adminFindSpots(q).then(setHits, (e) => setErr(e.message)); }, 300);
    return () => clearTimeout(t);
  }, [q]);

  const open = (id: string) => {
    setErr(null);
    adminSpotGet(id).then((s) => {
      setSpot(s);
      const ov = s.overlay ?? {};
      const init: Record<string, string> = {};
      for (const [k] of [...TRI_F, ...SVC_F]) init[k] = ov[k] && ov[k] !== "unknown" ? ov[k] : "";
      for (const [k] of [...NUM_F, ...TXT_F]) init[k] = ov[k] != null ? String(ov[k]).replace(".", ",") : "";
      init.fee = ov.fee && ov.fee !== "unknown" ? ov.fee : "";
      setF(init);
      setLeg(null);
      setSt(null);
    }, (e) => setErr(e.message));
  };

  const save = () => spot && act("spot", async () => {
    await adminSpotSave(spot.id, f, leg, st, null);
    open(spot.id);
  }, "Uloženo. Změny jsou hned vidět v appce.");

  const eff = spot?.effective ?? {};
  const shown = (k: string) => {
    const v = eff[k];
    const src = eff[`${k}_src`];
    return v == null || v === "unknown" ? "?" : `${String(v).replace(".", ",")}${src ? ` (${src})` : ""}`;
  };

  return (
    <>
      <section>
        <h3><Search size={18} /> Najít místo</h3>
        <input className="admin-search" value={q} onChange={(e) => setQ(e.target.value)} placeholder="Název místa nebo jeho ID…" />
        {err && <p className="error">{err}</p>}
        <ul className="fav-list">
          {hits.map((h) => (
            <li key={h.id}>
              <button className={`fav-item ${spot?.id === h.id ? "on" : ""}`} onClick={() => open(h.id)}>
                <span><b>{h.name ?? "(bez názvu)"}</b><small className="muted"> · {KIND[h.spot_kind]}{h.status !== "published" ? ` · ${h.status}` : ""}</small></span>
              </button>
            </li>
          ))}
        </ul>
      </section>

      {spot && (
        <section>
          <h3>{spot.name ?? "(bez názvu)"} <span className="muted small">· {KIND[spot.spot_kind]} · {spot.status}</span></h3>
          <p className="small">
            <a href={`${location.pathname}`} onClick={(e) => { e.preventDefault(); window.open(`https://mapy.com/fnc/v1/showmap?center=${spot.lon},${spot.lat}&zoom=17&marker=true`, "_blank"); }}>
              Na mapě <ExternalLink size={12} />
            </a>
            {" · "}Úpravy jdou do redakční vrstvy a mají přednost před OSM, registrem i AI. „nechat“ = převzít z ostatních zdrojů.
          </p>

          <h4>Legalita přespání</h4>
          <p className="small">Teď: <b>{LEGALITY[eff.legality_display as keyof typeof LEGALITY]?.label ?? eff.legality_display}</b>
            {spot.legality?.note ? ` – ${spot.legality.note}` : ""}</p>
          {!leg ? (
            <button className="btn" onClick={() => setLeg({ status: eff.legality_status ?? "unknown", note: "", verified: false })}>Změnit legalitu</button>
          ) : (
            <div className="admin-leg">
              <select value={leg.status} onChange={(e) => setLeg({ ...leg, status: e.target.value })}>
                <option value="overnight_allowed">Přespání povoleno</option>
                <option value="day_only">Jen přes den</option>
                <option value="forbidden">Zakázáno</option>
                <option value="unknown">Nevíme</option>
              </select>
              <input value={leg.note} maxLength={300} onChange={(e) => setLeg({ ...leg, note: e.target.value })} placeholder="Podle čeho (např. telefonát s obcí 18. 12.)" />
              <label className="op-consent"><input type="checkbox" checked={leg.verified} onChange={(e) => setLeg({ ...leg, verified: e.target.checked })} /> <span>Ověřeno osobně na místě</span></label>
            </div>
          )}

          <h4>Vozidla a limity</h4>
          <div className="admin-grid">
            {TRI_F.map(([k, l]) => (
              <label key={k}><small>{l} <i className="muted">({shown(k)})</i></small>
                <select value={f[k] ?? ""} onChange={(e) => setF({ ...f, [k]: e.target.value })}>{TV.map(([v, t]) => <option key={v} value={v}>{t}</option>)}</select>
              </label>
            ))}
            {NUM_F.map(([k, l]) => (
              <label key={k}><small>{l} <i className="muted">({shown(k)})</i></small>
                <input inputMode="decimal" value={f[k] ?? ""} onChange={(e) => setF({ ...f, [k]: e.target.value })} placeholder="nechat" />
              </label>
            ))}
          </div>
          <h4>Služby</h4>
          <div className="admin-grid">
            {SVC_F.map(([k, l]) => (
              <label key={k}><small>{l} <i className="muted">({shown(k)})</i></small>
                <select value={f[k] ?? ""} onChange={(e) => setF({ ...f, [k]: e.target.value })}>{SV.map(([v, t]) => <option key={v} value={v}>{t}</option>)}</select>
              </label>
            ))}
            <label><small>Cena <i className="muted">({shown("fee")})</i></small>
              <select value={f.fee ?? ""} onChange={(e) => setF({ ...f, fee: e.target.value })}>
                {[["", "nechat"], ["free", "zdarma"], ["paid", "placené"], ["conditional", "podmíněně"]].map(([v, t]) => <option key={v} value={v}>{t}</option>)}
              </select>
            </label>
          </div>
          <h4>Texty</h4>
          <div className="admin-grid">
            {TXT_F.map(([k, l]) => (
              <label key={k}><small>{l} <i className="muted">({shown(k)})</i></small>
                <input value={f[k] ?? ""} maxLength={200} onChange={(e) => setF({ ...f, [k]: e.target.value })} placeholder="nechat" />
              </label>
            ))}
          </div>

          <h4>Zobrazení</h4>
          <div className="op-seg">
            {[["published", "Zveřejněné"], ["archived", "Skryté"]].map(([v, t]) => (
              <button key={v} type="button" className={(st ?? spot.status) === v ? "on" : ""} onClick={() => setSt(v === spot.status ? null : v)}>{t}</button>
            ))}
          </div>

          <div className="actions">
            <button className="ghost" onClick={() => open(spot.id)}>Zahodit změny</button>
            <button className="primary" disabled={busy === "spot"} onClick={save}><Save size={16} /> Uložit</button>
          </div>
        </section>
      )}
    </>
  );
}

// ------------------------------------------------------------ uživatelé
export function UsersTab({ act, busy }: { act: Act; busy: string | null }) {
  const [users, setUsers] = useState<Awaited<ReturnType<typeof adminUsers>> | null>(null);
  const load = () => adminUsers().then(setUsers, () => setUsers([]));
  useEffect(() => { load(); }, []);
  if (!users) return <p className="muted">Načítám…</p>;
  return (
    <section>
      <h3>Uživatelé <span className="count">{users.length}</span></h3>
      <div className="table-wrap">
        <table className="admin-table">
          <thead><tr><th>E-mail</th><th>Od</th><th>Naposledy</th><th>Příspěvky</th><th>Role</th><th>Stav</th></tr></thead>
          <tbody>
            {users.map((u) => (
              <tr key={u.id}>
                <td>{u.email ?? u.display_name ?? u.id.slice(0, 8)}</td>
                <td>{when(u.created_at)}</td>
                <td>{when(u.last_sign_in_at)}</td>
                <td title="recenze / ověření / návrhy míst / oblíbená">{u.reviews} / {u.verifications} / {u.proposals} / {u.favorites}</td>
                <td>
                  <select value={u.role} disabled={busy === u.id}
                    onChange={(e) => act(u.id, () => adminUserSet(u.id, e.target.value, u.status), "Role změněna.").then(load)}>
                    <option value="user">uživatel</option><option value="moderator">moderátor</option><option value="admin">správce</option>
                  </select>
                </td>
                <td>
                  <select value={u.status} disabled={busy === u.id}
                    onChange={(e) => act(u.id, () => adminUserSet(u.id, u.role, e.target.value), e.target.value === "suspended" ? "Účet zablokován." : "Účet odblokován.").then(load)}>
                    <option value="active">aktivní</option><option value="suspended">zablokovaný</option>
                  </select>
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
      <p className="muted small">Zablokovaný uživatel nemůže psát recenze, hlásit ani přidávat místa. Jeho dřívější příspěvky zůstávají.</p>
    </section>
  );
}

/** Veřejné klíče pro fotky: Google Places UI Kit a Mapillary. */
export function PhotoKeysSection({ act, busy }: { act: (k: string, fn: () => Promise<unknown>, msg: string) => void; busy: string | null }) {
  const [g, setG] = useState("");
  const [m, setM] = useState("");
  const [cfg, setCfg] = useState<Record<string, unknown>>({});
  useEffect(() => { rpcConfig().then(setCfg); }, [busy]);
  const hint = (v: unknown) => (typeof v === "string" && v ? `uložený (…${v.slice(-4)})` : "chybí");
  return (
    <section>
      <h3><Camera size={18} /> Fotky: Google a Mapillary</h3>
      <p className="muted small">Oba klíče jsou veřejné klíče pro prohlížeč. Google klíč omezte v Google Cloud na web buvole.github.io a jen na Places UI Kit.</p>
      <div className="op-row"><span>Google Maps (Places UI Kit)</span><b>{hint(cfg.google_maps_key)}</b></div>
      <form className="admin-key" onSubmit={(e) => { e.preventDefault(); const v = g; setG(""); act("gkey", () => adminSetPublicKey("google_maps_key", v), "Klíč Google je uložený."); }}>
        <input autoComplete="off" spellCheck={false} placeholder="AIza…" value={g} onChange={(e) => setG(e.target.value)} aria-label="Klíč Google Maps" />
        <button className="btn primary" disabled={!g.trim() || busy === "gkey"}><KeyRound size={16} /> Uložit</button>
      </form>
      <div className="op-row"><span>Mapillary (klientský token)</span><b>{hint(cfg.mapillary_token)}</b></div>
      <form className="admin-key" onSubmit={(e) => { e.preventDefault(); const v = m; setM(""); act("mkey", () => adminSetPublicKey("mapillary_token", v), "Token Mapillary je uložený."); }}>
        <input autoComplete="off" spellCheck={false} placeholder="MLY|…" value={m} onChange={(e) => setM(e.target.value)} aria-label="Token Mapillary" />
        <button className="btn primary" disabled={!m.trim() || busy === "mkey"}><KeyRound size={16} /> Uložit</button>
      </form>
    </section>
  );
}
async function rpcConfig() {
  // čerstvá konfigurace (appConfig si ji pamatuje na celé sezení)
  if (!supabase) return {};
  const { data } = await supabase.rpc("api_config");
  return (data ?? {}) as Record<string, unknown>;
}
