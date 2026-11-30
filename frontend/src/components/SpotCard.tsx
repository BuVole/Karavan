import { FEE, KIND, km } from "../labels";
import type { SpotListItem } from "../types";
import LegalityBadge from "./LegalityBadge";
import ServiceIcons from "./ServiceIcons";

export default function SpotCard({ spot, hasVehicle, onOpen, onClose }: { spot: SpotListItem; hasVehicle: boolean; onOpen: () => void; onClose: () => void }) {
  return (
    <div className="card" role="dialog" aria-label={spot.name ?? "Místo"}>
      <button className="x" onClick={onClose} aria-label="Zavřít">
        ×
      </button>
      <button className="card-body" onClick={onOpen}>
        <div className="card-title">
          {spot.name ?? KIND[spot.spot_kind]}
          {spot.is_demo && <span className="demo">DEMO</span>}
        </div>
        <div className="card-meta">
          {KIND[spot.spot_kind]}
          {spot.distance_m != null && ` · ${km(spot.distance_m)}`}
          {spot.fee !== "unknown" && ` · ${FEE[spot.fee]}`}
        </div>
        <LegalityBadge legality={spot.legality_display} verifiedAt={spot.legality_verified_at} />
        <div className="card-row">
          <ServiceIcons spot={spot} max={3} />
          {hasVehicle && spot.vehicle_fit === 1 && <span className="warn-sm">limit vozidla neznámý</span>}
          {spot.full_reports > 0 && <span className="full-sm">dnes hlášeno plno</span>}
        </div>
        <div className="card-more">Detail →</div>
      </button>
    </div>
  );
}
