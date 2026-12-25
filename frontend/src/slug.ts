// Adresa veřejné stránky místa: /misto/<název-obec>-<prvních 8 znaků id>/ (stejné v appce i v generátoru stránek)
export function slugify(s: string): string {
  return s.normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLowerCase()
    .replace(/[^a-z0-9]+/g, "-").replace(/^-+|-+$/g, "").slice(0, 70).replace(/-+$/g, "");
}
const KIND_SLUG: Record<string, string> = {
  campsite: "kemp", caravan_site: "stani", aire: "stani", parking: "parkoviste", private_host: "hostitel",
  dump_station: "vylevka", service_only: "voda", other: "misto",
};
export function spotSlug(s: { id: string; name?: string | null; spot_kind: string; info?: { municipality?: string } | null }): string {
  const base = [s.name || KIND_SLUG[s.spot_kind] || "misto", !s.name || !s.info?.municipality ? s.info?.municipality : null]
    .filter(Boolean).join(" ");
  return `${slugify(base) || "misto"}-${s.id.slice(0, 8)}`;
}
export const spotPath = (s: Parameters<typeof spotSlug>[0]) => `misto/${spotSlug(s)}/`;
