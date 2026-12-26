import { layers, namedFlavor } from "@protomaps/basemaps";
import type { ExpressionSpecification, StyleSpecification } from "@maplibre/maplibre-gl-style-spec";
import {
  AttributionControl,
  Map as MLMap,
  Marker,
  NavigationControl,
  ScaleControl,
  addProtocol,
  setWorkerUrl,
  type GeoJSONSource,
  type MapLayerMouseEvent,
} from "maplibre-gl";
import "maplibre-gl/dist/maplibre-gl.css";
import { createElement, type ReactElement } from "react";
import { flushSync } from "react-dom";
import { createRoot } from "react-dom/client";
import { KIND_ICON } from "../icons";
import { isDark } from "../theme";
import workerUrl from "maplibre-gl/dist/maplibre-gl-worker.mjs?url";
import { Protocol } from "pmtiles";
import { offlineFirst } from "../offline";
import { useEffect, useRef } from "react";
import { LEGALITY } from "../labels";
import type { SpotListItem } from "../types";

const PMTILES_URL = import.meta.env.VITE_PMTILES_URL as string | undefined;
const GLYPHS =
  (import.meta.env.VITE_GLYPHS_URL as string | undefined) ??
  "https://protomaps.github.io/basemaps-assets/fonts/{fontstack}/{range}.pbf";
const spriteUrl = (dark: boolean) =>
  (import.meta.env.VITE_SPRITE_URL as string | undefined) ??
  `https://protomaps.github.io/basemaps-assets/sprites/v4/${dark ? "dark" : "light"}`;
// naše vrstvy (podklad se vkládá vždy pod ně)
const OWN = new Set(["route-casing", "route-line", "spot-halo", "spot", "spot-icon", "clusters", "cluster-count", "hover-ring", "hover-pin", "hover-icon"]);

// Uvedení zdroje musí být vidět bez klikání (zadání 4.4, OSMF Attribution Guidelines)
const OSM_ATTRIBUTION =
  'Mapová data © <a href="https://www.openstreetmap.org/copyright" target="_blank" rel="noopener">OpenStreetMap contributors</a>, dostupná pod ODbL · Ubytovací zařízení © ČSÚ (CC BY 4.0)';

// MapLibre 6 v bundleru: worker musí mít explicitní URL, jinak se mapa nenačte
setWorkerUrl(workerUrl);

let protocolAdded = false;

function baseStyle(): StyleSpecification {
  if (PMTILES_URL) {
    if (!protocolAdded) {
      // dlaždice nejdřív z offline balíčku v telefonu, jinak ze serveru
      addProtocol("pmtiles", offlineFirst(new Protocol().tilev4 as never) as never);
      protocolAdded = true;
    }
    return {
      version: 8,
      glyphs: GLYPHS,
      sprite: spriteUrl(isDark()),
      sources: {
        protomaps: { type: "vector", url: `pmtiles://${PMTILES_URL}`, attribution: OSM_ATTRIBUTION },
      },
      layers: layers("protomaps", flavor(isDark()), { lang: "cs" }),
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

// Klidnější, teplejší podklad, ať vyniknou piny
function flavor(dark: boolean) {
  const f = namedFlavor(dark ? "dark" : "light");
  if (dark) return { ...f, background: "#0f1512", earth: "#161d19", water: "#1b2a33", park_a: "#18261d", park_b: "#1a2a20", wood_a: "#18261d", wood_b: "#1a2a20" };
  return { ...f, background: "#eeece6", earth: "#f3f1eb", water: "#b9d8e6", park_a: "#dfead8", park_b: "#d6e5cd", wood_a: "#dce8d4", wood_b: "#d2e2c8", buildings: "#e4e0d6" };
}

// Záloha, když se vlastní PMTiles nenačtou (výpadek, starý prohlížeč, problém s Range požadavky).
// OpenFreeMap: zdarma, bez klíče, povolené i komerční užití (openfreemap.org).
const fallbackStyle = (dark: boolean) => `https://tiles.openfreemap.org/styles/${dark ? "dark" : "positron"}`;
const FALLBACK_ATTR =
  '<a href="https://openfreemap.org" target="_blank" rel="noopener">OpenFreeMap</a> © OpenMapTiles · ' + "Data © OpenStreetMap";

async function useFallbackBasemap(m: MLMap, dark: boolean) {
  const st = (await fetch(fallbackStyle(dark)).then((r) => r.json())) as StyleSpecification;
  const own = OWN;
  for (const l of [...(m.getStyle().layers ?? [])]) if (!own.has(l.id)) m.removeLayer(l.id);
  if (m.getSource("protomaps")) m.removeSource("protomaps");
  for (const [id, src] of Object.entries(st.sources)) {
    const s = { ...src } as Record<string, unknown>;
    if (s.type === "vector") s.attribution = FALLBACK_ATTR;
    if (!m.getSource(id)) m.addSource(id, s as never);
  }
  // podklad musí jít POD všechny naše vrstvy (shluky jsou nejníž z nich)
  const before = (m.getStyle().layers ?? []).find((l) => own.has(l.id))?.id;
  for (const l of st.layers) {
    const layer = { ...l } as Record<string, unknown>;
    const layout = { ...((layer.layout as Record<string, unknown>) ?? {}) };
    // písma bereme z našich glyphů, ikony podkladu vynecháme (jiný sprite)
    if ("text-font" in layout) layout["text-font"] = ["Noto Sans Regular"];
    if ("text-field" in layout && JSON.stringify(layout["text-field"]).includes("name"))
      layout["text-field"] = ["coalesce", ["get", "name:cs"], ["get", "name"]];
    if ("icon-image" in layout) delete layout["icon-image"];
    layer.layout = layout;
    if (layer.type === "symbol" && !("text-field" in layout)) continue;
    try {
      m.addLayer(layer as never, before);
    } catch {
      /* vrstvu, kterou nejde přidat, přeskočíme */
    }
  }
}

// Přepnutí světlý/tmavý u vlastního podkladu bez nového načtení mapy
function swapProtomapsTheme(m: MLMap, dark: boolean) {
  if (!m.getSource("protomaps")) return;
  for (const l of [...(m.getStyle().layers ?? [])]) if (!OWN.has(l.id)) m.removeLayer(l.id);
  m.setSprite(spriteUrl(dark));
  const before = (m.getStyle().layers ?? []).find((l) => OWN.has(l.id))?.id;
  for (const l of layers("protomaps", flavor(dark), { lang: "cs" })) m.addLayer(l, before);
}

// Bílé ikonky druhů míst vykreslené z SVG (lucide) -> obrázky pro symbolovou vrstvu
async function addKindIcons(m: MLMap) {
  // vykreslení přes už načtený react-dom/client (bez dalšího balíku)
  const renderToStaticMarkup = (el: ReactElement) => {
    const div = document.createElement("div");
    const root = createRoot(div);
    flushSync(() => root.render(el));
    const html = div.innerHTML;
    root.unmount();
    return html;
  };
  await Promise.all(
    Object.entries(KIND_ICON).map(async ([kind, Icon]) => {
      const id = `kind-${kind}`;
      if (m.hasImage(id)) return;
      const svg = renderToStaticMarkup(createElement(Icon, { size: 48, color: "#ffffff", strokeWidth: 2.4 }));
      const img = new Image(48, 48);
      img.src = "data:image/svg+xml;charset=utf-8," + encodeURIComponent(svg);
      await img.decode();
      if (!m.hasImage(id)) m.addImage(id, img, { pixelRatio: 2 });
    }),
  );
}

const TIP_COLOR = "#b98ae0";
const TIP_STROKE = "#7b3fb3";
const MENTION_COLOR = "#f2c46b";
const MENTION_STROKE = "#b07d18";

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
  me: { lat: number; lon: number } | null;
  onBounds: (bbox: [number, number, number, number], zoom: number) => void;
  onSelect: (id: string | null) => void;
  hoveredId?: string | null;
  onHover?: (id: string | null) => void;
  route?: [number, number][] | null;
}

export default function MapView({ spots, selectedId, flyTo, me, onBounds, onSelect, hoveredId = null, onHover, route = null }: Props) {
  const el = useRef<HTMLDivElement>(null);
  const map = useRef<MLMap | null>(null);
  const cb = useRef({ onBounds, onSelect, onHover });
  cb.current = { onBounds, onSelect, onHover };

  useEffect(() => {
    if (!el.current) return;
    const m = new MLMap({
      container: el.current,
      style: baseStyle(),
      // celá ČR na první pohled; nahoře místo pro plovoucí lištu
      bounds: [[12.09, 48.55], [18.86, 51.06]],
      fitBoundsOptions: { padding: { top: 150, bottom: 40, left: 16, right: 16 } },
      maxZoom: 18,
      attributionControl: false,
    });
    map.current = m;
    if (import.meta.env.DEV) (window as unknown as { __map: MLMap }).__map = m; // ladění v konzoli
    m.addControl(new AttributionControl({ compact: false }), "bottom-left");
    m.addControl(new NavigationControl({ showCompass: false }), "bottom-right");
    m.addControl(new ScaleControl({ unit: "metric" }), "bottom-left");

    // hlídač podkladu: když do 8 s nepřijde žádná dlaždice vlastního podkladu, přepnout na zálohu
    let fellBack = false;
    const fallback = () => {
      if (fellBack || !PMTILES_URL) return;
      fellBack = true;
      useFallbackBasemap(m, isDark())
        .then(() => console.warn("[Stání] Vlastní mapový podklad se nenačetl, použita záloha OpenFreeMap."))
        .catch((e) => console.error("[Stání] záloha podkladu selhala", e));
    };
    // ?podklad=zaloha vynutí zálohu (diagnostika)
    if (new URLSearchParams(location.search).get("podklad") === "zaloha") m.once("load", fallback);
    // karta na pozadí mapu nekreslí -> hlídat jen čas, kdy je stránka vidět
    let watchdog = 0;
    const check = () => {
      if (!m.getSource("protomaps") || fellBack) return;
      if (document.hidden) {
        document.addEventListener("visibilitychange", () => (watchdog = window.setTimeout(check, 8000)), { once: true });
        return;
      }
      if (m.querySourceFeatures("protomaps", { sourceLayer: "earth" }).length === 0) fallback();
    };
    watchdog = window.setTimeout(check, 8000);
    m.on("error", (e) => {
      const sid = (e as unknown as { sourceId?: string }).sourceId;
      if (sid === "protomaps") fallback();
    });

    const emit = () => {
      const b = m.getBounds();
      cb.current.onBounds([b.getWest(), b.getSouth(), b.getEast(), b.getNorth()], m.getZoom());
    };

    // style.load nečeká na dlaždice podkladu: piny se ukážou i offline / při výpadku basemapy
    m.once("style.load", () => {
      // trasa (plán cesty) – pod piny
      m.addSource("route", { type: "geojson", data: { type: "FeatureCollection", features: [] } });
      m.addLayer({ id: "route-casing", type: "line", source: "route",
        layout: { "line-join": "round", "line-cap": "round" },
        paint: { "line-color": "#ffffff", "line-width": ["interpolate", ["linear"], ["zoom"], 6, 6, 12, 10], "line-opacity": 0.9 } });
      m.addLayer({ id: "route-line", type: "line", source: "route",
        layout: { "line-join": "round", "line-cap": "round" },
        paint: { "line-color": "#2f6fd6", "line-width": ["interpolate", ["linear"], ["zoom"], 6, 3.5, 12, 6] } });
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
          "circle-color": ["step", ["get", "point_count"], "#2f6b4f", 10, "#1f5a41", 50, "#164832"],
          "circle-radius": ["step", ["get", "point_count"], 17, 10, 21, 50, 27],
          "circle-stroke-width": 3,
          "circle-stroke-color": "rgba(255,255,255,0.9)",
        },
      });
      m.addLayer({
        id: "cluster-count",
        type: "symbol",
        source: "spots",
        filter: ["has", "point_count"],
        layout: { "text-field": ["get", "point_count_abbreviated"], "text-size": 13, "text-font": ["Noto Sans Medium"], "text-allow-overlap": true },
        paint: { "text-color": "#ffffff" },
      });
      m.addLayer({
        id: "spot-halo",
        type: "circle",
        source: "spots",
        filter: ["!", ["has", "point_count"]],
        paint: {
          "circle-color": "#000",
          "circle-opacity": 0.18,
          "circle-blur": 0.8,
          "circle-radius": ["interpolate", ["linear"], ["zoom"], 7, 11, 10, 14, 14, 18],
          "circle-translate": [0, 2],
        },
      });
      m.addLayer({
        id: "spot",
        type: "circle",
        source: "spots",
        filter: ["!", ["has", "point_count"]],
        paint: {
          // tip od karavanistů: vlastní fialová barva, ať je vidět, že jde o neověřené místo
          "circle-color": ["case", ["==", ["get", "kind"], "user_tip"], TIP_COLOR, ["==", ["get", "kind"], "user_mention"], MENTION_COLOR, legalityMatch("color")],
          "circle-stroke-color": ["case", ["==", ["get", "kind"], "user_tip"], TIP_STROKE, ["==", ["get", "kind"], "user_mention"], MENTION_STROKE, legalityMatch("stroke")],
          "circle-stroke-width": ["case", ["==", ["get", "id"], ""], 5, 3],
          "circle-radius": ["interpolate", ["linear"], ["zoom"], 7, 9, 10, 12, 14, 15],
          // dnes hlášeno plno -> průhlednější
          "circle-opacity": ["case", [">", ["get", "full_reports"], 0], 0.55, 1],
        },
      });
      m.addLayer({
        id: "spot-icon",
        type: "symbol",
        source: "spots",
        filter: ["!", ["has", "point_count"]],
        layout: {
          "icon-image": ["concat", "kind-", ["get", "kind"]],
          "icon-size": ["interpolate", ["linear"], ["zoom"], 7, 0.62, 10, 0.82, 14, 1],
          "icon-allow-overlap": true,
          "icon-ignore-placement": true,
        },
        paint: {
          "icon-opacity": ["case", [">", ["get", "full_reports"], 0], 0.6, 1],
        },
      });
      addKindIcons(m).catch((e) => console.warn("[Stání] ikony druhů se nenačetly", e));

      // zvýraznění místa, nad kterým je myš (z mapy i ze seznamu); vlastní zdroj -> vidět i ve shluku
      m.addSource("hover", { type: "geojson", data: { type: "FeatureCollection", features: [] } });
      m.addLayer({
        id: "hover-ring",
        type: "circle",
        source: "hover",
        paint: {
          "circle-radius": ["interpolate", ["linear"], ["zoom"], 7, 17, 10, 20, 14, 24],
          "circle-color": "rgba(242, 163, 58, 0.25)",
          "circle-stroke-width": 3,
          "circle-stroke-color": "#f2a33a",
        },
      });
      m.addLayer({
        id: "hover-pin",
        type: "circle",
        source: "hover",
        paint: {
          "circle-radius": ["interpolate", ["linear"], ["zoom"], 7, 11, 10, 14, 14, 17],
          "circle-color": legalityMatch("color"),
          "circle-stroke-width": 3,
          "circle-stroke-color": "#ffffff",
        },
      });
      m.addLayer({
        id: "hover-icon",
        type: "symbol",
        source: "hover",
        layout: {
          "icon-image": ["concat", "kind-", ["get", "kind"]],
          "icon-size": ["interpolate", ["linear"], ["zoom"], 7, 0.75, 10, 0.95, 14, 1.15],
          "icon-allow-overlap": true,
          "icon-ignore-placement": true,
        },
      });
      let hovered: string | null = null;
      m.on("mousemove", "spot", (e: MapLayerMouseEvent) => {
        const id = (e.features?.[0]?.properties?.id as string | undefined) ?? null;
        if (id !== hovered) {
          hovered = id;
          cb.current.onHover?.(id);
        }
      });
      m.on("mouseleave", "spot", () => {
        hovered = null;
        cb.current.onHover?.(null);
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
    // přepnutí světlý / tmavý režim
    const onTheme = (e: Event) => {
      const dark = (e as CustomEvent).detail === "dark";
      try {
        if (fellBack) useFallbackBasemap(m, dark).catch(() => {});
        else swapProtomapsTheme(m, dark);
      } catch (err) {
        console.warn("[Stání] přepnutí režimu mapy", err);
      }
    };
    window.addEventListener("stani-theme", onTheme);

    return () => {
      window.removeEventListener("stani-theme", onTheme);
      window.clearTimeout(watchdog);
      m.remove();
    };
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
        properties: { id: s.id, kind: s.spot_kind, legality_display: s.legality_display, full_reports: s.full_reports },
      })),
    });
  }, [spots]);

  useEffect(() => {
    const m = map.current;
    if (!m?.getLayer("spot")) return;
    m.setPaintProperty("spot", "circle-stroke-width", ["case", ["==", ["get", "id"], selectedId ?? ""], 5, 3]);
    m.setPaintProperty("spot", "circle-radius", ["interpolate", ["linear"], ["zoom"],
      7, ["case", ["==", ["get", "id"], selectedId ?? ""], 12, 9],
      10, ["case", ["==", ["get", "id"], selectedId ?? ""], 15, 12],
      14, ["case", ["==", ["get", "id"], selectedId ?? ""], 19, 15]]);
  }, [selectedId]);

  // zvýrazněné místo
  useEffect(() => {
    const m = map.current;
    const src = m?.getSource("hover") as GeoJSONSource | undefined;
    if (!src) return;
    const s = hoveredId ? spots.find((x) => x.id === hoveredId) : null;
    src.setData({
      type: "FeatureCollection",
      features: s
        ? [{ type: "Feature", geometry: { type: "Point", coordinates: [s.lon, s.lat] },
             properties: { id: s.id, kind: s.spot_kind, legality_display: s.legality_display } }]
        : [],
    });
  }, [hoveredId, spots]);

  // modrá tečka „jsem tady“ (poloha jen v paměti)
  const meMarker = useRef<Marker | null>(null);
  useEffect(() => {
    const m = map.current;
    if (!m) return;
    if (!me) {
      meMarker.current?.remove();
      meMarker.current = null;
      return;
    }
    if (!meMarker.current) {
      const dot = document.createElement("div");
      dot.className = "me-dot";
      meMarker.current = new Marker({ element: dot }).setLngLat([me.lon, me.lat]).addTo(m);
    } else meMarker.current.setLngLat([me.lon, me.lat]);
  }, [me]);

  // trasa: vykreslit a zarámovat
  useEffect(() => {
    const m = map.current;
    const put = () => {
      const src = m?.getSource("route") as GeoJSONSource | undefined;
      if (!m || !src) return false;
      src.setData({ type: "FeatureCollection", features: route?.length
        ? [{ type: "Feature", geometry: { type: "LineString", coordinates: route }, properties: {} }] : [] });
      if (route?.length) {
        let [w, s, e, n] = [180, 90, -180, -90];
        for (const [x, y] of route) { w = Math.min(w, x); e = Math.max(e, x); s = Math.min(s, y); n = Math.max(n, y); }
        m.fitBounds([[w, s], [e, n]], { padding: { top: 170, bottom: 60, left: 40, right: 40 }, maxZoom: 13, duration: 800 });
      }
      return true;
    };
    if (!put()) m?.once("style.load", put);
  }, [route]);

  useEffect(() => {
    if (flyTo && map.current) map.current.flyTo({ center: [flyTo.lon, flyTo.lat], zoom: flyTo.zoom ?? 11 });
  }, [flyTo]);

  return <div ref={el} className="map" aria-label="Mapa míst" />;
}
