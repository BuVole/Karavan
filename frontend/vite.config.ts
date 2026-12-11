import react from "@vitejs/plugin-react";
import { defineConfig } from "vite";
import { VitePWA } from "vite-plugin-pwa";

// VITE_BASE: "/" pro Vercel / vlastní doménu, "/Karavan/" pro GitHub Pages
const base = process.env.VITE_BASE ?? "/";

export default defineConfig({
  base,
  plugins: [
    react(),
    VitePWA({
      registerType: "autoUpdate",
      manifest: {
        name: "Stání – místa pro karavanisty",
        short_name: "Stání",
        description: "Legální místa k přespání s obytným vozem nebo karavanem.",
        lang: "cs",
        theme_color: "#1f3a2e",
        background_color: "#f6f4ee",
        display: "standalone",
        start_url: base,
        scope: base,
        icons: [
          { src: "icon.svg", sizes: "any", type: "image/svg+xml", purpose: "any maskable" },
        ],
      },
      workbox: {
        // Shell aplikace offline (3.4). Regionální balíčky (PMTiles + místa) řeší fáze 2.
        globPatterns: ["**/*.{js,css,html,svg,woff2}"],
        maximumFileSizeToCacheInBytes: 5 * 1024 * 1024,
        navigateFallbackDenylist: [/^\/v1\//],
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
