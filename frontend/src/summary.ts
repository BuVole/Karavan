// Krátký popis místa v pár větách – skládá se jen z údajů, které o místě máme (nic se nedomýšlí).
// Funguje i offline (data jsou v detailu i v offline balíčku).
import type { SpotDetail } from "./types";

type Svc = "yes" | "no" | "customers_only" | "unknown" | undefined;
const cs = (n: number | string) => String(n).replace(".", ",");
const dist = (m: number) => (m < 1000 ? `${Math.round(m / 10) * 10} m` : `${cs(Math.round(m / 100) / 10)} km`);

const KIND_SENT: Record<string, string> = {
  campsite: "Kemp",
  caravan_site: "Stání pro obytné vozy",
  aire: "Stání pro obytné vozy",
  parking: "Parkoviště, kde se dá zastavit s obytným vozem",
  private_host: "Soukromý hostitel, který nabízí místo pro obytný vůz",
  dump_station: "Výlevka pro chemické WC a šedou vodu",
  service_only: "Místo, kde se dá doplnit voda",
  other: "Místo",
};

function list(items: string[]) {
  if (items.length <= 1) return items.join("");
  return `${items.slice(0, -1).join(", ")} a ${items[items.length - 1]}`;
}

export function spotSummary(d: SpotDetail): string[] {
  const out: string[] = [];
  const info = d.info ?? {};
  const any = d as unknown as Record<string, unknown>;

  // 1) co to je a kde
  let s = KIND_SENT[d.spot_kind] ?? "Místo";
  const mi = info.municipality_info;
  if (mi?.kind === "suburb" && mi.parent && mi.parent !== mi.name) s += ` v části ${mi.name}, ${mi.parent}`;
  else if (mi?.kind === "city" || mi?.kind === "town") s += ` ve městě ${mi.name}`;
  else if (info.municipality) s += ` u obce ${info.municipality}`;
  if (d.parent_name && d.spot_kind !== "campsite") s += `, v areálu ${d.parent_name}`;
  if (info.stars) s += ` (${info.stars}★)`;
  out.push(s + ".");
  if (info.operator && info.operator !== d.name) out.push(`Provozuje ${info.operator}.`);

  // 2) kdy
  if (info.year_round === "yes" || info.csu_season === "Celoroční provoz" || d.opening_hours === "24/7") out.push("Otevřeno celoročně.");
  else if (info.year_round === "no" || info.csu_season === "Letní provoz") out.push("Provoz hlavně v letní sezóně.");
  else if (d.opening_hours) out.push(`Provozní doba: ${d.opening_hours}.`);

  // 3) pro koho
  const mh = d.allows_motorhome, cv = d.allows_caravan;
  const derived = d.field_sources?.allows_motorhome === "derived";
  if (mh === "yes" && cv === "yes") out.push(`Přijímá obytné vozy i karavany${derived ? " (obytné vozy odvozeno)" : ""}.`);
  else if (mh === "yes") out.push("Přijímá obytné vozy.");
  else if (cv === "yes") out.push("Přijímá karavany.");
  if (mh === "no") out.push("Obytné vozy sem nesmí.");

  // 4) služby
  const svc: [string, Svc][] = [
    ["elektřina", d.electricity as Svc], ["voda", d.water as Svc], ["výlevka", d.dump_station as Svc],
    ["sprchy", d.showers as Svc], ["WC", d.toilets as Svc], ["prádelna", d.laundry as Svc],
    ["Wi‑Fi", any.wifi as Svc], ["obchod", any.shop as Svc],
  ];
  const have = svc.filter(([, v]) => v === "yes").map(([k]) => k);
  const guests = svc.filter(([, v]) => v === "customers_only").map(([k]) => k);
  if (have.length) out.push(`Na místě: ${list(have)}.`);
  if (guests.length) out.push(`Jen pro hosty: ${list(guests)}.`);
  const missing = svc.slice(0, 3).filter(([, v]) => v === "no").map(([k]) => k);
  if (missing.length) out.push(`Bez: ${list(missing)}.`);
  if (any.pets === "yes") out.push("Psi jsou vítáni.");
  if (info.swimming_pool === "yes") out.push("Je tu bazén.");
  if (info.playground === "yes") out.push("Je tu dětské hřiště.");
  if (info.restaurant && info.restaurant !== "no") out.push("Je tu restaurace nebo občerstvení.");

  // 5) velikost
  const cap = info.capacity_caravans ?? info.csu_pitches ?? info.capacity;
  if (cap) out.push(`Kapacita zhruba ${cap} míst${info.csu_beds ? ` a ${info.csu_beds} lůžek` : ""}.`);

  // 6) cena
  if (d.fee === "free") out.push("Zdarma.");
  else if (d.price_note) out.push(`Cena: ${d.price_note}.`);
  else if (d.fee === "paid") out.push("Placené.");

  // 7) limity a příjezd
  const lim = [
    d.max_length_m != null && `délka do ${cs(d.max_length_m)} m`,
    d.max_height_m != null && `výška do ${cs(d.max_height_m)} m`,
    d.max_width_m != null && `šířka do ${cs(d.max_width_m)} m`,
    d.max_weight_t != null && `hmotnost do ${cs(d.max_weight_t)} t`,
  ].filter(Boolean) as string[];
  if (lim.length) out.push(`Omezení vozidla: ${list(lim)}.`);
  const h = info.road_limits?.find((r) => r.kind === "height");
  const w = info.road_limits?.find((r) => r.kind === "weight");
  if (h || w) out.push(`Pozor na příjezd: ${list([h && `výška max ${cs(h.value)} m`, w && `hmotnost max ${cs(w.value)} t`].filter(Boolean) as string[])} v okolí.`);

  // 8) okolí
  const near = (d.nearby ?? []).filter((n) => n.distance_m <= 10000)
    .map((n) => `${({ lpg: "LPG", fuel: "benzinka", supermarket: "obchod", laundry: "prádelna" } as const)[n.kind]} ${dist(n.distance_m)}`);
  if (near.length) out.push(`V okolí: ${list(near)}.`);

  return out;
}
