import { shareLink } from "../api";
import { spotPath } from "../slug";
import { spotSummary } from "../summary";
import AerialView from "./AerialView";
import { GooglePhotosButton, MapillarySection } from "./PhotoSources";
import { localDetail } from "../offline";
import { Truck, ArrowLeft, Heart, Share2, CalendarCheck, ChevronRight, Sparkles, Camera, Caravan, ExternalLink, Flag, LifeBuoy, Navigation, Star, TriangleAlert, Users, ChevronDown, MapPin, Ruler, Check } from "lucide-react";
import { useEffect, useState } from "react";
import { SvcIcon } from "../icons";
import { InfoSection, NearbySection, OwnPhotosSection, PhotosSection } from "./DetailExtras";
import { planB, spotDetail } from "../api";
const ROAD_LABEL = { height: "Výška", weight: "Hmotnost", width: "Šířka", length: "Délka" } as const;
import { FEE, KIND, LEGALITY, SERVICE_COLS, SOURCE, SVC_LABEL, difference, freshnessHint, km, needLength, vehicleCheck, verifiedText, spotTitle } from "../labels";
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
  isFav: boolean;
  onFav: () => void;
  inTrip?: boolean | null;
  onTrip?: () => void;
  onVehicle?: () => void;
}

const LIMIT_FIELD: Record<string, string> = { Délka: "max_length_m", Výška: "max_height_m", Šířka: "max_width_m", Hmotnost: "max_weight_t" };
const VERIFIED = new Set(["admin", "operator", "visitors"]);
const fmtM = (n: number) => String(Math.round(n * 10) / 10).replace(".", ",");

export default function SpotDetail({ id, filters, offline, reloadKey, onClose, onPick, onAction, isFav, onFav, inTrip = null, onTrip, onVehicle }: Props) {
  const [copied, setCopied] = useState(false);
  const [d, setD] = useState<Detail | null>(null);
  const [err, setErr] = useState<string | null>(null);
  const [alts, setAlts] = useState<{ origin: SpotListItem | null; items: Alternative[]; message: string | null } | null>(null);
  const [radius, setRadius] = useState(25);

  useEffect(() => {
    setD(null);
    setAlts(null);
    setErr(null);
    spotDetail(id).then(setD, async (e) => {
      const local = await localDetail(id).catch(() => null);
      if (local) setD(local);
      else setErr(navigator.onLine ? e.message : "Jste offline a toto místo není ve staženém balíčku.");
    });
  }, [id, reloadKey]);

  const openPlanB = (r = radius) => {
    setRadius(r);
    planB(id, filters, r).then(setAlts, (e) => setAlts({ origin: null, items: [], message: e.message }));
  };

  if (err) return <Shell onClose={onClose}><p className="error">{err}</p></Shell>;
  if (!d) return <Shell onClose={onClose}><div className="skeleton"><i /><i /><i /><i /></div></Shell>;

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
  const aerialLen = d.max_length_m == null && d.info?.vehicle?.aerial_fit_length_m?.num != null ? Number(d.info.vehicle.aerial_fit_length_m.num) : null;
  const needLen = filters.vehicle ? needLength(filters.vehicle) ?? null : null;
  const aerialTone = aerialLen != null && needLen != null ? (needLen <= aerialLen ? "good" : "unk") : null;
  const who = filters.vehicle?.type === "car_trailer" ? "Vaše souprava" : "Váš vůz";
  const roads = d.info?.road_limits ?? [];

  return (
    <Shell onClose={onClose} title={spotTitle(d)}>
      <div className="detail-head">
        <div className="card-kicker">
          {KIND[d.spot_kind]} · {FEE[d.fee]}
          {d.price_note && ` (${d.price_note})`}
          {d.is_demo && <span className="demo">DEMO – vymyšlené místo</span>}
        </div>
        <div className="title-row">
          <h1 className="detail-title">{spotTitle(d)}</h1>
          <button className={`heart ${isFav ? "on" : ""}`} onClick={onFav} aria-pressed={isFav}
            aria-label={isFav ? "Odebrat z oblíbených" : "Přidat do oblíbených"} title={isFav ? "Odebrat z oblíbených" : "Přidat do oblíbených"}>
            <Heart size={22} fill={isFav ? "currentColor" : "none"} />
          </button>
          <button className="heart share" aria-label="Sdílet místo" title="Sdílet odkaz na místo"
            onClick={async () => {
              const r = await shareLink(spotTitle(d), new URL(spotPath(d), location.origin + location.pathname).href);
              if (r === "copied") { setCopied(true); setTimeout(() => setCopied(false), 2500); }
            }}>
            <Share2 size={20} />
          </button>
          {copied && <span className="copied" role="status">Odkaz zkopírován</span>}
        </div>
        {inTrip !== null && (
          <button className={`btn trip-btn ${inTrip ? "on" : ""}`} onClick={onTrip}>
            {inTrip ? "✓ V trase – odebrat" : "+ Přidat do trasy"}
          </button>
        )}
        {d.parent_id && d.parent_name && (
          <button className="parent-link" onClick={() => onPick({ ...d, id: d.parent_id!, name: d.parent_name!, parent_name: null } as never)}>
            Patří k: <b>{d.parent_name}</b> <ChevronRight size={15} />
          </button>
        )}
        <LegalityBadge legality={d.legality_display} verifiedAt={d.legality_verified_at} />
        {d.spot_kind === "user_tip" && (
          <div className="tip-note">
            <b>Tip od karavanistů.</b> Někdo tu přespal bez problémů, ale místo jsme neověřili. Nejde o kemp ani oficiální stání:
            přespání je na vlastní odpovědnost, dodržujte místní značení a chovejte se ohleduplně.
          </div>
        )}
        {d.spot_kind === "user_mention" && (
          <div className="tip-note mention">
            <b>Z karavanových facebookových skupin:</b> někdo napsal, že zde přespal.
          </div>
        )}
        {(() => {
          const sum = spotSummary(d);
          return sum.length > 1 || d.info?.description || d.info?.note ? (
            <div className="summary">
              <p>{sum.join(" ")}</p>
              {d.info?.description && <p className="summary-desc">„{d.info.description}“ <small className="muted">– popis z OpenStreetMap</small></p>}
              {d.info?.note && <p className="summary-desc">{d.info.note}{d.info.note_source && <small className="muted"> – {d.info.note_source}</small>}</p>}
              <small className="muted">Shrnuto z OpenStreetMap, registru ČSÚ a dalších zdrojů. Může být neúplné.</small>
            </div>
          ) : null;
        })()}
        {d.legality_display === "osm_hint" && (
          <p className="note">Údaj vychází z tagu v OpenStreetMap. Nikdo ho zatím neověřil na místě.</p>
        )}
        {d.legality_note && <p className="note">{d.legality_note}</p>}
        {hint && <p className={d.freshness_score < 50 ? "warn" : "ok"}>{hint}</p>}
      </div>

      {full && (
        <div className="alert">
          <TriangleAlert size={18} />
          <span>Za posledních 24 h nahlášeno {full.n}× „je plno“.</span>
          <button className="pill-btn" onClick={() => openPlanB()}>Plán B</button>
        </div>
      )}

      {!d.info?.photos?.length && !offline && <AerialView lat={d.lat} lon={d.lon} />}

      <div className="nav-actions">
        <a className="btn primary big" href={`https://mapy.com/fnc/v1/route?end=${d.lon},${d.lat}&routeType=car_fast`} target="_blank" rel="noopener">
          <Navigation size={18} /> Navigovat
        </a>
        <div className="nav-secondary">
          <a className="btn" href={`https://www.google.com/maps/dir/?api=1&destination=${d.lat},${d.lon}`} target="_blank" rel="noopener">
            Google <ExternalLink size={14} />
          </a>
          <a className="btn" href={`geo:${d.lat},${d.lon}`}>Jiná appka</a>
          <button className="btn" onClick={() => openPlanB()} disabled={offline} title={offline ? "Plán B offline přijde s offline balíčky" : ""}>
            <LifeBuoy size={16} /> Plán B
          </button>
        </div>
        <p className="muted small">Navigovat otevře Mapy.com. Běžná navigace nezná výšku ani hmotnost vozu – sledujte značení.</p>
      </div>

      {alts && (
        <section>
          <h3>Plán B do {radius} km</h3>
          {alts.items.map((a) => (
            <button key={a.id} className="alt" onClick={() => onPick(a)}>
              <span><strong>{spotTitle(a)}</strong> · {km(a.distance_m)}</span>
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
        <h3 className="h-row"><span><Caravan size={18} /> Vozidlo</span>
          {/* štítek jen když místo uvádí aspoň délku a k ní hmotnost nebo výšku, ne podle jediného rozměru */}
          {(d.max_length_m ?? 0) >= 9 && ((d.max_weight_t ?? 0) > 3.5 || (d.max_height_m ?? 0) >= 3.6) && (
            <span className="big-ok" title="Místo uvádí rozměry i pro velká auta"><Truck size={14} /> Pro velká auta</span>
          )}
          {/* oranžový štítek: místo rozměry neuvádí, ale letecký odhad je aspoň 10 m */}
          {!((d.max_length_m ?? 0) >= 9 && ((d.max_weight_t ?? 0) > 3.5 || (d.max_height_m ?? 0) >= 3.6))
            && d.max_length_m == null && Number(d.info?.vehicle?.aerial_fit_length_m?.num ?? 0) >= 10 && (
            <span className="big-ok est" title="Odhad z leteckého snímku, kemp to nepotvrdil"><Truck size={14} /> Velká auta (odhad)</span>
          )}
        </h3>
        <div className="allow-row">
          <span>
            Obytný vůz <b>{SVC_LABEL[d.allows_motorhome]}</b>
            {d.allows_motorhome === "yes" && d.max_length_m == null && aerialLen != null && <span className="muted"> (do {fmtM(aerialLen)} m, odhad)</span>}
            {d.field_sources.allows_motorhome === "derived" && <small className="muted"> (odvozeno: místo pro karavany)</small>}
          </span>
          <span>Karavan za autem <b>{SVC_LABEL[d.allows_caravan]}</b></span>
          {d.maxstay_hours && <span>Max. pobyt <b>{d.maxstay_hours} h</b></span>}
        </div>
        {limits.some(([, v]) => v != null) && (
          <details className="veh-box limits-box">
            <summary>
              <span className="veh-box-ic"><Truck size={16} /></span>
              <span className="veh-box-txt">
                <small>Rozměrové limity místa</small>
                <b>{limits.filter(([, v]) => v != null).map(([l, v, u]) => `${l} ${String(v).replace(".", ",")} ${u}`).join(" · ")}</b>
                <small className="veh-box-fit">{limits.some(([l, v]) => v != null && VERIFIED.has(d.info?.vehicle?.[LIMIT_FIELD[l]]?.src ?? "")) ? "ověřeno" : "neověřeno, ze starších podkladů"}</small>
              </span>
              <ChevronDown size={18} className="veh-box-chev" />
            </summary>
            <div className="limits">
              {limits.filter(([, v]) => v != null).map(([label, val, unit]) => {
                const f = LIMIT_FIELD[label];
                const vs = d.info?.vehicle?.[f];
                const ok = vs?.src != null && VERIFIED.has(vs.src);
                return (
                  <div key={label} className={`limit${ok ? " verified" : ""}`}>
                    <small>{label}</small>
                    <b>{`${String(val).replace(".", ",")} ${unit}`}</b>
                    <span className="limit-src">{ok ? <><Check size={11} /> {vs?.src_label}</> : (vs?.src_label ?? src(f) ?? "neověřeno")}</span>
                  </div>
                );
              })}
            </div>
            {limits.some(([, v]) => v == null) && (
              <p className="muted small limits-none">
                Neuvedeno: {limits.filter(([, v]) => v == null).map(([l]) => l.toLowerCase()).join(", ")}. Kempy rozměrové limity skoro nikdy
                nezveřejňují. Skutečné omezení bývá na příjezdu (podjezd, most, úzká ulice).
              </p>
            )}
          </details>
        )}
        {limits.every(([, v]) => v == null) && (d.allows_motorhome === "yes" || d.allows_caravan === "yes") && (
          <details className="veh-box limits-box">
            <summary>
              <span className="veh-box-ic"><Truck size={16} /></span>
              <span className="veh-box-txt">
                <small>Rozměrové limity místa</small>
                <b>Místo je neuvádí</b>
                <small className="veh-box-fit">S vozem nad 8 m nebo nad 3,5 t se předem informujte</small>
              </span>
              <ChevronDown size={18} className="veh-box-chev" />
            </summary>
            <p className="muted small limits-none">
              Místo přijímá obytná auta nebo karavany, ale délku, výšku, šířku ani hmotnost neuvádí. Kempy limity skoro nikdy
              nezveřejňují. Skutečné omezení bývá spíš na příjezdu (podjezd, most, úzká ulice).
            </p>
          </details>
        )}
        {d.info?.vehicle?.aerial_observation?.text && (
          <details className={`veh-box aerial-est${aerialTone ? " " + aerialTone : ""}`}>
            <summary>
              <span className="veh-box-ic"><Ruler size={16} /></span>
              <span className="veh-box-txt">
                <small>Orientační odhad z leteckého snímku</small>
                {aerialLen != null ? <b>Vůz do {fmtM(aerialLen)} m</b> : <b>Podrobnosti</b>}
                {aerialTone && needLen != null && aerialLen != null && (
                  <small className="veh-box-fit">
                    {aerialTone === "good"
                      ? `${who} (${fmtM(needLen)} m) se podle odhadu vejde`
                      : `${who} (${fmtM(needLen)} m) je delší než odhad, ověřte předem`}
                  </small>
                )}
              </span>
              <ChevronDown size={18} className="veh-box-chev" />
            </summary>
            <div className="veh-box-body">
              <p>{((t) => t.charAt(0).toUpperCase() + t.slice(1))(d.info.vehicle.aerial_observation.text.replace(/^Orientační odhad z ortofota ČÚZK:\s*/, ""))}</p>
              <small className="muted">Místo délku neuvádí. Měřeno na ortofotu ČÚZK s rozlišením 19 cm na pixel, odhad je poměrně přesný (±1 m). Nepotvrzuje ale povolení vjezdu, nosnost ani přespání.</small>
            </div>
          </details>
        )}
        {checks.length > 0 && (
          <ul className="vehcheck">
            {checks.map((c) => (
              <li key={c.text} className={c.tone}>{c.text}</li>
            ))}
          </ul>
        )}
        {roads.length > 0 && (
          <details className="veh-box road-limits">
            <summary>
              <span className="veh-box-ic warn"><TriangleAlert size={16} /></span>
              <span className="veh-box-txt">
                <small>Omezení na silnicích v okolí</small>
                <b>{roads.length === 1 ? "1 omezení do 400 m" : `${roads.length} omezení do 400 m`}</b>
                <small className="veh-box-fit">{roads.map((r) => `${ROAD_LABEL[r.kind]} max ${String(r.value).replace(".", ",")} ${r.kind === "weight" ? "t" : "m"}`).join(" · ")}</small>
              </span>
              <ChevronDown size={18} className="veh-box-chev" />
            </summary>
            <ul>
              {roads.map((r) => {
                const label = <>{ROAD_LABEL[r.kind]} max <b>{String(r.value).replace(".", ",")} {r.kind === "weight" ? "t" : "m"}</b></>;
                const meta = <small className="muted">{r.distance_m} m od místa{r.name ? ` · ${r.name}` : ""}</small>;
                return (
                  <li key={r.kind}>
                    {r.lat != null && r.lon != null ? (
                      <a href={`https://mapy.com/fnc/v1/showmap?mapset=basic&center=${r.lon},${r.lat}&zoom=18&marker=true`} target="_blank" rel="noopener"
                        title="Ukázat místo omezení na mapě">
                        <span className="rl-txt"><span>{label}</span>{meta}</span>
                        <span className="rl-map"><MapPin size={14} /> Na mapě</span>
                      </a>
                    ) : (
                      <div><span className="rl-txt"><span>{label}</span>{meta}</span></div>
                    )}
                  </li>
                );
              })}
            </ul>
            <p className="muted small">Podle OpenStreetMap, vzdušnou čarou. Omezení nemusí ležet přímo na vaší trase.</p>
          </details>
        )}
        {!offline && <MapillarySection lat={d.lat} lon={d.lon} />}
        {!filters.vehicle && limits.some(([, v]) => v != null) && <p className="muted small"><button className="link" onClick={onVehicle}>Zadejte rozměry svého vozu</button> a appka je porovná s limity místa.</p>}
        {["campsite", "caravan_site", "aire", "private_host", "parking"].includes(d.spot_kind) && (
          <a className="link small op-link" href={`${location.pathname}?doplnit=${d.id}`} target="_blank" rel="noopener">
            Něco nesedí? Navrhnout úpravu údajů
          </a>
        )}
      </section>

      {Object.values(d.field_sources).includes("ai") && (
        <p className="ai-note">
          <Sparkles size={16} /> Některé údaje dohledala AI na webu (odkazy dole ve Zdrojích). Zatím je nikdo neověřil na místě.
        </p>
      )}

      <section>
        <h3>Služby</h3>
        {SERVICE_COLS.every(([k]) => d[k] === "unknown") ? (
          <p className="muted small">Služby zatím neznáme.</p>
        ) : (
        <ul className="svc-grid">
          {SERVICE_COLS.map(([k, label]) => (
            <li key={k} className={`svc-tile svc-${d[k]}`} title={src(k) ? `Zdroj: ${src(k)}` : undefined}>
              <SvcIcon k={k} size={20} />
              <span>{label}</span>
              <b>{SVC_LABEL[d[k]]}</b>
            </li>
          ))}
        </ul>
        )}
        {d.opening_hours && <p className="small">Otevírací doba: {d.opening_hours} {src("opening_hours") && <small className="src">· {src("opening_hours")}</small>}</p>}
      </section>

      <InfoSection info={d.info} kind={d.spot_kind} />
      <NearbySection items={d.nearby} />
      {d.info?.photos?.length ? <OwnPhotosSection photos={d.info.photos} /> : null}
      <PhotosSection lat={d.lat} lon={d.lon} name={d.name} />
      {!offline && <GooglePhotosButton lat={d.lat} lon={d.lon} name={d.name} />}

      <section>
        <h3>Bezpečnost <span className="h-sub">12 měsíců</span></h3>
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
        <h3>Recenze <span className="h-sub">12 měsíců</span></h3>
        {d.reviews.length ? (
          d.reviews.map((r) => (
            <div key={r.id} className="review">
              <div className="review-head">
                <span className="stars-ro" aria-label={`${r.rating} z 5`}>{"★".repeat(r.rating)}<span>{"★".repeat(5 - r.rating)}</span></span>
                <span className="muted small">{r.author} · {new Date(r.created_at).toLocaleDateString("cs-CZ")}</span>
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
        <div className="contrib">
          {([
            ["occupancy", Users, "Obsazenost"],
            ["visit", CalendarCheck, "Byl/a jsem tu"],
            ["review", Star, "Recenze"],
            ["photo", Camera, "Fotka"],
            ["report", Flag, "Problém"],
          ] as const).map(([k, I, t]) => (
            <button key={k} className="contrib-btn" disabled={offline}
              onClick={() => onAction(k, { id: d.id, name: spotTitle(d) })}>
              <I size={20} />
              <span>{t}</span>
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

      <p className="disclaimer">{d.disclaimer}</p>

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
        <button className="icon-btn" onClick={onClose} aria-label="Zpět na mapu"><ArrowLeft size={20} /></button>
        <span className="detail-bar-title">{title ?? ""}</span>
      </header>
      <div className="detail-scroll">{children}</div>
    </aside>
  );
}
