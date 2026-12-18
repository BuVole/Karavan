import { ChevronRight, SearchX } from "lucide-react";
import { KindIcon } from "../icons";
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
        <span><b>{spots.length}</b> míst ve výřezu</span>
        <div className="seg-toggle sm" role="radiogroup" aria-label="Řazení">
          <button role="radio" aria-checked={sort === "distance"} className={sort === "distance" ? "on" : ""} onClick={() => onSort("distance")}>Nejblíž</button>
          <button role="radio" aria-checked={sort === "freshness"} className={sort === "freshness" ? "on" : ""} onClick={() => onSort("freshness")}>Nejčerstvější</button>
        </div>
      </div>
      <div className="list-items">
        {sorted.map((s) => (
          <button key={s.id} className="list-item" onClick={() => onOpen(s)}>
            <span className="li-kind" data-l={s.legality_display}><KindIcon k={s.spot_kind} size={18} /></span>
            <span className="li-main">
              <span className="card-kicker">
                {KIND[s.spot_kind]}
                {s.distance_m != null && ` · ${km(s.distance_m)}`}
                {s.is_demo && <span className="demo">DEMO</span>}
              </span>
              <span className="card-title">{s.name ?? KIND[s.spot_kind]}</span>
              <span className="card-row">
                <LegalityBadge legality={s.legality_display} verifiedAt={s.legality_verified_at} compact />
                <ServiceIcons spot={s} max={4} />
              </span>
            </span>
            <ChevronRight size={18} className="li-chev" />
          </button>
        ))}
      </div>
      {spots.length === 0 && (
        <div className="empty">
          <SearchX size={32} />
          <p>Ve výřezu nic neodpovídá filtrům.</p>
          <p className="muted small">Zkuste oddálit mapu nebo vypnout některý filtr.</p>
        </div>
      )}
    </div>
  );
}
