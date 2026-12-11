import { SvcIcon } from "../icons";
import { SERVICE_COLS, SVC_LABEL } from "../labels";
import type { SpotListItem } from "../types";

// Neznámé služby jsou šedé, ne zelené (zadání 8.2)
export default function ServiceIcons({ spot, max }: { spot: SpotListItem; max?: number }) {
  const known = SERVICE_COLS.filter(([k]) => spot[k] === "yes" || spot[k] === "customers_only");
  const list = max ? known.slice(0, max) : SERVICE_COLS;
  return (
    <span className="svc-icons">
      {list.map(([k, label]) => {
        const v = spot[k];
        return (
          <span key={k} className={`svc svc-${v}`} title={`${label}: ${SVC_LABEL[v]}`} aria-label={`${label}: ${SVC_LABEL[v]}`}>
            <SvcIcon k={k} size={14} />
            {!max && <small>{label}</small>}
          </span>
        );
      })}
      {max && known.length > max && <span className="svc svc-more">+{known.length - max}</span>}
      {max && known.length === 0 && <span className="svc-none">služby neznámé</span>}
    </span>
  );
}
