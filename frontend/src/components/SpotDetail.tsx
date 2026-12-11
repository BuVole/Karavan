import { useEffect, useState } from "react";
import { planB, spotDetail } from "../api";
import { FEE, KIND, LEGALITY, SERVICE_COLS, SOURCE, SVC_LABEL, difference, freshnessHint, km, vehicleCheck, verifiedText } from "../labels";
import type { Alternative, Filters, SpotDetail as Detail, SpotListItem } from "../types";
import type { ActionKind } from "./ActionSheets";
import LegalityBadge from "./LegalityBadge";

const SAFETY: Record<string, string> = {
  theft: "krádež",
  attempted_theft: "pokus o krádež",
  police_visit: "kontrola policie",
  felt_unsafe: "nepříjemný pocit",
  felt_safe: "v pořádku",
  harassment: "obtěžování",
  other: "jiné",
};
const OCC: Record<string, string> = { full: "plno", some_free: "pár míst volných", empty: "prázdno", unknown_pass_by: "jen projížděl" };

interface Props {
  id: string;
  filters: Filters;
  offline: boolean;
  reloadKey: number;
  onClose: () => void;
  onPick: (a: Alternative) => void;
  onAction: (kind: ActionKind, spot: { id: string; name: string }) => void;
}

export default function SpotDetail({ id, filters, offline, reloadKey, onClose, onPick, onAction }: Props) {
  const [d, setD] = useState<Detail | null>(null);
  const [err, setErr] = useState<string | null>(null);
  const [alts, setAlts] = useState<{ origin: SpotListItem | null; items: Alternative[]; message: string | null } | null>(null);
  const [radius, setRadius] = useState(25);

  useEffect(() => {
    setD(null);
    setAlts(null);
    setErr(null);
    spotDetail(id).then(setD, (e) => setErr(e.message));
  }, [id, reloadKey]);

  const openPlanB = (r = radius) => {
    setRadius(r);
    planB(id, filters, r).then(setAlts, (e) => setAlts({ origin: null, items: [], message: e.message }));
  };

  if (err) return <Shell onClose={onClose}><p className="error">{err}</p></Shell>;
  if (!d) return <Shell onClose={onClose}><p className="muted">Načítám…</p></Shell>;

  const hint = freshnessHint(d.freshness_score, d.legality_verified_at ?? d.freshness_at);
  const limits = [
    ["Délka", d.max_length_m, "m"],
    ["Výška", d.max_height_m, "m"],
    ["Šířka", d.max_width_m, "m"],
    ["Hmotnost", d.max_weight_t, "t"],
  ] as const;
  const src = (f: string) => (d.field_sources[f] ? SOURCE[d.field_sources[f]!] : null);
  const full = d.occupancy_24h.find((o) => o.state === "full");
  const checks = vehicleCheck(d, filters.vehicle);

  return (
    <Shell onClose={onClose} title={d.name ?? KIND[d.spot_kind]}>
      <div className="detail-head">
        <div className="muted">
          {KIND[d.spot_kind]} · {FEE[d.fee]}
          {d.price_note && ` (${d.price_note})`}
          {d.is_demo && <span className="demo">DEMO – vymyšlené místo</span>}
        </div>
        <LegalityBadge legality={d.legality_display} verifiedAt={d.legality_verified_at} />
        {d.legality_display === "osm_hint" && (
          <p className="note">Údaj vychází z tagu v OpenStreetMap. Nikdo ho zatím neověřil na místě.</p>
        )}
        {d.legality_note && <p className="note">{d.legality_note}</p>}
        {hint && <p className={d.freshness_score < 50 ? "warn" : "ok"}>{hint}</p>}
        <p className="disclaimer">{d.disclaimer}</p>
      </div>

      {full && (
        <div className="alert">
          Za posledních 24 h nahlášeno {full.n}× „je plno“.{" "}
          <button className="link" onClick={() => openPlanB()}>Najít plán B</button>
        </div>
      )}

      <div className="actions-row">
        <a className="btn primary" href={`https://mapy.com/fnc/v1/route?end=${d.lon},${d.lat}&routeType=car_fast`} target="_blank" rel="noopener">
          Navigovat (Mapy.com)
        </a>
        <a className="btn" href={`https://www.google.com/maps/dir/?api=1&destination=${d.lat},${d.lon}`} target="_blank" rel="noopener">
          Google
        </a>
        <a className="btn" href={`geo:${d.lat},${d.lon}`}>Jiná appka</a>
        <button className="btn" onClick={() => openPlanB()} disabled={offline} title={offline ? "Plán B offline přijde s offline balíčky" : ""}>
          Plán B
        </button>
      </div>
      <p className="muted small">Běžná navigace nezná výšku ani hmotnost vozu. Sledujte značení.</p>

      {alts && (
        <section>
          <h3>Plán B do {radius} km</h3>
          {alts.items.map((a) => (
            <button key={a.id} className="alt" onClick={() => onPick(a)}>
              <span><strong>{a.name ?? KIND[a.spot_kind]}</strong> · {km(a.distance_m)}</span>
              <LegalityBadge legality={a.legality_display} verifiedAt={a.legality_verified_at} compact />
              {alts.origin && <span className="muted">{difference(alts.origin, a)}</span>}
            </button>
          ))}
          {alts.message && <p className="muted">{alts.message}</p>}
          {radius < 100 && (
            <button className="link" onClick={() => openPlanB(radius < 50 ? 50 : 100)}>
              Rozšířit na {radius < 50 ? 50 : 100} km
            </button>
          )}
        </section>
      )}

      <section>
        <h3>Vozidlo</h3>
        <ul className="kv">
          <li>
            Obytný vůz: <b>{SVC_LABEL[d.allows_motorhome]}</b> · Karavan za autem: <b>{SVC_LABEL[d.allows_caravan]}</b>
          </li>
          {limits.map(([label, val, unit]) => (
            <li key={label}>
              {label}: <b>{val != null ? `max ${String(val).replace(".", ",")} ${unit}` : "limit neznámý"}</b>
            </li>
          ))}
          {d.maxstay_hours && <li>Max. pobyt: <b>{d.maxstay_hours} h</b></li>}
        </ul>
        {checks.length > 0 && (
          <ul className="vehcheck">
            {checks.map((c) => (
              <li key={c.text} className={c.tone}>{c.text}</li>
            ))}
          </ul>
        )}
        {!filters.vehicle && <p className="muted small">Zadejte rozměry vozidla a porovnáme je s limity.</p>}
      </section>

      <section>
        <h3>Služby</h3>
        <ul className="svc-list">
          {SERVICE_COLS.map(([k, label, icon]) => (
            <li key={k} className={`svc-${d[k]}`}>
              <span aria-hidden>{icon}</span> {label}: <b>{SVC_LABEL[d[k]]}</b>
              {src(k) && <small className="src"> · {src(k)}</small>}
            </li>
          ))}
        </ul>
        {d.opening_hours && <p>Otevírací doba: {d.opening_hours} {src("opening_hours") && <small className="src">· {src("opening_hours")}</small>}</p>}
      </section>

      <section>
        <h3>Bezpečnost (12 měsíců)</h3>
        {d.safety_12m.length ? (
          <ul className="kv">
            {d.safety_12m.map((s) => (
              <li key={s.type}>
                {SAFETY[s.type] ?? s.type}: {s.n}× {s.last_on && <span className="muted">(naposledy {new Date(s.last_on).toLocaleDateString("cs-CZ")})</span>}
              </li>
            ))}
          </ul>
        ) : (
          <p className="muted">Žádná hlášení.</p>
        )}
        {d.occupancy_24h.length > 0 && (
          <p className="muted">
            Obsazenost dnes: {d.occupancy_24h.map((o) => `${OCC[o.state]} ${o.n}×`).join(", ")}
          </p>
        )}
      </section>

      <section>
        <h3>Recenze (12 měsíců)</h3>
        {d.reviews.length ? (
          d.reviews.map((r) => (
            <div key={r.id} className="review">
              <div>
                {"★".repeat(r.rating)}
                {"☆".repeat(5 - r.rating)} <span className="muted">{r.author} · {new Date(r.created_at).toLocaleDateString("cs-CZ")}</span>
              </div>
              {r.body && <p>{r.body}</p>}
            </div>
          ))
        ) : (
          <p className="muted">Zatím žádné recenze za poslední rok.</p>
        )}
      </section>

      <section>
        <h3>Přidat informaci</h3>
        <div className="actions-row">
          {([
            ["occupancy", "🚐 Jak je obsazeno"],
            ["visit", "✅ Byl/a jsem tu"],
            ["review", "★ Recenze"],
            ["report", "⚠️ Nahlásit problém"],
          ] as const).map(([k, t]) => (
            <button key={k} className="btn" disabled={offline}
              onClick={() => onAction(k, { id: d.id, name: d.name ?? KIND[d.spot_kind] })}>
              {t}
            </button>
          ))}
        </div>
        <p className="muted small">Vaše hlášení pomáhají ostatním. Stačí se přihlásit e-mailem.</p>
      </section>

      {d.rules && (
        <section>
          <h3>{d.rules.title}</h3>
          <div className="rules">{d.rules.body_md.split("\n").map((l, i) => <p key={i}>{l.replace(/\*\*/g, "").replace(/^- /, "• ")}</p>)}</div>
          <p className="muted small">{d.rules.disclaimer}</p>
        </section>
      )}

      <section>
        <h3>Zdroje dat</h3>
        <ul className="kv">
          {d.sources.map((s) => (
            <li key={`${s.source_kind}-${s.external_id}`}>
              {s.source_url ? <a href={s.source_url} target="_blank" rel="noopener">{s.source_name}</a> : s.source_name}{" "}
              <span className="muted">({s.license})</span>
            </li>
          ))}
          <li className="muted">Legalita: {LEGALITY[d.legality_display].label}, {verifiedText(d.legality_verified_at, d.legality_display)}</li>
        </ul>
      </section>
    </Shell>
  );
}

function Shell({ children, onClose, title }: { children: React.ReactNode; onClose: () => void; title?: string }) {
  return (
    <aside className="detail" role="dialog" aria-label={title ?? "Detail místa"}>
      <header>
        <h2>{title ?? ""}</h2>
        <button className="x" onClick={onClose} aria-label="Zavřít">×</button>
      </header>
      <div className="detail-scroll">{children}</div>
    </aside>
  );
}
