import { useCallback, useEffect, useState } from "react";
import { ArrowLeft, Bot, Check, ExternalLink, Flag, KeyRound, MapPinPlus, RefreshCw, Store, X } from "lucide-react";
import {
  adminAiSettings, adminDecide, adminOverview, adminSetOpenAiKey, myProfile, signedPhotoUrls, type AdminOverview,
} from "../api";
import { useSession } from "../session";
import { KIND } from "../labels";
import LoginSheet from "./LoginSheet";
import { AiLegalityList, AiRunsPanel, PhotoKeysSection, SpotsTab, StatsTab, UsersTab, UserPhotosList } from "./AdminTabs";

const TABS: [string, string][] = [["stats", "Přehled"], ["queue", "Ke schválení"], ["spots", "Místa"], ["ai", "ChatGPT"], ["users", "Uživatelé"]];

/** Administrace (?admin): schvalování příspěvků, klíč OpenAI, nastavení AI. Jen pro roli admin. */
const FIELD: Record<string, string> = {
  allows_motorhome: "Obytné vozy", allows_caravan: "Karavany", max_length_m: "Max. délka (m)", max_height_m: "Max. výška (m)",
  max_width_m: "Max. šířka (m)", max_weight_t: "Max. hmotnost (t)", electricity: "Elektřina", water: "Voda",
  dump_station: "Výlevka", toilets: "Toalety", showers: "Sprchy", laundry: "Prádelna", wifi: "Wi-Fi", shop: "Obchod",
  pets: "Psi", fee: "Cena", price_note: "Cena za noc", season: "Sezóna", year_round: "Celoročně", website: "Web",
  phone: "Telefon", email: "E-mail", note: "Poznámka", waste_bins: "Odpadky", opening_hours: "Provoz",
};
const VAL: Record<string, string> = {
  yes: "ano", no: "ne", customers_only: "jen hosté", unknown: "?", free: "zdarma", paid: "placené", conditional: "podmíněně",
};
const REPORT: Record<string, string> = {
  wrong_location: "Špatná poloha", closed: "Zavřené", forbidden: "Zákaz nocování", fake: "Falešné",
  owner_complaint: "Stížnost vlastníka", photo_privacy: "Fotka a soukromí", abuse: "Zneužití", other: "Jiné",
};
const when = (s: string) => new Date(s).toLocaleString("cs-CZ", { day: "numeric", month: "numeric", hour: "2-digit", minute: "2-digit" });

export default function AdminPanel() {
  const session = useSession();
  const [role, setRole] = useState<string | null>(null);
  const [ov, setOv] = useState<AdminOverview | null>(null);
  const [err, setErr] = useState<string | null>(null);
  const [msg, setMsg] = useState<string | null>(null);
  const [urls, setUrls] = useState<Record<string, string>>({});
  const [key, setKey] = useState("");
  const [busy, setBusy] = useState<string | null>(null);
  const [login, setLogin] = useState(false);
  const [tab, setTab] = useState(() => new URLSearchParams(location.search).get("admin") || "stats");
  const [reloadKey, setReloadKey] = useState(0);
  const go = (t: string) => { setTab(t); setMsg(null); history.replaceState(null, "", `?admin=${t}`); };

  const load = useCallback(() => {
    setErr(null);
    adminOverview()
      .then((o) => {
        setOv(o);
        const paths = o.operator.flatMap((x) => (x.photos ?? []).map((p) => p.path));
        signedPhotoUrls(paths).then(setUrls, () => {});
      })
      .catch((e) => setErr(e.message));
  }, []);

  useEffect(() => {
    document.title = "Administrace – Stání";
    if (!session) return;
    myProfile().then((p) => {
      setRole(p.role);
      if (p.role === "admin") load();
    }, (e) => setErr(e.message));
  }, [session, load]);

  const act = async (id: string, fn: () => Promise<unknown>, done: string) => {
    setBusy(id);
    setErr(null);
    try {
      await fn();
      setMsg(done);
      load();
      setReloadKey((k) => k + 1);
    } catch (e) {
      setErr((e as Error).message);
    } finally {
      setBusy(null);
    }
  };

  const home = location.pathname;
  if (!session)
    return (
      <main className="opform admin">
        <a className="link op-back" href={home}><ArrowLeft size={16} /> Zpět na mapu</a>
        <h1>Administrace</h1>
        <p className="muted">Pro administraci se přihlaste.</p>
        <button className="btn primary" onClick={() => setLogin(true)}>Přihlásit</button>
        {login && <LoginSheet onClose={() => setLogin(false)} onDone={() => setLogin(false)} />}
      </main>
    );
  if (role && role !== "admin")
    return (
      <main className="opform admin">
        <a className="link op-back" href={home}><ArrowLeft size={16} /> Zpět na mapu</a>
        <h1>Administrace</h1>
        <p className="error">Tento účet nemá práva správce.</p>
      </main>
    );

  const ai = ov?.ai;
  return (
    <main className="opform admin">
      <a className="link op-back" href={home}><ArrowLeft size={16} /> Zpět na mapu</a>
      <div className="admin-head">
        <h1>Administrace</h1>
        <button className="icon-btn" onClick={load} aria-label="Obnovit" title="Obnovit"><RefreshCw size={18} /></button>
      </div>
      {err && <p className="error">{err}</p>}
      {msg && <p className="ok" role="status">{msg}</p>}
      {!ov && !err && <p className="muted">Načítám…</p>}

      <nav className="admin-tabs" role="tablist">
        {TABS.map(([k, l]) => {
          const n = k === "queue" && ov ? ov.operator.length + ov.proposals.length + ov.reports.length : 0;
          return (
            <button key={k} role="tab" aria-selected={tab === k} className={tab === k ? "on" : ""} onClick={() => go(k)}>
              {l}{n ? <span className="count">{n}</span> : null}
            </button>
          );
        })}
      </nav>

      {ov && tab === "stats" && <StatsTab key={reloadKey} onGo={go} />}
      {ov && tab === "spots" && <SpotsTab act={act} busy={busy} />}
      {ov && tab === "users" && <UsersTab act={act} busy={busy} />}

      {ov && tab === "ai" && (
        <>
          <section>
            <h3><Bot size={18} /> ChatGPT dohledávání</h3>
            <p className="muted small">Každou noc projde nejvýš „denní limit“ míst a doplní údaje z jejich webů (jen se zdrojem).</p>
            <div className="op-row"><span>Klíč OpenAI</span>
              <b>{ai?.key_set ? `uložený (${ai.key_hint})` : "chybí"}</b>
            </div>
            <form className="admin-key" onSubmit={(e) => {
              e.preventDefault();
              const k = key;
              setKey("");
              act("key", () => adminSetOpenAiKey(k), "Klíč je uložený (šifrovaně).");
            }}>
              <input type="password" autoComplete="off" spellCheck={false} placeholder="sk-…" value={key}
                onChange={(e) => setKey(e.target.value)} aria-label="Nový klíč OpenAI" />
              <button className="btn primary" disabled={!key.trim() || busy === "key"}><KeyRound size={16} /> {ai?.key_set ? "Vyměnit" : "Uložit"}</button>
            </form>
            <p className="muted small">Klíč se uloží šifrovaně do databáze a appka ho už nikdy celý neukáže. Na platform.openai.com mu nastavte měsíční strop útraty.</p>
            <div className="op-row"><span>Dohledávání zapnuté</span>
              <div className="op-seg">
                {[true, false].map((v) => (
                  <button key={String(v)} type="button" className={ai?.enabled === v ? "on" : ""}
                    onClick={() => act("ai", () => adminAiSettings(v, ai!.daily_limit), v ? "Dohledávání zapnuto." : "Dohledávání vypnuto.")}>
                    {v ? "Ano" : "Ne"}
                  </button>
                ))}
              </div>
            </div>
            <div className="op-row"><span>Denní limit míst</span>
              <div className="op-seg">
                {[10, 25, 50, 100].map((n) => (
                  <button key={n} type="button" className={ai?.daily_limit === n ? "on" : ""}
                    onClick={() => act("ai", () => adminAiSettings(ai!.enabled, n), `Denní limit ${n} míst.`)}>{n}</button>
                ))}
              </div>
            </div>
            <p className="muted small">
              Za 7 dní: {Object.entries(ai?.runs_7d ?? {}).map(([k, v]) => `${({ done: "hotovo", failed: "chyba", nothing_found: "nic nenalezeno", running: "běží" } as Record<string, string>)[k] ?? k} ${v}`).join(", ") || "zatím nic"}
              {ai?.last_run ? ` · naposledy ${when(ai.last_run)}` : ""}
            </p>
          </section>
          <PhotoKeysSection act={act} busy={busy} />
          <AiRunsPanel act={act} busy={busy} keySet={!!ai?.key_set} />
        </>
      )}

      {ov && tab === "queue" && (
        <>
          <section>
            <h3><Store size={18} /> Údaje od kempů <span className="count">{ov.operator.length}</span></h3>
            {ov.operator.length === 0 && <p className="muted">Nic nečeká.</p>}
            {ov.operator.map((o) => (
              <article key={o.id} className="admin-item">
                <header>
                  <b>{o.spot_name ?? "(bez názvu)"}</b> <span className="muted">· {KIND[o.spot_kind]} · {when(o.created_at)}</span>
                  <span className={`badge ${o.verified ? "ok" : ""}`}>{o.verified ? "✓ ověřený odkaz provozovatele" : "návrh od návštěvníka"}</span>
                  <a className="link small" href={`${home}?doplnit=${o.spot_id}`} target="_blank" rel="noopener">formulář <ExternalLink size={12} /></a>
                </header>
                <p className="small">Od: <b>{o.contact_name}</b>{o.contact_role ? ` (${o.contact_role})` : ""} · <a href={`mailto:${o.contact_email}`}>{o.contact_email}</a></p>
                <dl className="admin-data">
                  {Object.entries(o.data).map(([k, v]) => (
                    <div key={k}><dt>{FIELD[k] ?? k}</dt><dd>{VAL[String(v)] ?? String(v)}</dd></div>
                  ))}
                </dl>
                {o.photos?.length ? (
                  <div className="op-thumbs">
                    {o.photos.map((p) => urls[p.path] && (
                      <a key={p.path} className="op-thumb" href={urls[p.path]} target="_blank" rel="noopener"><img src={urls[p.path]} alt={p.category} /></a>
                    ))}
                  </div>
                ) : null}
                <div className="actions">
                  <button className="ghost" disabled={busy === `o${o.id}`} onClick={() => act(`o${o.id}`, () => adminDecide("operator", String(o.id), false), "Zamítnuto.")}><X size={16} /> Zamítnout</button>
                  <button className="primary" disabled={busy === `o${o.id}`} onClick={() => act(`o${o.id}`, () => adminDecide("operator", String(o.id), true), "Schváleno a zveřejněno.")}><Check size={16} /> Schválit</button>
                </div>
              </article>
            ))}
          </section>

          <section>
            <h3><MapPinPlus size={18} /> Nová místa od lidí <span className="count">{ov.proposals.length}</span></h3>
            {ov.proposals.length === 0 && <p className="muted">Nic nečeká.</p>}
            {ov.proposals.map((p) => (
              <article key={p.spot_id} className="admin-item">
                <header>
                  <b>{p.name ?? "(bez názvu)"}</b> <span className="muted">· {KIND[p.spot_kind]} · {p.author} · {when(p.created_at)}</span>
                  <a className="link small" href={`https://mapy.com/fnc/v1/showmap?center=${p.lon},${p.lat}&zoom=17&marker=true`} target="_blank" rel="noopener">na mapě <ExternalLink size={12} /></a>
                </header>
                <p className="small">Přespání: <b>{VAL[p.overnight]}</b> · {["water", "dump_station", "electricity", "toilets", "showers", "fee"]
                  .filter((k) => p[k] && p[k] !== "unknown").map((k) => `${FIELD[k]}: ${VAL[String(p[k])] ?? p[k]}`).join(" · ") || "služby nevyplněné"}</p>
                {p.note && <p className="small">„{p.note}“</p>}
                <div className="actions">
                  <button className="ghost" disabled={busy === p.spot_id} onClick={() => act(p.spot_id, () => adminDecide("proposal", p.spot_id, false), "Návrh zamítnut.")}><X size={16} /> Zamítnout</button>
                  <button className="primary" disabled={busy === p.spot_id} onClick={() => act(p.spot_id, () => adminDecide("proposal", p.spot_id, true), "Místo je zveřejněné.")}><Check size={16} /> Zveřejnit</button>
                </div>
              </article>
            ))}
          </section>

          <section>
            <h3><Flag size={18} /> Nahlášené problémy <span className="count">{ov.reports.length}</span></h3>
            {ov.reports.length === 0 && <p className="muted">Nic nečeká.</p>}
            {ov.reports.map((r) => (
              <article key={r.id} className="admin-item">
                <header><b>{REPORT[r.type] ?? r.type}</b> <span className="muted">· {r.spot_name ?? "(místo)"} · {when(r.created_at)}</span></header>
                {r.body && <p className="small">„{r.body}“</p>}
                {r.contact && <p className="small">Kontakt: {r.contact}</p>}
                <div className="actions">
                  <button className="ghost" disabled={busy === r.id} onClick={() => act(r.id, () => adminDecide("report", r.id, false), "Hlášení odloženo.")}>Odložit</button>
                  <button className="primary" disabled={busy === r.id} onClick={() => act(r.id, () => adminDecide("report", r.id, true), "Označeno jako vyřešené.")}>Vyřešeno</button>
                </div>
              </article>
            ))}
          </section>
          <UserPhotosList act={act} busy={busy} reloadKey={reloadKey} />
          <AiLegalityList act={act} busy={busy} reloadKey={reloadKey} />
        </>
      )}
    </main>
  );
}
