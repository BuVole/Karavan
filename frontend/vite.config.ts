import react from "@vitejs/plugin-react";
import { defineConfig } from "vite";
import { VitePWA } from "vite-plugin-pwa";

// VITE_BASE: "/" pro Vercel / vlastní doménu, "/Karavan/" pro GitHub Pages
const base = process.env.VITE_BASE ?? "/";

export default defineConfig({
  build: {
    rollupOptions: {
      output: {
        // velké knihovny zvlášť: stahují se souběžně a při nové verzi appky zůstanou v mezipaměti
        manualChunks(id: string) {
          if (id.includes("node_modules/maplibre-gl")) return "maplibre";
          if (id.includes("node_modules/pmtiles") || id.includes("node_modules/@protomaps")) return "mapdata";
          if (id.includes("node_modules/@supabase")) return "supabase";
          return undefined;
        },
      },
    },
  },
  base,
  define: { __BUILD__: JSON.stringify(new Date().toISOString()) },
  plugins: [
    react(),
    VitePWA({
      registerType: "autoUpdate",
      injectRegister: null, // registrace v src/main.tsx (hlídání nových verzí)
      manifest: {
        name: "Stání – místa pro karavanisty",
        short_name: "Stání",
        description: "Legální místa k přespání s obytným vozem nebo karavanem.",
        lang: "cs",
        theme_color: "#1f5a41",
        background_color: "#f3f1eb",
        display: "standalone",
        start_url: base,
        scope: base,
        icons: [
          { src: "icon.svg", sizes: "any", type: "image/svg+xml", purpose: "any maskable" },
        ],
      },
      workbox: {
        // Shell aplikace offline (3.4). Regionální balíčky (dlaždice + místa) řeší src/offline.ts.
        globPatterns: ["**/*.{js,css,html,svg,woff2}"],
        maximumFileSizeToCacheInBytes: 5 * 1024 * 1024,
        // statické stránky míst (SEO) nesmí service worker nahradit appkou
        navigateFallbackDenylist: [/^\/v1\//, /\/misto\//, /\/mista\//, /sitemap\.xml$/, /robots\.txt$/],
        // písma a ikony mapového podkladu pro offline (dlaždice si ukládá appka sama do IndexedDB)
        runtimeCaching: [
          {
            urlPattern: /^https:\/\/protomaps\.github\.io\/basemaps-assets\//,
            handler: "CacheFirst",
            options: { cacheName: "basemap-assets", expiration: { maxEntries: 400, maxAgeSeconds: 60 * 60 * 24 * 90 } },
          },
        ],
      },
    }),
  ],
  server: {
    proxy: { "/v1": "http://localhost:8000" },
  },
  preview: {
    proxy: { "/v1": "http://localhost:8000" },
  },
});
