import { layers, namedFlavor } from "@protomaps/basemaps";
import type { ExpressionSpecification, StyleSpecification } from "@maplibre/maplibre-gl-style-spec";
import {
  AttributionControl,
  Map as MLMap,
  NavigationControl,
  ScaleControl,
  addProtocol,
  setWorkerUrl,
  type GeoJSONSource,
  type MapLayerMouseEvent,
} from "maplibre-gl";
import "maplibre-gl/dist/maplibre-gl.css";
import workerUrl from "maplibre-gl/dist/maplibre-gl-worker.mjs?url";
import { Protocol } from "pmtiles";
import { useEffect, useRef } from "react";
import { LEGALITY } from "../labels";
import type { SpotListItem } from "../types";

const PMTILES_URL = import.meta.env.VITE_PMTILES_URL as string | undefined;
const GLYPHS =
  (import.meta.env.VITE_GLYPHS_URL as string | undefined) ??
  "https://protomaps.github.io/basemaps-assets/fonts/{fontstack}/{range}.pbf";
const SPRITE = (import.meta.env.VITE_SPRITE_URL as string | undefined) ??
  "https://protomaps.github.io/basemaps-assets/sprites/v4/light";

// Uvedení zdroje musí být vidět bez klikání (zadání 4.4, OSMF Attribution Guidelines)
const OSM_ATTRIBUTION =
  'Mapová data © <a href="https://www.openstreetmap.org/copyright" target="_blank" rel="noopener">OpenStreetMap contributors</a>, dostupná pod ODbL';

// MapLibre 6 v bundleru: worker musí mít explicitní URL, jinak se mapa nenačte
setWorkerUrl(workerUrl);

let protocolAdded = false;

function baseStyle(): StyleSpecification {
  if (PMTILES_URL) {
    if (!protocolAdded) {
      addProtocol("pmtiles", new Protocol().tile);
      protocolAdded = true;
    }
    return {
      version: 8,
      glyphs: GLYPHS,
      sprite: SPRITE,
      sources: {
        protomaps: { type: "vector", url: `pmtiles://${PMTILES_URL}`, attribution: OSM_ATTRIBUTION },
      },
      layers: layers("protomaps", namedFlavor("light"), { lang: "cs" }),
    };
  }
  // Jen pro lokální vývoj bez vlastního PMTiles. Produkce NESMÍ používat tile.openstreetmap.org
  // (Tile Usage Policy). Nastavte VITE_PMTILES_URL.
  return {
    version: 8,
    glyphs: GLYPHS,
    sources: {
      osm: {
        type: "raster",
        tiles: ["https://tile.openstreetmap.org/{z}/{x}/{y}.png"],
        tileSize: 256,
        maxzoom: 19,
        attribution: OSM_ATTRIBUTION,
      },
    },
    layers: [{ id: "osm", type: "raster", source: "osm" }],
  };
}

function legalityMatch(prop: "color" | "stroke") {
  return [
    "match",
    ["get", "legality_display"],
    ...Object.entries(LEGALITY).flatMap(([k, v]) => [k, v[prop]]),
    LEGALITY.unknown[prop],
  ] as unknown as ExpressionSpecification;
}

interface Props {
  spots: SpotListItem[];
  selectedId: string | null;
  flyTo: { lon: number; lat: number; zoom?: number; key: number } | null;
  onBounds: (bbox: [number, number, number, number], zoom: number) => void;
  onSelect: (id: string | null) => void;
}

export default function MapView({ spots, selectedId, flyTo, onBounds, onSelect }: Props) {
  const el = useRef<HTMLDivElement>(null);
  const map = useRef<MLMap | null>(null);
  const cb = useRef({ onBounds, onSelect });
  cb.current = { onBounds, onSelect };

  useEffect(() => {
    if (!el.current) return;
    const m = new MLMap({
      container: el.current,
      style: baseStyle(),
      center: [15.4, 49.8],
      zoom: 6.6,
      maxZoom: 18,
      attributionControl: false,
    });
    map.current = m;
    if (import.meta.env.DEV) (window as unknown as { __map: MLMap }).__map = m; // ladění v konzoli
    m.addControl(new AttributionControl({ compact: false }), "bottom-left");
    m.addControl(new NavigationControl({ showCompass: false }), "top-right");
    m.addControl(new ScaleControl({ unit: "metric" }), "top-right");

    const emit = () => {
      const b = m.getBounds();
      cb.current.onBounds([b.getWest(), b.getSouth(), b.getEast(), b.getNorth()], m.getZoom());
    };

    // style.load nečeká na dlaždice podkladu: piny se ukážou i offline / při výpadku basemapy
    m.once("style.load", () => {
      m.addSource("spots", {
        type: "geojson",
        data: { type: "FeatureCollection", features: [] },
        cluster: true,
        clusterRadius: 44,
        clusterMaxZoom: 11,
      });
      m.addLayer({
        id: "clusters",
        type: "circle",
        source: "spots",
        filter: ["has", "point_count"],
        paint: {
          "circle-color": "#1f3a2e",
          "circle-opacity": 0.85,
          "circle-radius": ["step", ["get", "point_count"], 16, 10, 20, 50, 26],
          "circle-stroke-width": 2,
          "circle-stroke-color": "#f6f4ee",
        },
      });
      m.addLayer({
        id: "cluster-count",
        type: "symbol",
        source: "spots",
        filter: ["has", "point_count"],
        layout: { "text-field": ["get", "point_count_abbreviated"], "text-size": 13, "text-font": ["Noto Sans Medium"] },
        paint: { "text-color": "#ffffff" },
      });
      m.addLayer({
        id: "spot",
        type: "circle",
        source: "spots",
        filter: ["!", ["has", "point_count"]],
        paint: {
          "circle-color": legalityMatch("color"),
          "circle-stroke-color": legalityMatch("stroke"),
          "circle-stroke-width": ["case", ["==", ["get", "id"], ""], 5, 2.5],
          "circle-radius": ["interpolate", ["linear"], ["zoom"], 7, 6, 14, 10],
          // dnes hlášeno plno -> průhlednější
          "circle-opacity": ["case", [">", ["get", "full_reports"], 0], 0.55, 1],
        },
      });
      m.on("click", "clusters", async (e: MapLayerMouseEvent) => {
        const f = e.features?.[0];
        if (!f) return;
        const src = m.getSource("spots") as GeoJSONSource;
        const zoom = await src.getClusterExpansionZoom(f.properties.cluster_id);
        m.easeTo({ center: (f.geometry as unknown as { coordinates: [number, number] }).coordinates, zoom });
      });
      m.on("click", "spot", (e: MapLayerMouseEvent) => {
        const id = e.features?.[0]?.properties?.id as string | undefined;
        cb.current.onSelect(id ?? null);
      });
      m.on("click", (e: MapLayerMouseEvent) => {
        const hit = m.queryRenderedFeatures(e.point, { layers: ["spot", "clusters"] });
        if (!hit.length) cb.current.onSelect(null);
      });
      for (const l of ["spot", "clusters"]) {
        m.on("mouseenter", l, () => (m.getCanvas().style.cursor = "pointer"));
        m.on("mouseleave", l, () => (m.getCanvas().style.cursor = ""));
      }
      emit();
    });
    m.on("moveend", emit);
    return () => m.remove();
  }, []);

  useEffect(() => {
    const m = map.current;
    const src = m?.getSource("spots") as GeoJSONSource | undefined;
    if (!src) return;
    src.setData({
      type: "FeatureCollection",
      features: spots.map((s) => ({
        type: "Feature",
        geometry: { type: "Point", coordinates: [s.lon, s.lat] },
        properties: { id: s.id, legality_display: s.legality_display, full_reports: s.full_reports },
      })),
    });
  }, [spots]);

  useEffect(() => {
    const m = map.current;
    if (!m?.getLayer("spot")) return;
    m.setPaintProperty("spot", "circle-stroke-width", ["case", ["==", ["get", "id"], selectedId ?? ""], 5, 2.5]);
  }, [selectedId]);

  useEffect(() => {
    if (flyTo && map.current) map.current.flyTo({ center: [flyTo.lon, flyTo.lat], zoom: flyTo.zoom ?? 11 });
  }, [flyTo]);

  return <div ref={el} className="map" aria-label="Mapa míst" />;
}
