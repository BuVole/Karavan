import { useEffect, useState } from "react";
import { CheckCircle2, ArrowLeft, Camera, X } from "lucide-react";
import { attachOperatorPhotos, operatorMode, operatorSubmit, spotDetail, uploadSpotPhoto } from "../api";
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

const PHOTO_CATS: [string, string][] = [
  ["showers", "Sprchy"],
  ["toilets", "Toalety"],
  ["dump_station", "Výlevka"],
  ["pitch", "Místa na stání"],
  ["access", "Příjezd a brána"],
  ["reception", "Recepce a areál"],
];
const MAX_PHOTOS = 12;

/** Zmenší fotku v prohlížeči (max. 1600 px, JPEG), aby se nahrávala rychle i z mobilu. */
async function shrink(file: File): Promise<Blob> {
  const bmp = await createImageBitmap(file);
  const k = Math.min(1, 1600 / Math.max(bmp.width, bmp.height));
  const c = document.createElement("canvas");
  c.width = Math.round(bmp.width * k);
  c.height = Math.round(bmp.height * k);
  c.getContext("2d")!.drawImage(bmp, 0, 0, c.width, c.height);
  bmp.close();
  return new Promise((res, rej) => c.toBlob((b) => (b ? res(b) : rej(new Error("Fotku se nepodařilo zpracovat."))), "image/jpeg", 0.82));
}

type Pic = { id: string; category: string; blob: Blob; url: string };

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

const KEY = (() => {
  const k = new URLSearchParams(location.search).get("k");
  return k && /^[0-9a-f-]{36}$/i.test(k) ? k : null;
})();

export default function OperatorForm({ id }: { id: string }) {
  // ověřený odkaz (s klíčem z e-mailu) = provozovatel; bez klíče = návrh úpravy od kohokoli
  const [verified, setVerified] = useState(false);
  // po sloučení duplicit může odkaz mířit na staré id – vše dál podle id načteného místa
  const [sid, setSid] = useState(id);
  useEffect(() => { if (KEY) operatorMode(sid, KEY).then((m) => setVerified(m.verified), () => {}); }, [sid]);
  const [spot, setSpot] = useState<SpotDetail | null>(null);
  const [err, setErr] = useState<string | null>(null);
  const [data, setData] = useState<Record<string, string>>({});
  const [contact, setContact] = useState({ name: "", email: "", role: "", consent: false });
  const [hp, setHp] = useState("");
  const [sending, setSending] = useState(false);
  const [done, setDone] = useState(false);
  const [pics, setPics] = useState<Pic[]>([]);
  const [status, setStatus] = useState<string | null>(null);

  async function addPics(category: string, files: FileList | null) {
    if (!files) return;
    setErr(null);
    const room = MAX_PHOTOS - pics.length;
    const list = Array.from(files).filter((f) => f.type.startsWith("image/")).slice(0, room);
    if (files.length > room) setErr(`Nejvýš ${MAX_PHOTOS} fotek.`);
    const out: Pic[] = [];
    for (const f of list) {
      try {
        const blob = await shrink(f);
        out.push({ id: crypto.randomUUID(), category, blob, url: URL.createObjectURL(blob) });
      } catch {
        setErr("Některou fotku se nepodařilo načíst (podporujeme JPG, PNG, WebP).");
      }
    }
    setPics((p) => [...p, ...out]);
  }

  useEffect(() => {
    document.title = KEY ? "Doplnit údaje o kempu – Stání" : "Navrhnout úpravu místa – Stání";
    spotDetail(id)
      .then((d) => {
        setSpot(d);
        if (d.id && d.id !== id) setSid(d.id);
        const any = d as unknown as Record<string, unknown>;
        const init: Record<string, string> = {};
        for (const k of ["allows_motorhome", "allows_caravan", "fee", ...SVCS.map(([k]) => k)]) init[k] = String(any[k] ?? "unknown");
        init.year_round = d.info?.year_round ?? (d.info?.csu_season === "Celoroční provoz" ? "yes" : d.info?.csu_season ? "no" : "unknown");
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
      const r = await operatorSubmit(sid, out, contact, hp, KEY);
      if (pics.length && r.id && r.token) {
        const uploaded: { path: string; category: string }[] = [];
        for (const [i, p] of pics.entries()) {
          setStatus(`Nahrávám fotky ${i + 1}/${pics.length}…`);
          uploaded.push({ path: await uploadSpotPhoto(sid, p.blob), category: p.category });
        }
        await attachOperatorPhotos(r.id, r.token, uploaded);
      }
      setDone(true);
      window.scrollTo(0, 0);
    } catch (x) {
      setErr((x as Error).message || "Odeslání se nepovedlo.");
    } finally {
      setSending(false);
      setStatus(null);
    }
  }

  const back = `${location.pathname}`;
  if (done)
    return (
      <main className="opform">
        <div className="op-done">
          <CheckCircle2 size={40} />
          <h1>Děkujeme!</h1>
          <p>{verified ? "Údaje jsme přijali. Po kontrole je zveřejníme s označením „od provozovatele“." : "Návrh jsme přijali. Po kontrole ho zapracujeme."} Kdybychom něco potřebovali upřesnit, ozveme se na {contact.email}.</p>
          <a className="btn primary" href={back}>Otevřít mapu Stání</a>
        </div>
      </main>
    );

  return (
    <main className="opform">
      <a className="link op-back" href={back}><ArrowLeft size={16} /> Stání – místa pro karavanisty</a>
      <h1>{verified ? "Doplnit údaje o kempu" : "Navrhnout úpravu místa"}</h1>
      {verified && <p className="op-verified">✓ Osobní odkaz pro provozovatele</p>}
      {KEY && !verified && spot && <p className="error small">Tento odkaz pro provozovatele neplatí. Můžete ale navrhnout úpravu jako návštěvník.</p>}
      {!spot && !err && <p className="muted">Načítám…</p>}
      {spot && (
        <p className="op-spot">
          <b>{spotTitle(spot)}</b> <span className="muted">· {KIND[spot.spot_kind]}</span>
        </p>
      )}
      <p className="muted">
        Stání je bezplatná aplikace pro karavanisty.{" "}
        {verified
          ? "Údaje, které vyplníte, zkontrolujeme a zveřejníme s označením „od provozovatele“."
          : "Víte o místě něco, co v appce chybí nebo nesedí? Navrhněte opravu – zkontrolujeme ji a zapracujeme. Provozovatelé dostávají osobní odkaz e-mailem."}{" "}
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
            <h3><Camera size={18} /> Fotky <span className="muted small">(volitelné, nejvýš {MAX_PHOTOS})</span></h3>
            <p className="muted small">Karavanisté se nejčastěji dívají na sprchy, toalety, výlevku a na to, jak vypadá místo na stání a příjezd.
              Fotky zveřejníme po kontrole. Nahrávejte jen vlastní fotky bez osob.</p>
            {PHOTO_CATS.map(([k, l]) => (
              <div key={k} className="op-photo-row">
                <div className="op-row"><span>{l}</span>
                  <label className={`pill-btn ${pics.length >= MAX_PHOTOS ? "disabled" : ""}`}>
                    + Přidat
                    <input type="file" accept="image/jpeg,image/png,image/webp" multiple hidden disabled={pics.length >= MAX_PHOTOS}
                      onChange={(e) => { addPics(k, e.target.files); e.target.value = ""; }} />
                  </label>
                </div>
                {pics.some((p) => p.category === k) && (
                  <div className="op-thumbs">
                    {pics.filter((p) => p.category === k).map((p) => (
                      <span key={p.id} className="op-thumb">
                        <img src={p.url} alt={l} />
                        <button type="button" aria-label="Odebrat fotku" onClick={() => setPics((s) => s.filter((x) => x.id !== p.id))}><X size={14} /></button>
                      </span>
                    ))}
                  </div>
                )}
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
            <div className="op-row"><span>Otevřeno celoročně</span>
              <Seg<Tri> value={(data.year_round ?? "unknown") as Tri} onChange={set("year_round")} opts={[["yes", "Ano"], ["no", "Ne, sezónně"], ["unknown", "Nevím"]]} />
            </div>
            <label className="op-field"><small>Sezóna (od – do)</small>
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
            <p className="muted small">Kontakt nezveřejňujeme. Použijeme ho jen ke kontrole údajů, případně se zeptáme na upřesnění.</p>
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
          <button className="btn primary big" disabled={sending}>{sending ? status ?? "Odesílám…" : "Odeslat údaje"}</button>
        </form>
      )}
      {err && !spot && <p className="error">{err}</p>}
    </main>
  );
}
