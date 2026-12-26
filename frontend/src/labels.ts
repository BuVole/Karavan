import type { LegalityDisplay, ServiceKey, SpotDetail, SpotListItem, Svc, Vehicle } from "./types";

// Štítky a barvy legality (zadání 6.7) + 5. stav „podle OSM, neověřeno“ (ROZHODNUTI.md bod 3)
export const LEGALITY: Record<LegalityDisplay, { label: string; color: string; stroke: string }> = {
  overnight_allowed: { label: "Přespání povoleno", color: "#2e8b57", stroke: "#1d5c39" },
  osm_hint: { label: "Podle OSM, neověřeno", color: "#6cbf8c", stroke: "#2e8b57" },
  day_only: { label: "Jen denní stání", color: "#3a78c2", stroke: "#24538a" },
  forbidden: { label: "Zakázáno", color: "#c8402f", stroke: "#8c2a1f" },
  unknown: { label: "Neznámo", color: "#8a9198", stroke: "#5f656b" },
};

export const SERVICE_FILTERS: { key: ServiceKey; label: string; icon: string }[] = [
  { key: "water", label: "Voda", icon: "💧" },
  { key: "dump_station", label: "Výlevka", icon: "🚽" },
  { key: "electricity", label: "Elektřina", icon: "⚡" },
  { key: "laundry", label: "Prádelna", icon: "🧺" },
  { key: "sanitary", label: "Sociálka", icon: "🚿" },
];

export const SERVICE_COLS = [
  ["water", "Voda", "💧"],
  ["dump_station", "Výlevka", "🚽"],
  ["electricity", "Elektřina", "⚡"],
  ["laundry", "Prádelna", "🧺"],
  ["toilets", "Toalety", "🚻"],
  ["showers", "Sprchy", "🚿"],
] as const;

export const SVC_LABEL: Record<Svc, string> = {
  yes: "ano",
  no: "ne",
  customers_only: "jen pro hosty",
  unknown: "neznámo",
};

export const KIND: Record<string, string> = {
  campsite: "Kemp",
  caravan_site: "Stání pro obytné vozy",
  aire: "Aire / stellplatz",
  parking: "Parkoviště",
  private_host: "Soukromý hostitel",
  dump_station: "Výlevka",
  service_only: "Voda",
  user_tip: "Tip od karavanistů",
  user_mention: "Zmínka z FB skupin",
  other: "Jiné",
};

export const SOURCE: Record<string, string> = {
  osm: "OpenStreetMap",
  partner: "Partner",
  editorial: "Redakce",
  official: "Registr ČSÚ",
  ai: "Web (dohledala AI)",
  derived: "odvozeno: kemp pro karavany",
  user: "Uživatel",
};

export const FEE: Record<string, string> = {
  free: "Zdarma",
  paid: "Placené",
  conditional: "Podmíněně placené",
  unknown: "Cena neznámá",
};

export function km(m: number | null): string {
  if (m == null) return "";
  return m < 1000 ? `${Math.round(m)} m` : `${(m / 1000).toFixed(1).replace(".", ",")} km`;
}

export function verifiedText(verifiedAt: string | null, legality: LegalityDisplay): string {
  if (!verifiedAt) return legality === "osm_hint" ? "podle OSM, neověřeno na místě" : "neověřeno";
  const days = Math.floor((Date.now() - new Date(verifiedAt).getTime()) / 86_400_000);
  const when = days <= 0 ? "dnes" : days === 1 ? "včera" : `před ${days} dny`;
  return `ověřeno ${when}`;
}

export function freshnessHint(score: number, verifiedAt: string | null): string | null {
  if (!verifiedAt) return null;
  if (score >= 80) return "ověřeno nedávno";
  if (score < 50) return "ověření je starší, berte s rezervou";
  return null;
}

const cs = (n: number) => String(Math.round(n * 100) / 100).replace(".", ",");

export function needLength(v: Vehicle): number | undefined {
  if (v.type === "car_trailer" && v.length && v.trailer_length) return v.length + v.trailer_length;
  return v.length;
}

/** Porovnání vozidla s limity místa (zadání 8.2). */
export function vehicleCheck(d: SpotDetail, v: Vehicle | null): { text: string; tone: "good" | "bad" | "unk" }[] {
  if (!v) return [];
  const out: { text: string; tone: "good" | "bad" | "unk" }[] = [];
  const who = v.type === "car_trailer" ? "vaše souprava" : "váš vůz";
  const rows: [string, number | undefined, number | null, string][] = [
    ["Délka", needLength(v), d.max_length_m, "m"],
    ["Výška", v.height, d.max_height_m, "m"],
    ["Šířka", v.width, d.max_width_m, "m"],
    ["Hmotnost", v.weight, d.max_weight_t, "t"],
  ];
  const road = d.info?.road_limits ?? [];
  const roadOf: Record<string, string> = { Délka: "length", Výška: "height", Šířka: "width", Hmotnost: "weight" };
  for (const [label, val, lim, unit] of rows) {
    if (val == null) continue;
    const r = road.find((x) => x.kind === roadOf[label]);
    if (r && val > Number(r.value))
      out.push({ text: `${label}: na silnici ${r.distance_m} m od místa je omezení ${cs(Number(r.value))} ${unit}, ${who} má ${cs(val)} ${unit}. Ověřte příjezd.`, tone: "bad" });
    if (lim == null) {
      const est = label === "Délka" ? d.info?.vehicle?.aerial_fit_length_m?.num : null;
      if (est != null)
        out.push(val <= Number(est)
          ? { text: `Délka: místo délku neuvádí, podle odhadu z leteckého snímku se vejde vůz do ${cs(Number(est))} m, ${who} má ${cs(val)} m. Jde o odhad.`, tone: "good" }
          : { text: `Délka: místo délku neuvádí, podle odhadu z leteckého snímku se vejde vůz jen do ${cs(Number(est))} m, ${who} má ${cs(val)} m. Ověřte předem.`, tone: "unk" });
      continue;
    } else if (val > lim)
      out.push({ text: `${label}: ${who} ${cs(val)} ${unit}, limit ${cs(lim)} ${unit}, pravděpodobně se nevejde.`, tone: "bad" });
    else out.push({ text: `${label}: ${who} ${cs(val)} ${unit}, limit ${cs(lim)} ${unit}, vejde se.`, tone: "good" });
  }
  if (v.type === "car_trailer" && d.allows_caravan === "no") out.push({ text: "Karavan za autem zde není povolen.", tone: "bad" });
  if (v.type === "car_trailer" && d.allows_caravan === "unknown") out.push({ text: "Není známo, zda je povolen karavan za autem.", tone: "unk" });
  if ((v.type === "motorhome" || v.type === "van") && d.allows_motorhome === "no")
    out.push({ text: "Obytné vozy zde nejsou povolené.", tone: "bad" });
  return out;
}

const ok = (s: Svc) => s === "yes" || s === "customers_only";

/** Jedna věta, čím se alternativa liší (plán B, 8.3). */
export function difference(origin: SpotListItem, alt: SpotListItem): string {
  const plus = SERVICE_COLS.filter(([k]) => ok(alt[k]) && !ok(origin[k])).map(([, l]) => l.toLowerCase());
  const minus = SERVICE_COLS.filter(([k]) => ok(origin[k]) && !ok(alt[k])).map(([, l]) => l.toLowerCase());
  const parts: string[] = [];
  if (plus.length) parts.push("navíc " + plus.join(", "));
  if (minus.length) parts.push("chybí " + minus.join(", "));
  if (alt.full_reports) parts.push("dnes hlášeno plno");
  parts.push(verifiedText(alt.legality_verified_at ?? alt.freshness_at, alt.legality_display));
  const s = parts.join("; ");
  return s[0].toUpperCase() + s.slice(1) + ".";
}

/** Zobrazovaný název: vlastní jméno, jinak druh; u servisu v kempu „Výlevka · Autokemp Seč Pláž“. */
export function spotTitle(s: { name: string | null; spot_kind: string; parent_name?: string | null }): string {
  const base = s.name ?? KIND[s.spot_kind] ?? "Místo";
  return s.parent_name ? `${base} · ${s.parent_name}` : base;
}
