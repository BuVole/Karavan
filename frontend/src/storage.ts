// Lehké uložení preferencí v prohlížeči. Storage může chybět nebo házet (soukromý režim) -> try/catch.
export function load<T>(key: string, fallback: T): T {
  try {
    const raw = localStorage.getItem(key);
    return raw ? (JSON.parse(raw) as T) : fallback;
  } catch {
    return fallback;
  }
}

export function save(key: string, value: unknown) {
  try {
    localStorage.setItem(key, JSON.stringify(value));
  } catch {
    /* kvóta nebo zakázané úložiště – nevadí */
  }
}
