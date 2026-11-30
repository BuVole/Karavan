# Stání – appka pro karavanisty (fáze 0)

Webová aplikace (PWA) pro hledání legálních míst k přespání s obytným vozem nebo karavanem. Staví se podle *Zadání pro kodéra v1.0* (29. 11. 2026). Odchylky a upřesnění jsou v [docs/ROZHODNUTI.md](docs/ROZHODNUTI.md).

> **Data:** importují se jen OpenStreetMap, oficiální seznamy, smluvní partneři a uživatelský obsah. Park4night, Campercontact, CaraMaps, Searchforsites, iOverlander a podobné služby se nikdy nestahují (zadání 5.1).

## Co fáze 0 umí

| Oblast | Stav |
|---|---|
| Databáze PostGIS: vrstvy `osm` / `partner` / `app`, legalita s historií, provenance, audit, fronta moderace | ✅ |
| Import OSM (Overpass JSON), pravidla legality ze 7.1, archivace zmizelých objektů, návrhy duplicit (bez automatického slučování) | ✅ |
| API `GET /v1/spots`: bbox nebo okolí, 5 služeb, vozidlo včetně soupravy, měkký a přísný režim, legalita | ✅ |
| API: detail se zdroji polí, plán B, pravidla země, ODbL export | ✅ |
| PWA: mapa s klastry, piny podle legality, filtry, vozidlo, karta, detail, plán B, seznam, uvedení OSM | ✅ |
| 31 testů (geo filtry, legalita, plán B, export, kontrola zákazu cizích databází) | ✅ |
| Účty, přihlášení e-mailovým kódem, příspěvky, hlášení, recenze, fotky | fáze 1 |
| Admin a moderace, stížnost vlastníka, GDPR export a výmaz | fáze 1 |
| Offline balíčky regionů (PMTiles + místa), offline plán B | fáze 2 |

## Spuštění lokálně

Požadavky: Docker, Python 3.12+, Node 22+.

```bash
docker compose up -d db
pip install -r backend/requirements.txt
./scripts/reset_db.sh            # migrace + DEMO data (vymyšlená místa)
cd backend && uvicorn app.main:app --reload --port 8000
# druhý terminál
cd frontend && npm install && npm run dev      # http://localhost:5173
```

Testy: `cd backend && python -m pytest -q`. **Pozor:** testy databázi smažou a nahrají znovu, proto pak restartujte běžící API.

## Import skutečných dat z OSM

Import běží na serveru podle plánu (cron), nikdy z klienta.

```bash
cd backend
python -m app.osm_import --region cz --overpass-url https://overpass-api.de/api/interpreter
# nebo z uloženého výstupu:
python -m app.osm_import --region cz --overpass-file cz.json
```

- Dotaz je v `importer/overpass_cz.ql`.
- Pro produkci je lepší extrakt Geofabrik a `osmium tags-filter`, protože Overpass má limity.
- Demo data (`--demo`) mají v UI štítek DEMO a nejsou to skutečná místa.

## Struktura

```
db/migrations/      SQL migrace (002_views.sql se generuje: python scripts/gen_views.py)
backend/app/        FastAPI: main.py (API), filters.py, osm_tags.py, osm_import.py, migrate.py
backend/tests/      pytest proti PostGIS
importer/           Overpass dotaz, demo fixture
frontend/src/       React + MapLibre PWA
docs/               rozhodnutí a odchylky od zadání
```

## Produkční poznámky

- **Basemapa:** nastavte `VITE_PMTILES_URL` na vlastní PMTiles (Protomaps / Planetiler z OSM) na úložišti v EU s HTTP Range a CORS. Bez ní frontend v DEV používá tile.openstreetmap.org, a to produkce nesmí.
- **Uvedení zdroje** „Mapová data © OpenStreetMap contributors, dostupná pod ODbL“ je na mapě trvale vidět. Neskrývat.
- **Limity API:** `MAX_BBOX_DEG2` (16), `MAX_RADIUS_KM` (150), `MAX_LIMIT` (500).
- **Právní kontrola** ODbL architektury, podmínek a GDPR musí proběhnout před veřejnou betou (zadání 16, bod 8).
