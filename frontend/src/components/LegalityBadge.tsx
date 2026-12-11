import { LEGALITY, verifiedText } from "../labels";
import type { LegalityDisplay } from "../types";

export default function LegalityBadge({
  legality,
  verifiedAt,
  compact,
}: {
  legality: LegalityDisplay;
  verifiedAt: string | null;
  compact?: boolean;
}) {
  const l = LEGALITY[legality];
  return (
    <span className={`badge legality-${legality}`}>
      <span className="badge-dot" style={{ background: l.color, borderColor: l.stroke }} />
      {l.label}
      {!compact && legality !== "osm_hint" && <span className="badge-sub"> · {verifiedText(verifiedAt, legality)}</span>}
    </span>
  );
}
