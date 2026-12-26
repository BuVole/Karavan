export type Svc = "yes" | "no" | "customers_only" | "unknown";
export type LegalityDisplay = "overnight_allowed" | "osm_hint" | "day_only" | "forbidden" | "unknown";
export type ServiceKey = "water" | "dump_station" | "electricity" | "laundry" | "sanitary";
export type LegalityMode = "allowed" | "allowed_or_unknown" | "all";

export interface SpotListItem {
  id: string;
  name: string | null;
  /** pojmenovaný kemp, ve kterém leží nepojmenovaná výlevka / voda / stání */
  parent_name?: string | null;
  spot_kind: string;
  lon: number;
  lat: number;
  legality_display: LegalityDisplay;
  legality_verified_at: string | null;
  freshness_score: number;
  freshness_at: string | null;
  fee: "free" | "paid" | "unknown" | "conditional";
  is_demo: boolean;
  water: Svc;
  dump_station: Svc;
  electricity: Svc;
  laundry: Svc;
  toilets: Svc;
  showers: Svc;
  full_reports: number;
  distance_m: number | null;
  along_km?: number;
  vehicle_fit: 0 | 1 | 2 | 3; // 3 = vejde se podle odhadu z leteckého snímku
}

export interface SpotDetail extends SpotListItem {
  parent_id?: string | null;
  legality_note: string | null;
  legality_basis: string | null;
  allows_motorhome: "yes" | "no" | "unknown";
  allows_caravan: "yes" | "no" | "unknown";
  max_length_m: number | null;
  max_height_m: number | null;
  max_width_m: number | null;
  max_weight_t: number | null;
  maxstay_hours: number | null;
  price_note: string | null;
  opening_hours: string | null;
  field_sources: Record<string, string | null>;
  sources: { source_kind: string; source_name: string; external_id: string | null; source_url: string | null; license: string }[];
  occupancy_24h: { state: string; n: number; last_at: string }[];
  safety_12m: { type: string; n: number; last_on: string | null }[];
  reviews: { id: string; rating: number; body: string | null; visited_on: string | null; created_at: string; author: string }[];
  rules: { title: string; body_md: string; updated_at: string; disclaimer: string } | null;
  disclaimer: string;
  info?: SpotInfo;
  nearby?: Nearby[];
}

export interface SpotInfo {
  website?: string; phone?: string; email?: string; description?: string; vehicle?: Record<string, { num?: number; text?: string; src?: string; src_label?: string; at?: string }>; note?: string; note_source?: string; operator?: string; stars?: string;
  capacity?: string; capacity_caravans?: string; reservation?: string; power_supply?: string;
  swimming_pool?: string; playground?: string; bbq?: string; restaurant?: string;
  csu_category?: string; csu_pitches?: string; csu_beds?: string; csu_season?: string;
  road_limits?: RoadLimit[];
  photos?: { path: string; category: string; by?: "operator" | "user" }[];
  year_round?: "yes" | "no";
  municipality?: string;
  municipality_info?: { name: string; kind: string; parent: string | null } | null;
}

export interface RoadLimit {
  kind: "height" | "weight" | "width" | "length";
  value: number; distance_m: number; highway: string | null; name: string | null;
  lat?: number; lon?: number;
}

export interface Nearby {
  kind: "lpg" | "fuel" | "supermarket" | "laundry";
  name: string | null; brand: string | null; opening_hours: string | null;
  distance_m: number; lat: number; lon: number;
}

export interface Alternative extends SpotListItem {
  services_match: number;
}

export interface Vehicle {
  type: "motorhome" | "van" | "car_trailer" | "other";
  length?: number;
  trailer_length?: number;
  height?: number;
  width?: number;
  weight?: number;
}

export interface Filters {
  services: ServiceKey[];
  legality: LegalityMode;
  showForbidden: boolean;
  vehicle: Vehicle | null;
  strictFit: boolean;
  extra?: ExtraFilter[];
}

export type ExtraFilter = "free" | "year_round" | "pets";
