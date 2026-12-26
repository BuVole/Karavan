import { signedPhotoUrls } from "../api";
import { Camera, Fuel, Globe, Mail, Phone, ShoppingCart, WashingMachine, Flame } from "lucide-react";
import { useEffect, useState } from "react";
import { km } from "../labels";
import type { Nearby, SpotInfo } from "../types";

const YES = new Set(["yes", "true", "1", "designated"]);
const NO = new Set(["no", "false", "0"]);

function url(u: string) {
  const v = u.trim().split(/[;\s]+/)[0];
  return /^https?:\/\//i.test(v) ? v : `https://${v}`;
}
const host = (u: string) => url(u).replace(/^https?:\/\/(www\.)?/i, "").replace(/\/$/, "");

/** Kontakt, vybavení a kapacita z OSM + údaje z registru ČSÚ. */
export function InfoSection({ info, kind }: { info?: SpotInfo; kind?: string }) {
  const tip = kind === "user_tip" || kind === "user_mention";
  if (!info || Object.keys(info).length === 0) {
    return tip ? (
      <section><h3>Kontakt</h3><p className="muted small">Místo nemá provozovatele. Jde o tip od karavanistů, není koho kontaktovat.</p></section>
    ) : null;
  }
  const amen: string[] = [];
  const flag = (v: string | undefined, label: string) => v && YES.has(v.toLowerCase()) && amen.push(label);
  flag(info.swimming_pool, "bazén");
  flag(info.playground, "dětské hřiště");
  flag(info.bbq, "gril");
  if (info.restaurant && !NO.has(info.restaurant.toLowerCase())) amen.push("občerstvení / restaurace");
  if (info.power_supply && !NO.has(info.power_supply.toLowerCase()))
    amen.push(YES.has(info.power_supply.toLowerCase()) ? "přípojka elektřiny" : `přípojka elektřiny (${info.power_supply})`);
  const reservation = info.reservation && ({ yes: "možná", required: "nutná", recommended: "doporučená", no: "nelze" } as Record<string, string>)[info.reservation];

  const rows: [string, string][] = [];
  if (info.year_round) rows.push(["Celoročně", info.year_round === "yes" ? "ano" : "ne"]);
  else if (info.csu_season) rows.push(["Provoz", info.csu_season]);
  if (info.csu_pitches) rows.push(["Míst pro karavany a stany", info.csu_pitches]);
  if (info.capacity_caravans) rows.push(["Míst pro karavany", info.capacity_caravans]);
  else if (info.capacity) rows.push(["Kapacita", info.capacity]);
  if (info.csu_beds) rows.push(["Lůžek", info.csu_beds]);
  if (reservation) rows.push(["Rezervace", reservation]);
  if (info.stars) rows.push(["Hvězdičky", "★".repeat(Math.min(5, Number(info.stars) || 0)) || info.stars]);
  if (info.operator) rows.push(["Provozovatel", info.operator]);

  const hasContact = !!(info.website || info.phone || info.email);
  if (!hasContact && !rows.length && !amen.length && !tip) return null;
  return (
    <section>
      <h3>{hasContact ? "Kontakt a informace" : "Informace"}</h3>
      {!hasContact && tip && <p className="muted small">Místo nemá provozovatele. Jde o tip od karavanistů, není koho kontaktovat.</p>}
      {(info.website || info.phone || info.email) && (
        <div className="contact">
          {info.website && (
            <a className="btn small" href={url(info.website)} target="_blank" rel="noopener nofollow">
              <Globe size={15} /> {host(info.website)}
            </a>
          )}
          {info.phone && (
            <a className="btn small" href={`tel:${info.phone.split(";")[0].replace(/\s+/g, "")}`}>
              <Phone size={15} /> {info.phone.split(";")[0]}
            </a>
          )}
          {info.email && (
            <a className="btn small" href={`mailto:${info.email.split(";")[0]}`}>
              <Mail size={15} /> E-mail
            </a>
          )}
        </div>
      )}
      {rows.length > 0 && (
        <dl className="facts">
          {rows.map(([k, v]) => (
            <div key={k}><dt>{k}</dt><dd>{v}</dd></div>
          ))}
        </dl>
      )}
      {amen.length > 0 && <p className="small">Vybavení: {amen.join(", ")}</p>}
      {!tip && (hasContact || amen.length > 0 || info.csu_season || info.csu_pitches || info.capacity || info.operator) && (
        <p className="muted small src-note">
          Zdroj: OpenStreetMap{info.csu_season || info.csu_pitches ? ", registr ubytovacích zařízení ČSÚ" : ""}.
        </p>
      )}
    </section>
  );
}

const NEAR: Record<Nearby["kind"], { label: string; icon: typeof Fuel }> = {
  lpg: { label: "LPG", icon: Flame },
  fuel: { label: "Čerpací stanice", icon: Fuel },
  supermarket: { label: "Supermarket", icon: ShoppingCart },
  laundry: { label: "Prádelna", icon: WashingMachine },
};

/** Nejbližší služby z OSM (vzdušnou čarou, do 25 km). */
export function NearbySection({ items }: { items?: Nearby[] }) {
  if (!items?.length) return null;
  return (
    <section>
      <h3>V okolí <span className="h-sub">vzdušnou čarou</span></h3>
      <ul className="nearby">
        {items.map((n) => {
          const N = NEAR[n.kind];
          return (
            <li key={n.kind}>
              <a href={`https://mapy.com/fnc/v1/route?end=${n.lon},${n.lat}&routeType=car_fast`} target="_blank" rel="noopener">
                <span className="near-ic"><N.icon size={16} /></span>
                <span className="near-txt">
                  <b>{N.label}</b>
                  <small>{n.name ?? n.brand ?? "bez názvu"}{n.opening_hours === "24/7" ? " · nonstop" : ""}</small>
                </span>
                <span className="near-dist">{km(n.distance_m)}</span>
              </a>
            </li>
          );
        })}
      </ul>
      <p className="muted small src-note">Zdroj: OpenStreetMap. Klepnutím spustíte navigaci.</p>
    </section>
  );
}

type Photo = { title: string; thumb: string; page: string; author: string; license: string };
const strip = (h: string) => h.replace(/<[^>]+>/g, "").replace(/\s+/g, " ").trim();

/** Volně licencované fotky z Wikimedia Commons pořízené do 1 km od místa. */
const PHOTO_CAT: Record<string, string> = {
  showers: "Sprchy", toilets: "Toalety", dump_station: "Výlevka", pitch: "Stání", access: "Příjezd", reception: "Areál", other: "Foto",
};

/** Fotky schválené od provozovatele (soukromé úložiště, podepsané odkazy na 1 h). */
export function OwnPhotosSection({ photos }: { photos?: { path: string; category: string }[] }) {
  const [urls, setUrls] = useState<Record<string, string>>({});
  useEffect(() => {
    if (photos?.length) signedPhotoUrls(photos.map((p) => p.path)).then(setUrls, () => setUrls({}));
  }, [photos]);
  if (!photos?.length) return null;
  return (
    <section>
      <h3><Camera size={18} /> Fotky z místa</h3>
      <div className="photos">
        {photos.filter((p) => urls[p.path]).map((p) => (
          <a key={p.path} href={urls[p.path]} target="_blank" rel="noopener" className="photo">
            <img src={urls[p.path]} alt={PHOTO_CAT[p.category] ?? "Foto"} loading="lazy" />
            <span className="photo-cap">{PHOTO_CAT[p.category] ?? "Foto"}</span>
          </a>
        ))}
      </div>
    </section>
  );
}

export function PhotosSection({ lat, lon }: { lat: number; lon: number }) {
  const [photos, setPhotos] = useState<Photo[] | null>(null);
  useEffect(() => {
    const ac = new AbortController();
    const u = new URL("https://commons.wikimedia.org/w/api.php");
    u.search = new URLSearchParams({
      action: "query", format: "json", origin: "*", generator: "geosearch",
      ggscoord: `${lat}|${lon}`, ggsradius: "1000", ggsnamespace: "6", ggslimit: "12",
      prop: "imageinfo", iiprop: "url|extmetadata|mime", iiurlwidth: "480",
      iiextmetadatafilter: "Artist|LicenseShortName|ObjectName",
    }).toString();
    fetch(u, { signal: ac.signal })
      .then((r) => r.json())
      .then((j) => {
        const pages = Object.values((j?.query?.pages ?? {}) as Record<string, { title: string; imageinfo?: { mime: string; thumburl: string; descriptionurl: string; extmetadata?: Record<string, { value: string }> }[] }>);
        const out = pages
          .map((p) => ({ p, ii: p.imageinfo?.[0] }))
          .filter(({ ii }) => ii && /^image\/(jpeg|png|webp)$/.test(ii.mime))
          .slice(0, 6)
          .map(({ p, ii }) => ({
            title: strip(ii!.extmetadata?.ObjectName?.value ?? p.title.replace(/^File:|\.\w+$/g, "")),
            thumb: ii!.thumburl,
            page: ii!.descriptionurl,
            author: strip(ii!.extmetadata?.Artist?.value ?? "neznámý autor"),
            license: strip(ii!.extmetadata?.LicenseShortName?.value ?? ""),
          }));
        setPhotos(out);
      })
      .catch(() => setPhotos([]));
    return () => ac.abort();
  }, [lat, lon]);

  if (!photos?.length) return null;
  return (
    <section>
      <h3><Camera size={18} /> Fotky z okolí <span className="h-sub">do 1 km</span></h3>
      <div className="photos">
        {photos.map((p) => (
          <a key={p.page} href={p.page} target="_blank" rel="noopener" className="photo" title={p.title}>
            <img src={p.thumb} alt={p.title} loading="lazy" />
            <span className="photo-cap">{p.author}{p.license ? ` · ${p.license}` : ""}</span>
          </a>
        ))}
      </div>
      <p className="muted small src-note">Wikimedia Commons. Fotky nemusí zachycovat přímo toto místo.</p>
    </section>
  );
}
