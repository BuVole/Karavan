import {
  Bath,
  Droplet,
  ShowerHead,
  Toilet,
  WashingMachine,
  Zap,
  type LucideIcon,
} from "lucide-react";

// Ikony služeb (místo emoji – jednotný vzhled na všech systémech)
export const SVC_ICON: Record<string, LucideIcon> = {
  water: Droplet,
  dump_station: Bath,
  electricity: Zap,
  laundry: WashingMachine,
  toilets: Toilet,
  showers: ShowerHead,
  sanitary: ShowerHead,
};

export function SvcIcon({ k, size = 16 }: { k: string; size?: number }) {
  const I = SVC_ICON[k] ?? Droplet;
  return <I size={size} strokeWidth={2} aria-hidden />;
}
