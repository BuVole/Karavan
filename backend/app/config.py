import os
from dataclasses import dataclass


@dataclass(frozen=True)
class Settings:
    database_url: str = os.environ.get("DATABASE_URL", "postgresql://stani:stani@localhost:5432/stani")
    # Ochrana proti stažení celé databáze jedním voláním (zadání 4.2)
    max_bbox_deg2: float = float(os.environ.get("MAX_BBOX_DEG2", "16"))  # cca 4° x 4°
    max_radius_km: float = float(os.environ.get("MAX_RADIUS_KM", "150"))
    max_limit: int = int(os.environ.get("MAX_LIMIT", "500"))
    cors_origins: tuple[str, ...] = tuple(
        o for o in os.environ.get("CORS_ORIGINS", "http://localhost:5173").split(",") if o
    )


settings = Settings()
