// Světlý / tmavý režim: „auto“ podle systému, nebo ruční volba (uložená v zařízení).
import { useEffect, useState } from "react";
import { load, save } from "./storage";

export type ThemePref = "auto" | "light" | "dark";
const mq = () => window.matchMedia?.("(prefers-color-scheme: dark)");

export function resolveTheme(pref: ThemePref): "light" | "dark" {
  if (pref === "auto") return mq()?.matches ? "dark" : "light";
  return pref;
}

/** Aktuálně použitý režim (čte se z <html data-theme>, nastavuje index.html ještě před vykreslením). */
export function isDark(): boolean {
  return document.documentElement.dataset.theme === "dark";
}

function apply(pref: ThemePref) {
  const t = resolveTheme(pref);
  document.documentElement.dataset.theme = t;
  document.querySelector('meta[name="theme-color"]')?.setAttribute("content", t === "dark" ? "#0f1512" : "#f3f1eb");
  window.dispatchEvent(new CustomEvent("stani-theme", { detail: t }));
}

export function useTheme() {
  const [pref, setPref] = useState<ThemePref>(() => load<ThemePref>("theme", "auto"));
  useEffect(() => {
    save("theme", pref);
    apply(pref);
    if (pref !== "auto") return;
    const m = mq();
    const on = () => apply("auto");
    m?.addEventListener("change", on);
    return () => m?.removeEventListener("change", on);
  }, [pref]);
  const next = () => setPref((p) => (p === "auto" ? "light" : p === "light" ? "dark" : "auto"));
  return { pref, next };
}
