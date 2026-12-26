import { ChevronRight, TriangleAlert, X } from "lucide-react";
import { KindIcon } from "../icons";
import { FEE, KIND, km, spotTitle } from "../labels";
import type { SpotListItem } from "../types";
import LegalityBadge from "./LegalityBadge";
import ServiceIcons from "./ServiceIcons";

export default function SpotCard({ spot, hasVehicle, onOpen, onClose }: { spot: SpotListItem; hasVehicle: boolean; onOpen: () => void; onClose: () => void }) {
  return (
    <div className="card" role="dialog" aria-label={spot.name ?? "Místo"}>
      <button className="x" onClick={onClose} aria-label="Zavřít">
        <X size={18} />
      </button>
      <button className="card-body" onClick={onOpen}>
        <div className="card-kicker with-icon">
          <span className="kind-dot sm" data-l={spot.legality_display} data-kind={spot.spot_kind}><KindIcon k={spot.spot_kind} size={12} /></span>
          {KIND[spot.spot_kind]}
          {spot.fee !== "unknown" && <> · {FEE[spot.fee]}</>}
          {spot.is_demo && <span className="demo">DEMO</span>}
        </div>
        <div className="card-title">{spotTitle(spot)}</div>
        <div className="card-row">
          <LegalityBadge legality={spot.legality_display} verifiedAt={spot.legality_verified_at} compact />
          {spot.distance_m != null && <span className="dist">{spot.along_km != null ? `km ${String(spot.along_km).replace(".", ",")} · ${km(spot.distance_m)} od trasy` : km(spot.distance_m)}</span>}
        </div>
        <div className="card-row between">
          <ServiceIcons spot={spot} max={4} />
          <span className="card-more">Detail <ChevronRight size={16} /></span>
        </div>
        {(spot.full_reports > 0 || (hasVehicle && (spot.vehicle_fit === 1 || spot.vehicle_fit === 3))) && (
          <div className="card-flags">
            {spot.full_reports > 0 && <span className="flag bad"><TriangleAlert size={13} /> dnes hlášeno plno</span>}
            {hasVehicle && spot.vehicle_fit === 1 && <span className="flag warn">limit vozidla neznámý</span>}
            {hasVehicle && spot.vehicle_fit === 3 && <span className="flag est" title="Délku místo neuvádí, odhad z leteckého snímku">vejde se odhadem</span>}
          </div>
        )}
      </button>
    </div>
  );
}
