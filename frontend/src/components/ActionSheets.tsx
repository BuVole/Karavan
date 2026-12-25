import { useState } from "react";
import { addVerification, reportOccupancy, reportProblem, upsertReview } from "../api";
import { uploadSpotPhoto, addPhoto } from "../api";
import { shrinkPhoto } from "../photo";

export type ActionKind = "occupancy" | "visit" | "review" | "report" | "photo";

interface Props {
  kind: ActionKind;
  spotId: string;
  spotName: string;
  loggedIn: boolean;
  onClose: () => void;
  onSaved: (message: string) => void;
}

const today = () => new Date().toISOString().slice(0, 10);

const VISIT: [string, string][] = [
  ["confirmed_overnight", "Spal/a jsem tu, přespání je v pořádku"],
  ["confirmed_day_only", "Jen přes den, nocovat se nesmí"],
  ["ok_services", "Služby fungují (voda, výlevka…)"],
  ["services_broken", "Služby nefungují"],
  ["now_forbidden", "Teď je tu zákaz nocování"],
  ["closed", "Místo je zavřené / zrušené"],
  ["other", "Jiné (napíšu do poznámky)"],
];

const REPORT: [string, string][] = [
  ["wrong_location", "Špatná poloha na mapě"],
  ["closed", "Místo neexistuje / je zavřené"],
  ["forbidden", "Je tu zákaz nocování"],
  ["fake", "Falešné nebo zavádějící místo"],
  ["owner_complaint", "Jsem vlastník pozemku a nesouhlasím"],
  ["other", "Něco jiného"],
];

export default function ActionSheet({ kind, spotId, spotName, loggedIn, onClose, onSaved }: Props) {
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState<string | null>(null);
  const [outcome, setOutcome] = useState("confirmed_overnight");
  const [visitedOn, setVisitedOn] = useState(today());
  const [text, setText] = useState("");
  const [rating, setRating] = useState(0);
  const [reportType, setReportType] = useState(loggedIn ? "wrong_location" : "owner_complaint");
  const [contact, setContact] = useState("");

  const run = async (fn: () => Promise<string>) => {
    setBusy(true);
    setErr(null);
    try {
      onSaved(await fn());
    } catch (x) {
      setErr((x as Error).message);
    } finally {
      setBusy(false);
    }
  };

  const title = { occupancy: "Jak je tu obsazeno?", visit: "Byl/a jsem tu", review: "Recenze", report: "Nahlásit problém", photo: "Přidat fotky" }[kind];

  return (
    <div className="sheet-backdrop" onClick={onClose}>
      <div className="sheet" role="dialog" aria-label={title} onClick={(e) => e.stopPropagation()}>
        <h2>{title}</h2>
        <p className="muted">{spotName}</p>

        {kind === "photo" && <PhotoForm spotId={spotId} busy={busy} run={run} />}
        {kind === "photo" && err && <p className="error">{err}</p>}

        {kind === "occupancy" && (
          <div className="big-choices">
            {([
              ["full", "Plno"],
              ["some_free", "Pár míst volných"],
              ["empty", "Skoro prázdno"],
            ] as const).map(([s, label]) => (
              <button key={s} className={`btn big occ occ-${s}`} disabled={busy}
                onClick={() => run(async () => { await reportOccupancy(spotId, s); return "Díky, hlášení platí dalších 12–24 hodin."; })}>
                <span className="occ-dot" /> {label}
              </button>
            ))}
          </div>
        )}

        {kind === "visit" && (
          <form onSubmit={(e) => { e.preventDefault(); run(async () => {
            const r = await addVerification(spotId, outcome, visitedOn, text);
            return r.published ? "Díky! Ověření se hned započítalo." : "Díky! Zpráva půjde nejdřív na kontrolu.";
          }); }}>
            <div className="radio-list">
              {VISIT.map(([v, label]) => (
                <label key={v} className="check">
                  <input type="radio" name="outcome" checked={outcome === v} onChange={() => setOutcome(v)} /> {label}
                </label>
              ))}
            </div>
            <label className="field">
              <span>Kdy jste tu byl/a</span>
              <input type="date" value={visitedOn} max={today()} onChange={(e) => setVisitedOn(e.target.value)} />
            </label>
            <label className="field">
              <span>Poznámka <small>(nepovinné, jde na kontrolu)</small></span>
              <textarea rows={3} maxLength={1000} value={text} onChange={(e) => setText(e.target.value)} />
            </label>
            {err && <p className="error">{err}</p>}
            <div className="actions">
              <button type="button" className="ghost" onClick={onClose}>Zrušit</button>
              <button type="submit" className="primary" disabled={busy}>Odeslat</button>
            </div>
          </form>
        )}

        {kind === "review" && (
          <form onSubmit={(e) => { e.preventDefault(); run(async () => {
            await upsertReview(spotId, rating, text, visitedOn || null);
            return "Díky za recenzi!";
          }); }}>
            <div className="stars" role="radiogroup" aria-label="Hodnocení">
              {[1, 2, 3, 4, 5].map((n) => (
                <button type="button" key={n} role="radio" aria-checked={rating === n}
                  className={n <= rating ? "on" : ""} onClick={() => setRating(n)} aria-label={`${n} z 5`}>★</button>
              ))}
            </div>
            <label className="field">
              <span>Jak to tu vypadá? <small>(nepovinné)</small></span>
              <textarea rows={4} maxLength={2000} value={text} onChange={(e) => setText(e.target.value)}
                placeholder="Rovný terén? Hluk? Kolik vozů se vejde?" />
            </label>
            <label className="field">
              <span>Kdy jste tu byl/a</span>
              <input type="date" value={visitedOn} max={today()} onChange={(e) => setVisitedOn(e.target.value)} />
            </label>
            <p className="muted small">Nepište jména ani SPZ. Recenze je veřejná pod vaší přezdívkou.</p>
            {err && <p className="error">{err}</p>}
            <div className="actions">
              <button type="button" className="ghost" onClick={onClose}>Zrušit</button>
              <button type="submit" className="primary" disabled={busy || rating === 0}>Uložit recenzi</button>
            </div>
          </form>
        )}

        {kind === "report" && (
          <form onSubmit={(e) => { e.preventDefault(); run(async () => {
            await reportProblem(spotId, reportType, text, contact);
            return reportType === "owner_complaint"
              ? "Stížnost jsme přijali, ozveme se do 72 hodin."
              : "Díky, podíváme se na to.";
          }); }}>
            <div className="radio-list">
              {REPORT.filter(([v]) => loggedIn || v === "owner_complaint").map(([v, label]) => (
                <label key={v} className="check">
                  <input type="radio" name="rtype" checked={reportType === v} onChange={() => setReportType(v)} /> {label}
                </label>
              ))}
            </div>
            {!loggedIn && <p className="muted small">Ostatní hlášení jdou poslat po přihlášení.</p>}
            <label className="field">
              <span>Popis</span>
              <textarea rows={3} maxLength={2000} value={text} onChange={(e) => setText(e.target.value)} />
            </label>
            {reportType === "owner_complaint" && (
              <label className="field">
                <span>Kontakt na vás (e-mail nebo telefon)</span>
                <input value={contact} maxLength={200} onChange={(e) => setContact(e.target.value)} required />
              </label>
            )}
            {err && <p className="error">{err}</p>}
            <div className="actions">
              <button type="button" className="ghost" onClick={onClose}>Zrušit</button>
              <button type="submit" className="primary" disabled={busy}>Odeslat</button>
            </div>
          </form>
        )}

        {kind === "occupancy" && err && <p className="error">{err}</p>}
      </div>
    </div>
  );
}

const PHOTO_KINDS: [string, string][] = [
  ["pitch", "Stání"], ["access", "Příjezd"], ["showers", "Sprchy"], ["toilets", "WC"],
  ["dump_station", "Výlevka"], ["reception", "Areál"], ["other", "Jiné"],
];

function PhotoForm({ spotId, busy, run }: { spotId: string; busy: boolean; run: (fn: () => Promise<string>) => void }) {
  const [files, setFiles] = useState<File[]>([]);
  const [cat, setCat] = useState("pitch");
  const [caption, setCaption] = useState("");
  const [done, setDone] = useState(0);
  const send = () => run(async () => {
    for (const f of files) {
      const path = await uploadSpotPhoto(spotId, await shrinkPhoto(f));
      await addPhoto(spotId, path, cat, caption);
      setDone((n) => n + 1);
    }
    return files.length === 1 ? "Díky! Fotka se zobrazí po schválení." : `Díky! ${files.length} fotek se zobrazí po schválení.`;
  });
  return (
    <>
      <label className="field">
        <span>Co je na fotce</span>
        <select value={cat} onChange={(e) => setCat(e.target.value)}>
          {PHOTO_KINDS.map(([v, l]) => <option key={v} value={v}>{l}</option>)}
        </select>
      </label>
      <label className="field">
        <span>Fotky (max. 6)</span>
        <input type="file" accept="image/*" multiple onChange={(e) => setFiles(Array.from(e.target.files ?? []).slice(0, 6))} />
      </label>
      <label className="field">
        <span>Popisek (nepovinné)</span>
        <input value={caption} maxLength={200} onChange={(e) => setCaption(e.target.value)} placeholder="např. vjezd je úzký, pozor na větve" />
      </label>
      <p className="muted small">Fotky před zveřejněním zkontrolujeme. Nefoťte lidi ani SPZ.</p>
      <div className="actions">
        <button type="button" className="primary" disabled={busy || !files.length} onClick={send}>
          {busy ? `Nahrávám ${done}/${files.length}…` : "Odeslat fotky"}
        </button>
      </div>
    </>
  );
}
