import { useEffect, useState } from "react";
import { CheckCircle2, ArrowLeft } from "lucide-react";
import { spotDetail, operatorSubmit } from "../api";
import { KIND, spotTitle } from "../labels";
import type { SpotDetail } from "../types";

/** Veřejný formulář pro provozovatele: ?doplnit=<id místa>. Nic se nezveřejní bez schválení. */
type Tri = "yes" | "no" | "unknown";
type SvcV = "yes" | "no" | "customers_only" | "unknown";

const SVCS: [string, string][] = [
  ["electricity", "Elektřina na místě"],
  ["water", "Voda pro doplnění nádrže"],
  ["dump_station", "Výlevka chemického WC / šedé vody"],
  ["toilets", "Toalety"],
  ["showers", "Sprchy"],
  ["laundry", "Prádelna / pračka"],
  ["wifi", "Wi-Fi"],
  ["shop", "Obchod / prodej potravin"],
  ["pets", "Psi povoleni"],
];
const DIMS: [string, string, string][] = [
  ["max_length_m", "Max. délka vozidla", "m"],
  ["max_height_m", "Max. výška (i na příjezdu)", "m"],
  ["max_width_m", "Max. šířka", "m"],
  ["max_weight_t", "Max. hmotnost", "t"],
];

function Seg<T extends string>({ value, onChange, opts }: { value: T; onChange: (v: T) => void; opts: [T, string][] }) {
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

export default function OperatorForm({ id }: { id: string }) {
  const [spot, setSpot] = useState<SpotDetail | null>(null);
  const [err, setErr] = useState<string | null>(null);
  const [data, setData] = useState<Record<string, string>>({});
  const [contact, setContact] = useState({ name: "", email: "", role: "", consent: false });
  const [hp, setHp] = useState("");
  const [sending, setSending] = useState(false);
  const [done, setDone] = useState(false);

  useEffect(() => {
    document.title = "Doplnit údaje o kempu – Stání";
    spotDetail(id)
      .then((d) => {
        setSpot(d);
        const any = d as unknown as Record<string, unknown>;
        const init: Record<string, string> = {};
        for (const k of ["allows_motorhome", "allows_caravan", "fee", ...SVCS.map(([k]) => k)]) init[k] = String(any[k] ?? "unknown");
        for (const [k] of DIMS) init[k] = any[k] != null ? String(any[k]).replace(".", ",") : "";
        init.price_note = d.price_note ?? "";
        init.website = d.info?.website ?? "";
        init.phone = d.info?.phone ?? "";
        init.email = d.info?.email ?? "";
        init.season = d.info?.csu_season ?? "";
        setData(init);
      })
      .catch(() => setErr("Místo se nepodařilo načíst. Zkontrolujte prosím odkaz."));
  }, [id]);

  const set = (k: string) => (v: string) => setData((s) => ({ ...s, [k]: v }));

  async function submit(e: React.FormEvent) {
    e.preventDefault();
    setErr(null);
    const out: Record<string, string | number> = {};
    for (const [k, v] of Object.entries(data)) {
      if (!v || v === "unknown") continue;
      if (DIMS.some(([d]) => d === k)) {
        const n = Number(v.replace(",", "."));
        if (!Number.isFinite(n)) return setErr("Rozměry zadejte číslem, např. 8,5.");
        out[k] = n;
      } else out[k] = v.trim();
    }
    setSending(true);
    try {
      await operatorSubmit(id, out, contact, hp);
      setDone(true);
      window.scrollTo(0, 0);
    } catch (x) {
      setErr((x as Error).message || "Odeslání se nepovedlo.");
    } finally {
      setSending(false);
    }
  }

  const back = `${location.pathname}`;
  if (done)
    return (
      <main className="opform">
        <div className="op-done">
          <CheckCircle2 size={40} />
          <h1>Děkujeme!</h1>
          <p>Údaje jsme přijali. Po kontrole je zveřejníme s označením „od provozovatele“. Kdybychom něco potřebovali upřesnit, ozveme se na {contact.email}.</p>
          <a className="btn primary" href={back}>Otevřít mapu Stání</a>
        </div>
      </main>
    );

  return (
    <main className="opform">
      <a className="link op-back" href={back}><ArrowLeft size={16} /> Stání – místa pro karavanisty</a>
      <h1>Doplnit údaje o kempu</h1>
      {!spot && !err && <p className="muted">Načítám…</p>}
      {spot && (
        <p className="op-spot">
          <b>{spotTitle(spot)}</b> <span className="muted">· {KIND[spot.spot_kind]}</span>
        </p>
      )}
      <p className="muted">
        Stání je bezplatná aplikace pro karavanisty. Údaje, které vyplníte, zkontrolujeme a zveřejníme s označením „od provozovatele“.
        Předvyplněné hodnoty pocházejí z veřejných zdrojů – opravte, co nesedí. Co nevíte, nechte na „Nevím“.
      </p>

      {spot && (
        <form onSubmit={submit}>
          <section>
            <h3>Vozidla</h3>
            <div className="op-row"><span>Obytné vozy</span>
              <Seg<Tri> value={data.allows_motorhome as Tri} onChange={set("allows_motorhome")} opts={[["yes", "Ano"], ["no", "Ne"], ["unknown", "Nevím"]]} />
            </div>
            <div className="op-row"><span>Karavany za autem</span>
              <Seg<Tri> value={data.allows_caravan as Tri} onChange={set("allows_caravan")} opts={[["yes", "Ano"], ["no", "Ne"], ["unknown", "Nevím"]]} />
            </div>
            <div className="op-dims">
              {DIMS.map(([k, l, u]) => (
                <label key={k}><small>{l}</small>
                  <span className="op-num"><input inputMode="decimal" value={data[k] ?? ""} onChange={(e) => set(k)(e.target.value)} placeholder="bez omezení / nevím" /> {u}</span>
                </label>
              ))}
            </div>
          </section>

          <section>
            <h3>Služby</h3>
            {SVCS.map(([k, l]) => (
              <div key={k} className="op-row"><span>{l}</span>
                <Seg<SvcV> value={data[k] as SvcV} onChange={set(k)} opts={[["yes", "Ano"], ["customers_only", "Jen hosté"], ["no", "Ne"], ["unknown", "Nevím"]]} />
              </div>
            ))}
          </section>

          <section>
            <h3>Provoz a kontakt kempu</h3>
            <div className="op-row"><span>Cena</span>
              <Seg value={data.fee} onChange={set("fee")} opts={[["paid", "Placené"], ["free", "Zdarma"], ["conditional", "Podmíněně"], ["unknown", "Nevím"]]} />
            </div>
            <label className="op-field"><small>Cena za noc pro obytný vůz (volitelně)</small>
              <input value={data.price_note ?? ""} maxLength={200} onChange={(e) => set("price_note")(e.target.value)} placeholder="např. 450 Kč / noc vč. 2 osob" /></label>
            <label className="op-field"><small>Sezóna</small>
              <input value={data.season ?? ""} maxLength={200} onChange={(e) => set("season")(e.target.value)} placeholder="např. 1. 5. – 30. 9., nebo celoročně" /></label>
            <label className="op-field"><small>Web kempu</small>
              <input value={data.website ?? ""} maxLength={300} onChange={(e) => set("website")(e.target.value)} /></label>
            <label className="op-field"><small>Telefon pro hosty</small>
              <input value={data.phone ?? ""} maxLength={100} onChange={(e) => set("phone")(e.target.value)} /></label>
            <label className="op-field"><small>E-mail pro hosty</small>
              <input value={data.email ?? ""} maxLength={200} onChange={(e) => set("email")(e.target.value)} /></label>
            <label className="op-field"><small>Poznámka pro karavanisty (volitelně)</small>
              <textarea value={data.note ?? ""} maxLength={400} rows={3} onChange={(e) => set("note")(e.target.value)} placeholder="např. příjezd jen z jihu, pod mostem 3,2 m" /></label>
          </section>

          <section>
            <h3>Kdo údaje posílá</h3>
            <p className="muted small">Kontakt nezveřejňujeme. Použijeme ho jen k ověření, že údaje posílá provozovatel.</p>
            <label className="op-field"><small>Jméno</small>
              <input required value={contact.name} maxLength={120} onChange={(e) => setContact({ ...contact, name: e.target.value })} /></label>
            <label className="op-field"><small>E-mail</small>
              <input required type="email" value={contact.email} maxLength={200} onChange={(e) => setContact({ ...contact, email: e.target.value })} /></label>
            <label className="op-field"><small>Vztah ke kempu (volitelně)</small>
              <input value={contact.role} maxLength={80} onChange={(e) => setContact({ ...contact, role: e.target.value })} placeholder="majitel, recepce, správce…" /></label>
            <input className="hp" tabIndex={-1} autoComplete="off" value={hp} onChange={(e) => setHp(e.target.value)} aria-hidden="true" name="company_url" />
            <label className="op-consent">
              <input type="checkbox" required checked={contact.consent} onChange={(e) => setContact({ ...contact, consent: e.target.checked })} />
              <span>Souhlasím, že Stání použije můj kontakt k ověření těchto údajů. Údaje o kempu mohou být zveřejněny v aplikaci.</span>
            </label>
          </section>

          {err && <p className="error">{err}</p>}
          <button className="btn primary big" disabled={sending}>{sending ? "Odesílám…" : "Odeslat údaje"}</button>
        </form>
      )}
      {err && !spot && <p className="error">{err}</p>}
    </main>
  );
}
