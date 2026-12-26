// Statické stránky míst pro vyhledávače a sdílení (spouští se po `vite build`, Node 22 s --experimental-strip-types).
// Data: veřejné API api_offline_pack (všechna zveřejněná místa i s detailem). Výstup do dist/:
//   misto/<slug>/index.html, mista/index.html, sitemap.xml, robots.txt
import { mkdirSync, writeFileSync } from "node:fs";
import { spotSummary } from "../src/summary.ts";
import { spotPath, spotSlug } from "../src/slug.ts";

const URL_ = process.env.VITE_SUPABASE_URL!;
const KEY = process.env.VITE_SUPABASE_ANON_KEY!;
const SITE = (process.env.SITE_URL ?? "https://buvole.github.io/Karavan/").replace(/\/?$/, "/");
const OUT = "dist";

type Item = Record<string, any> & { id: string; name: string | null; spot_kind: string; lat: number; lon: number };

const KIND: Record<string, string> = {
  campsite: "Kemp", caravan_site: "Stání pro obytné vozy", aire: "Stání pro obytné vozy", parking: "Parkoviště",
  private_host: "Soukromý hostitel", dump_station: "Výlevka", service_only: "Voda", other: "Místo",
};
const LEG: Record<string, string> = {
  overnight_allowed: "Přespání povoleno", osm_hint: "Přespání povoleno podle OSM (neověřeno)", unknown: "Pravidla přespání neznámá",
  day_only: "Jen přes den", forbidden: "Přespání zakázáno",
};
const SVC: [string, string][] = [["electricity", "Elektřina"], ["water", "Voda"], ["dump_station", "Výlevka"], ["toilets", "WC"],
  ["showers", "Sprchy"], ["laundry", "Prádelna"], ["wifi", "Wi‑Fi"], ["pets", "Psi"]];
const SV: Record<string, string> = { yes: "ano", no: "ne", customers_only: "jen hosté", unknown: "?" };

const esc = (s: unknown) => String(s ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]!);
const title = (s: Item) => s.name || `${KIND[s.spot_kind] ?? "Místo"}${s.info?.municipality ? ` u obce ${s.info.municipality}` : ""}`;

const CSS = `body{margin:0;font:16px/1.55 system-ui,-apple-system,"Segoe UI",sans-serif;color:#1d2a24;background:#f4f2ec}
main{max-width:720px;margin:0 auto;padding:20px 18px 60px}a{color:#2f6b4f}h1{font-size:1.8rem;margin:6px 0 4px;line-height:1.2}
.top{display:flex;align-items:center;gap:8px;text-decoration:none;font-weight:700;color:#1d2a24}.k{color:#5d6b64;font-size:.9rem;text-transform:uppercase;letter-spacing:.04em}
.leg{display:inline-block;padding:3px 10px;border-radius:999px;background:#e5efe8;font-size:.85rem;font-weight:600;margin:6px 0}
.card{background:#fff;border:1px solid #e2dfd6;border-radius:16px;padding:14px 16px;margin:14px 0}
.btns{display:flex;gap:8px;flex-wrap:wrap;margin:14px 0}.btn{display:inline-block;padding:11px 16px;border-radius:12px;background:#2f6b4f;color:#fff;text-decoration:none;font-weight:600}
.btn.l{background:#fff;color:#2f6b4f;border:1px solid #2f6b4f}table{width:100%;border-collapse:collapse}td{padding:5px 0;border-bottom:1px dashed #e2dfd6}
td:last-child{text-align:right;font-weight:600}small,.m{color:#5d6b64}ul.l{columns:2;padding-left:18px}@media(max-width:520px){ul.l{columns:1}}`;

function page(s: Item, base: string): string {
  const t = title(s);
  const sum = spotSummary(s as never);
  const desc = sum.join(" ").slice(0, 300);
  const url = SITE + spotPath(s as never);
  const app = `${SITE}?misto=${s.id}`;
  const nav = `https://www.google.com/maps/dir/?api=1&destination=${s.lat},${s.lon}`;
  const info = s.info ?? {};
  const ld = {
    "@context": "https://schema.org", "@type": ["campsite", "campground"].includes(s.spot_kind) || s.spot_kind === "campsite" ? "Campground" : "Place",
    name: t, description: desc, url, geo: { "@type": "GeoCoordinates", latitude: s.lat, longitude: s.lon },
    ...(info.municipality ? { address: { "@type": "PostalAddress", addressLocality: info.municipality, addressCountry: "CZ" } } : {}),
    ...(info.website ? { sameAs: info.website } : {}), ...(info.phone ? { telephone: info.phone } : {}),
    ...(s.fee === "free" ? { isAccessibleForFree: true } : {}),
    amenityFeature: SVC.filter(([k]) => s[k] === "yes").map(([, l]) => ({ "@type": "LocationFeatureSpecification", name: l, value: true })),
  };
  return `<!doctype html><html lang="cs"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>${esc(t)} – ${esc(KIND[s.spot_kind] ?? "místo")} pro obytné vozy | Stání</title>
<meta name="description" content="${esc(desc)}"><link rel="canonical" href="${esc(url)}">
<meta property="og:type" content="place"><meta property="og:title" content="${esc(t)}"><meta property="og:description" content="${esc(desc)}">
<meta property="og:url" content="${esc(url)}"><meta property="og:image" content="${SITE}og.png"><meta property="og:locale" content="cs_CZ">
<meta name="twitter:card" content="summary_large_image"><link rel="icon" href="${base}icon.svg">
<script type="application/ld+json">${JSON.stringify(ld).replace(/</g, "\\u003c")}</script><style>${CSS}</style></head>
<body><main>
<a class="top" href="${base}"><img src="${base}icon.svg" width="28" height="28" alt=""> Stání – místa pro karavanisty</a>
<p class="k">${esc(KIND[s.spot_kind] ?? "Místo")}${info.municipality ? ` · ${esc(info.municipality)}` : ""}</p>
<h1>${esc(t)}</h1>
<span class="leg">${esc(LEG[s.legality_display] ?? LEG.unknown)}</span>
<div class="card"><p>${esc(sum.join(" "))}</p>${info.description ? `<p><i>„${esc(info.description)}“</i> <small>– popis z OpenStreetMap</small></p>` : ""}</div>
<div class="btns"><a class="btn" href="${esc(app)}">Otevřít v mapě Stání</a><a class="btn l" href="${esc(nav)}" rel="nofollow">Navigovat</a></div>
<div class="card"><table>${SVC.map(([k, l]) => `<tr><td>${l}</td><td>${SV[s[k]] ?? "?"}</td></tr>`).join("")}
<tr><td>Obytné vozy</td><td>${SV[s.allows_motorhome] ?? "?"}</td></tr><tr><td>Karavany</td><td>${SV[s.allows_caravan] ?? "?"}</td></tr></table></div>
${info.website || info.phone ? `<div class="card">${info.website ? `<p>Web: <a href="${esc(info.website)}" rel="nofollow noopener">${esc(info.website)}</a></p>` : ""}${info.phone ? `<p>Telefon: ${esc(info.phone)}</p>` : ""}</div>` : ""}
<p class="m"><small>Poloha ${s.lat.toFixed(5)}, ${s.lon.toFixed(5)}. Údaje z OpenStreetMap (© přispěvatelé OSM, ODbL), registru ČSÚ (CC BY 4.0),
od provozovatelů a uživatelů Stání. Mohou být neúplné – na místě vždy platí značení. <a href="${SITE}?doplnit=${s.id}">Navrhnout úpravu</a>.</small></p>
<p class="m"><small><a href="${base}mista/">Všechna místa</a></small></p>
</main></body></html>`;
}

async function main() {
  const r = await fetch(`${URL_}/rest/v1/rpc/api_offline_pack`, {
    method: "POST", headers: { apikey: KEY, Authorization: `Bearer ${KEY}`, "Content-Type": "application/json" }, body: "{}",
  });
  if (!r.ok) throw new Error(`api_offline_pack: HTTP ${r.status}`);
  // tipy od karavanistů jsou neověřená místa, do vyhledávačů je nedáváme
  const items: Item[] = ((await r.json()).items as Item[]).filter((s) => s.spot_kind !== "user_tip" && s.spot_kind !== "user_mention");
  const today = new Date().toISOString().slice(0, 10);
  const urls: string[] = [SITE, SITE + "mista/"];
  for (const s of items) {
    const p = spotPath(s as never);
    mkdirSync(`${OUT}/${p}`, { recursive: true });
    writeFileSync(`${OUT}/${p}index.html`, page(s, "../../"));
    urls.push(SITE + p);
  }
  // přehled všech míst (pro procházení vyhledávačem i lidmi)
  const byKind = new Map<string, Item[]>();
  for (const s of items) (byKind.get(s.spot_kind) ?? byKind.set(s.spot_kind, []).get(s.spot_kind)!).push(s);
  const sections = [...byKind.entries()].sort((a, b) => b[1].length - a[1].length).map(([k, list]) =>
    `<h2>${esc(KIND[k] ?? k)} (${list.length})</h2><ul class="l">${list.sort((a, b) => title(a).localeCompare(title(b), "cs"))
      .map((s) => `<li><a href="../${spotPath(s as never)}">${esc(title(s))}</a>${s.info?.municipality && s.name ? ` <small>${esc(s.info.municipality)}</small>` : ""}</li>`).join("")}</ul>`).join("");
  mkdirSync(`${OUT}/mista`, { recursive: true });
  writeFileSync(`${OUT}/mista/index.html`, `<!doctype html><html lang="cs"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Všechna místa pro obytné vozy a karavany v Česku | Stání</title>
<meta name="description" content="Přehled ${items.length} kempů, stání a míst pro obytné vozy a karavany v Česku – služby, pravidla přespání, omezení příjezdu.">
<link rel="canonical" href="${SITE}mista/"><link rel="icon" href="../icon.svg"><style>${CSS}</style></head><body><main>
<a class="top" href="../"><img src="../icon.svg" width="28" height="28" alt=""> Stání – místa pro karavanisty</a>
<h1>Místa pro obytné vozy a karavany v Česku</h1><p class="m">${items.length} míst. <a href="../">Otevřít mapu</a></p>${sections}</main></body></html>`);
  writeFileSync(`${OUT}/sitemap.xml`, `<?xml version="1.0" encoding="UTF-8"?>\n<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">\n${urls
    .map((u) => `<url><loc>${esc(u)}</loc><lastmod>${today}</lastmod></url>`).join("\n")}\n</urlset>\n`);
  writeFileSync(`${OUT}/robots.txt`, `User-agent: *\nAllow: /\nSitemap: ${SITE}sitemap.xml\n`);
  console.log(`SEO: ${items.length} stránek míst, sitemap ${urls.length} adres`);
  void spotSlug;
}
main().catch((e) => { console.error(e); process.exit(1); });
