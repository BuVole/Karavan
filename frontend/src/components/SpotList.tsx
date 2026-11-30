import { KIND, km } from "../labels";
import type { SpotListItem } from "../types";
import LegalityBadge from "./LegalityBadge";
import ServiceIcons from "./ServiceIcons";

export default function SpotList({
  spots,
  sort,
  onSort,
  onOpen,
}: {
  spots: SpotListItem[];
  sort: "distance" | "freshness";
  onSort: (s: "distance" | "freshness") => void;
  onOpen: (s: SpotListItem) => void;
}) {
  const sorted = [...spots].sort((a, b) =>
    sort === "freshness"
      ? b.freshness_score - a.freshness_score
      : (a.distance_m ?? Infinity) - (b.distance_m ?? Infinity) || b.vehicle_fit - a.vehicle_fit,
  );
  return (
    <div className="list">
      <div className="list-head">
        <span>{spots.length} míst ve výřezu</span>
        <select value={sort} onChange={(e) => onSort(e.target.value as "distance" | "freshness")} aria-label="Řazení">
          <option value="distance">Podle vzdálenosti</option>
          <option value="freshness">Podle čerstvosti</option>
        </select>
      </div>
      {sorted.map((s) => (
        <button key={s.id} className="list-item" onClick={() => onOpen(s)}>
          <div className="card-title">
            {s.name ?? KIND[s.spot_kind]} {s.is_demo && <span className="demo">DEMO</span>}
          </div>
          <div className="card-meta">
            {KIND[s.spot_kind]}
            {s.distance_m != null && ` · ${km(s.distance_m)}`}
          </div>
          <LegalityBadge legality={s.legality_display} verifiedAt={s.legality_verified_at} />
          <ServiceIcons spot={s} max={4} />
        </button>
      ))}
      {spots.length === 0 && <p className="muted pad">Ve výřezu nic neodpovídá filtrům. Zkuste oddálit mapu nebo vypnout některý filtr.</p>}
    </div>
  );
}
