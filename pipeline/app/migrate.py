"""Migrátor pro lokální vývoj a CI: aplikuje supabase/migrations/*.sql v pořadí.

Na čistém PostgreSQL nejdřív nahraje supabase/local_stub.sql (náhrada Supabase Auth a rolí).
Na Supabase se migrace nasazují přes Supabase (connector / CLI `supabase db push`), ne tímto skriptem.

Použití: python -m app.migrate   (proměnná DATABASE_URL)
"""
import asyncio
from pathlib import Path

import asyncpg

from .config import settings

ROOT = Path(__file__).resolve().parents[2]
MIGRATIONS = ROOT / "supabase" / "migrations"
STUB = ROOT / "supabase" / "local_stub.sql"


async def migrate(dsn: str | None = None) -> list[str]:
    conn = await asyncpg.connect(dsn or settings.database_url)
    applied: list[str] = []
    try:
        has_auth = await conn.fetchval("select exists(select 1 from pg_namespace where nspname = 'auth')")
        if not has_auth:
            await conn.execute(STUB.read_text())
            applied.append(STUB.name)
        await conn.execute(
            "create table if not exists public.schema_migrations (name text primary key, applied_at timestamptz default now())"
        )
        done = {r["name"] for r in await conn.fetch("select name from public.schema_migrations")}
        for f in sorted(MIGRATIONS.glob("*.sql")):
            if f.name in done:
                continue
            async with conn.transaction():
                await conn.execute(f.read_text())
                await conn.execute("insert into public.schema_migrations(name) values ($1)", f.name)
            applied.append(f.name)
    finally:
        await conn.close()
    return applied


if __name__ == "__main__":
    for name in asyncio.run(migrate()):
        print("aplikováno:", name)
