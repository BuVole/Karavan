import { CalendarCheck, Caravan, Coins, Dog, ShieldCheck } from "lucide-react";
import { SvcIcon } from "../icons";
import { SERVICE_FILTERS } from "../labels";
import type { ExtraFilter, Filters, ServiceKey } from "../types";

const EXTRAS: [ExtraFilter, string, typeof Coins, string][] = [
  ["free", "Zdarma", Coins, "Jen místa, kde je přespání zdarma"],
  ["year_round", "Celoročně", CalendarCheck, "Jen místa otevřená celý rok"],
  ["pets", "Se psem", Dog, "Jen místa, kde jsou výslovně povoleni psi"],
];

interface Props {
  filters: Filters;
  onChange: (f: Filters) => void;
  onVehicle: () => void;
  /** kolik míst v aktuálním výřezu mapy danou službu má */
  counts?: Partial<Record<ServiceKey, number>>;
}

export default function FilterBar({ filters, onChange, onVehicle, counts }: Props) {
  const toggle = (k: ServiceKey) =>
    onChange({
      ...filters,
      services: filters.services.includes(k) ? filters.services.filter((s) => s !== k) : [...filters.services, k],
    });
  const extra = filters.extra ?? [];
  const toggleExtra = (k: ExtraFilter) =>
    onChange({ ...filters, extra: extra.includes(k) ? extra.filter((x) => x !== k) : [...extra, k] });
  const v = filters.vehicle;
  const vehLabel = v
    ? v.type === "car_trailer"
      ? `Souprava ${fmt((v.length ?? 0) + (v.trailer_length ?? 0))} m`
      : `Vůz ${v.length ? fmt(v.length) + " m" : ""}`
    : "Moje vozidlo";

  return (
    <div className="filterbar" role="toolbar" aria-label="Filtry">
      <div className="chips">
        {SERVICE_FILTERS.map((s) => (
          <button
            key={s.key}
            className={`chip ${filters.services.includes(s.key) ? "on" : ""}`}
            aria-pressed={filters.services.includes(s.key)}
            onClick={() => toggle(s.key)}
          >
            <SvcIcon k={s.key} size={15} /> {s.label}
            {counts && counts[s.key] != null && <span className="chip-count">{counts[s.key]}</span>}
          </button>
        ))}
        {EXTRAS.map(([k, label, Icon, title]) => (
          <button key={k} className={`chip ${extra.includes(k) ? "on" : ""}`} aria-pressed={extra.includes(k)} onClick={() => toggleExtra(k)} title={title}>
            <Icon size={15} aria-hidden /> {label}
          </button>
        ))}
        <button className={`chip vehicle ${v ? "on" : ""}`} onClick={onVehicle} aria-pressed={!!v}>
          <Caravan size={16} aria-hidden /> {vehLabel}
        </button>
        <button
          className={`chip ${filters.legality === "allowed" ? "on" : ""}`}
          aria-pressed={filters.legality === "allowed"}
          onClick={() =>
            onChange({ ...filters, legality: filters.legality === "allowed" ? "allowed_or_unknown" : "allowed" })
          }
          title="Skryje místa, u kterých legalitu nevíme"
        >
          <ShieldCheck size={15} aria-hidden /> Jen povolené přespání
        </button>
      </div>
    </div>
  );
}

function fmt(n: number) {
  return String(Math.round(n * 10) / 10).replace(".", ",");
}
