"""Vytvoří importer/fixtures/demo_overpass.json: VYMYŠLENÁ místa pro vývoj a testy.

Nejsou to skutečná stání. Názvy začínají „DEMO“, import se spouští s --demo.
Pokrývá pravidla z 7.1: caravan_site, kemp s/bez karavanů, výlevku, parkoviště
s overnight=yes / overnight=no, limity délky a výšky, disused objekt, duplicitu.
"""
import json
import random
from pathlib import Path

random.seed(7)
els = []
nid = 900_000_000


def add(tags, lat, lon, typ="node"):
    global nid
    nid += 1
    e = {"type": typ, "id": nid, "tags": tags, "version": 1, "timestamp": "2026-10-01T10:00:00Z"}
    if typ == "node":
        e.update(lat=lat, lon=lon)
    else:
        e["center"] = {"lat": lat, "lon": lon}
    els.append(e)


# Jižní Čechy, okolí 48.85 N 14.3 E – rozmístěno tak, aby fungoval plán B
base = (48.85, 14.30)
for i in range(18):
    lat = base[0] + random.uniform(-0.25, 0.25)
    lon = base[1] + random.uniform(-0.4, 0.4)
    kind = i % 6
    if kind == 0:
        add({"tourism": "caravan_site", "name": f"DEMO Stání {i}", "fee": "yes", "power_supply": "yes",
             "drinking_water": "yes", "sanitary_dump_station": "yes", "toilets": "yes", "shower": "yes",
             "maxlength": "10", "caravans": "yes"}, lat, lon)
    elif kind == 1:
        add({"tourism": "camp_site", "name": f"DEMO Kemp {i}", "caravans": "yes", "motorhome": "yes",
             "toilets": "yes", "shower": "customers", "washing_machine": "yes", "power_supply": "cee_blue"},
            lat, lon, "way")
    elif kind == 2:
        add({"tourism": "camp_site", "name": f"DEMO Tábořiště {i}", "tents": "yes", "caravans": "no",
             "toilets": "yes"}, lat, lon)
    elif kind == 3:
        add({"amenity": "sanitary_dump_station", "name": f"DEMO Výlevka {i}", "water_point": "yes", "fee": "no"},
            lat, lon)
    elif kind == 4:
        add({"amenity": "parking", "name": f"DEMO Parkoviště obytné vozy {i}", "motorhome": "designated",
             "overnight": "yes", "maxstay": "24 hours", "maxheight": "3.2", "maxlength": "8", "fee": "no"},
            lat, lon, "way")
    else:
        add({"amenity": "parking", "name": f"DEMO Parkoviště jen přes den {i}", "motorhome": "yes",
             "overnight": "no", "fee": "yes"}, lat, lon)

# duplicita: stejné místo jako bod i jako plocha, 30 m od sebe
add({"tourism": "caravan_site", "name": "DEMO Stání u řeky", "drinking_water": "yes"}, 48.80, 14.32)
add({"tourism": "caravan_site", "name": "DEMO Stani u reky", "power_supply": "yes"}, 48.80025, 14.3202, "way")
# opuštěný kemp -> nesmí být živý pin
add({"disused:tourism": "camp_site", "name": "DEMO Zrušený kemp"}, 48.90, 14.20)
# obyčejné parkoviště bez tagů pro obytné vozy -> není kandidát
add({"amenity": "parking", "name": "DEMO Obyčejné parkoviště"}, 48.86, 14.31)
# Praha, ať mapa nevypadá jen jako jeden region
add({"tourism": "caravan_site", "name": "DEMO Praha stání", "fee": "yes", "power_supply": "yes",
     "drinking_water": "yes", "sanitary_dump_station": "yes", "maxlength": "12"}, 50.07, 14.45)

out = Path(__file__).resolve().parent.parent / "importer" / "fixtures" / "demo_overpass.json"
out.write_text(json.dumps({"version": 0.6, "generator": "demo fixture – NOT REAL DATA", "elements": els},
                          ensure_ascii=False, indent=1))
print(f"{len(els)} prvků -> {out}")
