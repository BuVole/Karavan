import {
  Bath,
  Caravan,
  Droplet,
  House,
  HeartHandshake,
  MessageCircle,
  MapPin,
  SquareParking,
  Tent,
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

// Ikony druhů míst (mapa, legenda, seznam)
export const KIND_ICON: Record<string, LucideIcon> = {
  campsite: Tent,
  caravan_site: Caravan,
  aire: Caravan,
  parking: SquareParking,
  private_host: House,
  dump_station: Bath,
  service_only: Droplet,
  user_tip: HeartHandshake,
  user_mention: MessageCircle,
  other: MapPin,
};

export function KindIcon({ k, size = 16 }: { k: string; size?: number }) {
  const I = KIND_ICON[k] ?? MapPin;
  return <I size={size} strokeWidth={2.2} aria-hidden />;
}
