#!/usr/bin/env bash
# JEN LOKÁLNĚ (nikdy proti Supabase): smaže a znovu vytvoří vývojovou databázi, aplikuje migrace a nahraje DEMO data.
set -euo pipefail
cd "$(dirname "$0")/.."
DB=${DATABASE_URL:-postgresql://stani:stani@localhost:5432/stani}
case "$DB" in *supabase*) echo "Odmítnuto: reset_db.sh nesmí běžet proti Supabase." >&2; exit 1;; esac
psql "$DB" -q -c "drop schema if exists osm cascade; drop schema if exists partner cascade; drop schema if exists official cascade; drop schema if exists ai cascade; drop schema if exists app cascade; drop schema if exists auth cascade; drop schema if exists extensions cascade; drop schema public cascade; create schema public;" 2>/dev/null
(cd pipeline && DATABASE_URL="$DB" python3 -m app.migrate)
(cd pipeline && DATABASE_URL="$DB" python3 -m app.osm_import --region cz --overpass-file ../importer/fixtures/demo_overpass.json --demo)
DATABASE_URL="$DB" psql "$DB" -q -f scripts/demo_app_data.sql
echo "hotovo"
