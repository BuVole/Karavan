# Stání – appka pro karavanisty

Webová aplikace (PWA) pro hledání legálních míst k přespání s obytným vozem nebo karavanem. Staví se podle *Zadání pro kodéra v1.0* (29. 11. 2026). Odchylky a upřesnění jsou v [docs/ROZHODNUTI.md](docs/ROZHODNUTI.md).

> **Data:** importují se jen OpenStreetMap, oficiální seznamy, smluvní partneři a uživatelský obsah. Komerční databáze stání se nikdy nestahují (zadání 5.1).

## Jak to běží

| Služba | Role |
|---|---|
| **GitHub** | Sklad kódu. Co je v `main`, to je pravda. GitHub Actions spouští testy a jednou týdně import z OpenStreetMap. |
| **GitHub Pages** | Teď: workflow `pages.yml` při každém pushi sestaví `frontend/` a zveřejní na https://buvole.github.io/Karavan/. |
| **Vercel** | Připraveno (`frontend/vercel.json`, Root Directory `frontend`). Chybí jen propojit Vercel s GitHub účtem BuVole. |
| **Supabase** | Databáze PostgreSQL s PostGIS, přihlašování a potvrzovací e-maily (Supabase Auth). Logika vyhledávání běží přímo v databázi jako funkce `api_*`. |

```
prohlížeč (PWA na Vercelu) ──supabase.rpc('api_search_spots' …)──▶ Supabase (PostGIS)
                                                                      ▲
GitHub Actions (týdně) ── Overpass ── python -m app.osm_import ───────┘
```

Appka zná jen veřejný klíč Supabase. K tabulkám nemá přístup (RLS), smí jen volat funkce `api_search_spots`, `api_spot_detail`, `api_plan_b`, `api_rules` a `api_osm_export`. Ty vracejí jen publikovaná místa a hlídají velikost výřezu.

## První nasazení (jednou)

1. **Supabase:** nový projekt v regionu EU (Frankfurt).
   - Spusťte migrace ze `supabase/migrations/` v pořadí: přes SQL Editor, nebo `supabase db push`.
   - Pod Authentication > URL Configuration nastavte Site URL na adresu z Vercelu.
2. **GitHub:** v repozitáři přidejte pod Settings > Secrets > Actions secret `SUPABASE_DB_URL`. Hodnota je connection string „Session pooler“ ze Supabase (Project Settings > Database).
   - Pak pod Actions spusťte „Import OSM do Supabase“ (Run workflow). Tím se nahrají skutečná místa z OSM.
3. **Vercel:** Add New > Project > Import tohoto repozitáře.
   - V Environment Variables nastavte `VITE_SUPABASE_URL` a `VITE_SUPABASE_ANON_KEY` (Supabase > Project Settings > API).
   - Root Directory nastavte na `frontend` (Import single project). Zbytek je ve `frontend/vercel.json`. Od teď se každý push do `main` nasadí sám.

## Vývoj lokálně

Požadavky: Docker, Python 3.12+, Node 22+.

```bash
docker compose up -d db
pip install -r pipeline/requirements.txt
./scripts/reset_db.sh            # migrace + DEMO data (vymyšlená místa), JEN lokálně
cd pipeline && python -m pytest -q
```

Frontend potřebuje Supabase API. Nejjednodušší je napojit ho na vývojový projekt Supabase přes `frontend/.env.local` (vzor je ve `frontend/.env.example`) a spustit `cd frontend && npm install && npm run dev`.

Testy volají funkce pod rolí `anon`, stejně jako appka. Ověřují výsledky i to, že tabulky jsou zamčené. Lokální PostgreSQL nemá Supabase Auth, proto ho migrátor napodobí souborem `supabase/local_stub.sql`.

## Struktura

```
supabase/migrations/   schéma, pohled spot_effective (generovaný: python scripts/gen_views.py), API funkce + RLS
pipeline/app/          import OSM (osm_import.py, osm_tags.py), lokální migrátor
pipeline/tests/        testy API funkcí a parsování tagů
importer/              Overpass dotaz, demo fixture
frontend/              React + MapLibre PWA (Vite), volá Supabase
.github/workflows/     CI a týdenní import OSM
```

## Co je hotové

| Oblast | Stav |
|---|---|
| Schéma: vrstvy `osm` / `partner` / `app`, legalita s historií, provenance, audit | ✅ |
| Import OSM s pravidly legality ze 7.1, archivace zmizelých objektů, návrhy duplicit | ✅ |
| API: hledání (bbox/okolí, 5 služeb, vozidlo včetně soupravy, měkký/přísný režim), detail, plán B, pravidla, ODbL export | ✅ |
| Zabezpečení: RLS, přístup jen přes funkce `api_*`, profil se zakládá po registraci | ✅ |
| PWA: mapa, filtry, vozidlo, karta, detail, plán B, seznam, uvedení OSM | ✅ |
| 40 testů | ✅ |
| Přihlášení (Supabase Auth: e-mail + potvrzení / magic link), příspěvky, hlášení, recenze, fotky | fáze 1 |
| Admin, moderace, stížnost vlastníka, GDPR export a výmaz | fáze 1 |
| Offline balíčky regionů | fáze 2 |

## Produkční poznámky

- **Basemapa:** nastavte `VITE_PMTILES_URL` na vlastní PMTiles (např. Supabase Storage nebo jiné úložiště v EU s HTTP Range a CORS). Bez ní appka používá tile.openstreetmap.org, a to v produkci nesmí.
- **Uvedení zdroje** „Mapová data © OpenStreetMap contributors, dostupná pod ODbL“ je na mapě trvale vidět. Neskrývat.
- **Právní kontrola** ODbL, podmínek a GDPR musí proběhnout před veřejnou betou (zadání 16, bod 8).
