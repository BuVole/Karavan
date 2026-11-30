import type { LegalityDisplay, ServiceKey, Svc } from "./types";

// Štítky a barvy legality (zadání 6.7) + 5. stav „podle OSM, neověřeno“ (ROZHODNUTI.md bod 3)
export const LEGALITY: Record<LegalityDisplay, { label: string; color: string; stroke: string }> = {
  overnight_allowed: { label: "Přespání povoleno", color: "#2e8b57", stroke: "#1d5c39" },
  osm_hint: { label: "Podle OSM, neověřeno", color: "#cfe9d9", stroke: "#2e8b57" },
  day_only: { label: "Jen denní stání", color: "#3a78c2", stroke: "#24538a" },
  forbidden: { label: "Zakázáno", color: "#c8402f", stroke: "#8c2a1f" },
  unknown: { label: "Neznámo", color: "#9aa0a6", stroke: "#6b7075" },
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
  service_only: "Jen servis",
  other: "Jiné",
};

export const SOURCE: Record<string, string> = {
  osm: "OpenStreetMap",
  partner: "Partner",
  editorial: "Redakce",
  official: "Oficiální seznam",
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
