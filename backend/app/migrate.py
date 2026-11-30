"""Jednoduchý migrátor: aplikuje db/migrations/*.sql v pořadí, eviduje v schema_migrations.

Použití: python -m app.migrate   (proměnná DATABASE_URL)
"""
import asyncio
from pathlib import Path

import asyncpg

from .config import settings

MIGRATIONS = Path(__file__).resolve().parents[2] / "db" / "migrations"


async def migrate(dsn: str | None = None) -> list[str]:
    conn = await asyncpg.connect(dsn or settings.database_url)
    applied: list[str] = []
    try:
        await conn.execute(
            "create table if not exists schema_migrations (name text primary key, applied_at timestamptz default now())"
        )
        done = {r["name"] for r in await conn.fetch("select name from schema_migrations")}
        for f in sorted(MIGRATIONS.glob("*.sql")):
            if f.name in done:
                continue
            async with conn.transaction():
                await conn.execute(f.read_text())
                await conn.execute("insert into schema_migrations(name) values ($1)", f.name)
            applied.append(f.name)
    finally:
        await conn.close()
    return applied


if __name__ == "__main__":
    for name in asyncio.run(migrate()):
        print("aplikováno:", name)
