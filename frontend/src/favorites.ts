import type { Session } from "@supabase/supabase-js";
import { useCallback, useEffect, useState } from "react";
import { myFavorites, setFavorite } from "./api";
import type { SpotListItem } from "./types";

/** Oblíbená místa přihlášeného uživatele (uložená na serveru, takže jsou v telefonu i v počítači). */
export function useFavorites(session: Session | null) {
  const [items, setItems] = useState<SpotListItem[]>([]);
  const [ids, setIds] = useState<Set<string>>(new Set());

  const refresh = useCallback(() => {
    if (!session) {
      setItems([]);
      setIds(new Set());
      return;
    }
    myFavorites()
      .then((r) => {
        setItems(r);
        setIds(new Set(r.map((x) => x.id)));
      })
      .catch(() => {});
  }, [session]);

  useEffect(refresh, [refresh]);

  /** Přepne srdíčko; ihned v UI, při chybě vrátí zpět. */
  const toggle = useCallback(
    async (id: string) => {
      const on = !ids.has(id);
      setIds((s) => {
        const n = new Set(s);
        if (on) n.add(id);
        else n.delete(id);
        return n;
      });
      try {
        await setFavorite(id, on);
        refresh();
        return on;
      } catch (e) {
        setIds((s) => {
          const n = new Set(s);
          if (on) n.delete(id);
          else n.add(id);
          return n;
        });
        throw e;
      }
    },
    [ids, refresh],
  );

  return { items, ids, toggle, refresh };
}
