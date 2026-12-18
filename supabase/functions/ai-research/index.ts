// Edge Function: dohledávání informací o místech na webu pomocí ChatGPT (OpenAI Responses API + web_search).
// Spouští ji pg_cron (cron.job „ai-research“) přes pg_net s tajným tokenem z Vaultu.
// Klíč OpenAI: tajemství OPENAI_API_KEY, nebo klíč zadaný v administraci appky (uložený šifrovaně ve Vaultu).
// SUPABASE_URL a SUPABASE_SERVICE_ROLE_KEY dodává Supabase automaticky.
import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "jsr:@supabase/supabase-js@2";

const SVC = ["yes", "no", "customers_only", "unknown"];
const TRI = ["yes", "no", "unknown"];

const fact = (values: string[] | null, desc: string) => ({
  type: "object",
  additionalProperties: false,
  required: ["value", "source_url", "confidence"],
  properties: {
    value: values
      ? { type: ["string", "null"], enum: [...values, null], description: desc }
      : { type: ["string", "null"], description: desc },
    source_url: { type: ["string", "null"], description: "Přesná URL stránky, kde je údaj uveden." },
    confidence: { type: "string", enum: ["high", "medium", "low"] },
  },
});

const FACTS: Record<string, unknown> = {
  allows_motorhome: fact(TRI, "Smí sem obytný vůz?"),
  allows_caravan: fact(TRI, "Smí sem karavan (přívěs)?"),
  fee: fact(["free", "paid", "conditional", "unknown"], "Placené / zdarma."),
  price_note: fact(null, "Krátce cena za noc pro obytný vůz, vlastními slovy, max 120 znaků."),
  opening_hours: fact(null, "Provozní doba / sezóna, např. „1. 5. – 30. 9.“ nebo „celoročně“."),
  maxstay_hours: fact(null, "Max. délka pobytu v hodinách, jen číslo."),
  max_length_m: fact(null, "Max. délka vozidla v metrech, jen číslo."),
  max_height_m: fact(null, "Max. výška vozidla v metrech, jen číslo."),
  max_weight_t: fact(null, "Max. hmotnost vozidla v tunách, jen číslo."),
  water: fact(SVC, "Možnost doplnit pitnou vodu."),
  dump_station: fact(SVC, "Výlevka na chemické WC / odpadní vodu."),
  electricity: fact(SVC, "Přípojka elektřiny pro vozidla."),
  laundry: fact(SVC, "Pračka / prádelna."),
  toilets: fact(SVC, "Toalety."),
  showers: fact(SVC, "Sprchy."),
  wifi: fact(SVC, "Wi-Fi."),
  pets: fact(SVC, "Psi povoleni."),
};

const SCHEMA = {
  type: "object",
  additionalProperties: false,
  required: ["found_place", "matched_name", "website", "phone", "facts", "legality"],
  properties: {
    found_place: { type: "boolean", description: "Našel jsi na webu právě toto místo (název + obec/poloha sedí)?" },
    matched_name: { type: ["string", "null"] },
    website: { type: ["string", "null"], description: "Oficiální web provozovatele, pokud existuje." },
    phone: { type: ["string", "null"] },
    facts: { type: "object", additionalProperties: false, required: Object.keys(FACTS), properties: FACTS },
    legality: fact(["overnight_allowed", "day_only", "forbidden", "unknown"],
      "Smí se tu s obytným vozem přespat? Jen podle provozovatele, obce nebo úřední informace."),
  },
};

type Item = {
  run_id: number; spot_id: string; name: string; kind: string; lat: number; lon: number;
  municipality: string | null; osm_website: string | null; known: Record<string, unknown>;
};

function prompt(it: Item): string {
  return [
    "Dohledej na webu ověřitelné informace o jednom konkrétním místě pro karavanisty v Česku.",
    `Místo: „${it.name}“ (druh: ${it.kind})${it.municipality ? `, obec ${it.municipality}` : ""}.`,
    `Poloha: ${it.lat.toFixed(5)}, ${it.lon.toFixed(5)}.`,
    it.osm_website ? `Známý web: ${it.osm_website}` : "",
    `Co už víme (stačí ověřit, hlavně doplň neznámé): ${JSON.stringify(it.known)}.`,
    "",
    "Pravidla:",
    "1. Nejdřív se ujisti, že jde o TOTO místo (název a obec/poloha). Pokud si nejsi jistý, found_place=false a všechny hodnoty null.",
    "2. Přednostně používej oficiální web provozovatele, pak web obce a turistické portály. Nepoužívej recenze, fóra ani katalogy stání (park4night, campercontact apod.).",
    "3. U každého údaje uveď přesnou URL stránky, kde je napsaný. Bez zdroje dej value=null.",
    "4. Nic nedomýšlej ani neodhaduj. Když údaj na webu není, value=null.",
    "5. Nekopíruj texty z webu, jen fakta. price_note a opening_hours napiš stručně vlastními slovy česky.",
    "6. confidence=high jen když to provozovatel nebo úřad píše výslovně a aktuálně.",
  ].filter(Boolean).join("\n");
}

async function research(it: Item, model: string, key: string) {
  const r = await fetch("https://api.openai.com/v1/responses", {
    method: "POST",
    headers: { "Content-Type": "application/json", Authorization: `Bearer ${key}` },
    body: JSON.stringify({
      model,
      tools: [{ type: "web_search", user_location: { type: "approximate", country: "CZ" } }],
      input: prompt(it),
      text: { format: { type: "json_schema", name: "spot_facts", strict: true, schema: SCHEMA } },
      max_output_tokens: 6000,
    }),
  });
  const j = await r.json();
  if (!r.ok) throw new Error(`OpenAI ${r.status}: ${JSON.stringify(j.error ?? j).slice(0, 500)}`);
  const text = (j.output ?? [])
    .filter((o: { type: string }) => o.type === "message")
    .flatMap((o: { content: { type: string; text?: string }[] }) => o.content)
    .find((c: { type: string }) => c.type === "output_text")?.text;
  if (!text) throw new Error(`OpenAI: prázdná odpověď (status ${j.status})`);
  const searches = (j.output ?? []).filter((o: { type: string }) => o.type === "web_search_call").length;
  return { result: JSON.parse(text), usage: { ...(j.usage ?? {}), web_searches: searches, model: j.model } };
}

Deno.serve(async (req) => {
  const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);

  // ověření, že volá náš cron (token z Vaultu), ne kdokoli z internetu
  const token = req.headers.get("x-cron-secret") ?? "";
  const { data: ok } = await db.rpc("ai_cron_ok", { p_secret: token });
  if (ok !== true) return new Response("forbidden", { status: 403 });

  // klíč: tajemství funkce, jinak ten zadaný v administraci appky (Vault)
  let key = Deno.env.get("OPENAI_API_KEY");
  if (!key) {
    const { data } = await db.rpc("ai_openai_key");
    key = (data as string | null) ?? undefined;
  }
  if (!key) return Response.json({ error: "Chybí klíč OpenAI (zadejte ho v administraci appky)" }, { status: 503 });

  const n = Math.min(Number(new URL(req.url).searchParams.get("n") ?? 2) || 2, 5);
  const { data: batch, error } = await db.rpc("ai_next_batch", { p_limit: n });
  if (error) return Response.json({ error: error.message }, { status: 500 });

  const out: unknown[] = [];
  for (const it of (batch.items ?? []) as Item[]) {
    try {
      const { result, usage } = await research(it, batch.model, key);
      if (!result.found_place) {
        const { data } = await db.rpc("ai_save_result", { p_run_id: it.run_id, p_result: { ...result, facts: {} }, p_usage: usage });
        out.push({ spot: it.name, ...data });
      } else {
        const { data, error: e } = await db.rpc("ai_save_result", { p_run_id: it.run_id, p_result: result, p_usage: usage });
        out.push({ spot: it.name, ...(data ?? { error: e?.message }) });
      }
    } catch (e) {
      await db.rpc("ai_save_result", { p_run_id: it.run_id, p_result: {}, p_error: String(e) });
      out.push({ spot: it.name, status: "failed", error: String(e).slice(0, 300) });
    }
  }
  return Response.json({ reason: batch.reason ?? null, done: out });
});
