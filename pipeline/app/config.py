import os
from dataclasses import dataclass


@dataclass(frozen=True)
class Settings:
    # Lokálně: docker compose. Na Supabase: connection string „Session pooler“ (port 5432) z Project Settings > Database.
    database_url: str = os.environ.get("DATABASE_URL", "postgresql://stani:stani@localhost:5432/stani")


settings = Settings()
