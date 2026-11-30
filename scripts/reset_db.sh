#!/usr/bin/env bash
# Smaže a znovu vytvoří lokální vývojovou databázi, aplikuje migrace a nahraje DEMO data.
set -euo pipefail
cd "$(dirname "$0")/.."
DB=${DATABASE_URL:-postgresql://stani:stani@localhost:5432/stani}
psql "$DB" -q -c "drop schema if exists osm cascade; drop schema if exists partner cascade; drop schema if exists app cascade; drop schema public cascade; create schema public;"
(cd backend && DATABASE_URL="$DB" python3 -m app.migrate)
(cd backend && DATABASE_URL="$DB" python3 -m app.osm_import --region cz --overpass-file ../importer/fixtures/demo_overpass.json --demo)
DATABASE_URL="$DB" psql "$DB" -q -f scripts/demo_app_data.sql
echo "hotovo"
