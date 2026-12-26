import { lazy, StrictMode, Suspense } from "react";
import App from "./App";
import { createRoot } from "react-dom/client";
import "@fontsource-variable/inter";
import "@fontsource-variable/bricolage-grotesque";
import "./styles.css";
import { registerSW } from "virtual:pwa-register";

// Nová verze appky: service worker se aktualizuje sám a stránka se znovu načte (autoUpdate).
// Na nové verze se ptáme při startu, každou hodinu a při každém návratu do appky.
registerSW({
  immediate: true,
  onRegisteredSW(_url, r) {
    if (!r) return;
    const check = () => { if (navigator.onLine) r.update().catch(() => {}); };
    setInterval(check, 60 * 60 * 1000);
    document.addEventListener("visibilitychange", () => { if (!document.hidden) check(); });
  },
});

// administrace a formulář pro kempy se stahují jen, když je někdo otevře
const OperatorForm = lazy(() => import("./components/OperatorForm"));
const AdminPanel = lazy(() => import("./components/AdminPanel"));

const q = new URLSearchParams(location.search);
const doplnit = q.get("doplnit");
const admin = q.has("admin");

createRoot(document.getElementById("root")!).render(
  <StrictMode>
    <Suspense fallback={<div className="boot">Načítám…</div>}>
      {admin ? <AdminPanel /> : doplnit ? <OperatorForm id={doplnit} /> : <App />}
    </Suspense>
  </StrictMode>,
);
