import { useState } from "react";
import { proposeSpot } from "../api";

/** Návrh nového místa uživatelem. Poloha = křížek uprostřed mapy. Zveřejní se až po kontrole. */
const KINDS: [string, string][] = [
  ["caravan_site", "Stání pro obytné vozy / karavany"],
  ["campsite", "Kemp"],
  ["parking", "Parkoviště, kde se dá přespat"],
  ["private_host", "Soukromý hostitel (zahrada, farma)"],
  ["dump_station", "Výlevka"],
  ["service_only", "Voda / servis"],
  ["user_tip", "Tip: přespal/a jsem tu bez problémů"],
];
const SVCS: [string, string][] = [
  ["water", "Voda"],
  ["dump_station", "Výlevka"],
  ["electricity", "Elektřina"],
  ["toilets", "Toalety"],
  ["showers", "Sprchy"],
];

function Seg({ value, onChange, opts }: { value: string; onChange: (v: string) => void; opts: [string, string][] }) {
  return (
    <div className="op-seg" role="radiogroup">
      {opts.map(([v, l]) => (
        <button type="button" key={v} role="radio" aria-checked={value === v} className={value === v ? "on" : ""} onClick={() => onChange(v)}>
          {l}
        </button>
      ))}
    </div>
  );
}

interface Props {
  at: { lat: number; lon: number };
  onClose: () => void;
  onSaved: (msg: string) => void;
}

export default function ProposeSheet({ at, onClose, onSaved }: Props) {
  const [kind, setKind] = useState("caravan_site");
  const [name, setName] = useState("");
  const [overnight, setOvernight] = useState("unknown");
  const [fee, setFee] = useState("unknown");
  const [svc, setSvc] = useState<Record<string, string>>({});
  const [note, setNote] = useState("");
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState<string | null>(null);

  const submit = async () => {
    setBusy(true);
    setErr(null);
    try {
      const data: Record<string, string> = { fee };
      for (const [k, v] of Object.entries(svc)) data[k] = v;
      await proposeSpot({ lat: at.lat, lon: at.lon, kind, name, data, note, overnight });
      onSaved("Díky! Místo zkontrolujeme a pak se objeví na mapě.");
    } catch (x) {
      setErr((x as Error).message);
    } finally {
      setBusy(false);
    }
  };

  return (
    <div className="sheet-backdrop" onClick={onClose}>
      <div className="sheet propose" role="dialog" aria-label="Přidat místo" onClick={(e) => e.stopPropagation()}>
        <h2>Přidat nové místo</h2>
        <p className="muted small">
          Poloha: {at.lat.toFixed(5)}, {at.lon.toFixed(5)} (křížek na mapě). Místo uvidí ostatní až po naší kontrole.
        </p>
        <label className="field">
          <span>Co to je</span>
          <select value={kind} onChange={(e) => setKind(e.target.value)}>
            {KINDS.map(([k, l]) => <option key={k} value={k}>{l}</option>)}
          </select>
        </label>
        <label className="field">
          <span>Název (volitelně)</span>
          <input value={name} maxLength={120} onChange={(e) => setName(e.target.value)} placeholder="např. Stání u rybníka Hejtman" />
        </label>
        <div className="op-row"><span>Dá se tu přespat?</span>
          <Seg value={overnight} onChange={setOvernight} opts={[["yes", "Ano"], ["no", "Ne"], ["unknown", "Nevím"]]} />
        </div>
        <div className="op-row"><span>Cena</span>
          <Seg value={fee} onChange={setFee} opts={[["free", "Zdarma"], ["paid", "Placené"], ["unknown", "Nevím"]]} />
        </div>
        {SVCS.map(([k, l]) => (
          <div key={k} className="op-row"><span>{l}</span>
            <Seg value={svc[k] ?? "unknown"} onChange={(v) => setSvc({ ...svc, [k]: v })} opts={[["yes", "Ano"], ["no", "Ne"], ["unknown", "Nevím"]]} />
          </div>
        ))}
        <label className="field">
          <span>Popis pro ostatní (volitelně)</span>
          <textarea rows={3} maxLength={1000} value={note} onChange={(e) => setNote(e.target.value)}
            placeholder="Příjezd, povrch, kolik vozů se vejde, hluk…" />
        </label>
        {err && <p className="error">{err}</p>}
        <div className="actions">
          <button className="ghost" onClick={onClose}>Zrušit</button>
          <button className="primary" disabled={busy} onClick={submit}>{busy ? "Odesílám…" : "Odeslat ke kontrole"}</button>
        </div>
      </div>
    </div>
  );
}
