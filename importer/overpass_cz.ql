/* Kandidáti stání podle zadání 5.3. Spouštět JEN na serveru (cron), nikdy z klienta.
   Výstup: JSON s center pro ways/relations -> python -m app.osm_import --region cz --overpass-file out.json
   Pro produkci preferujte extrakt Geofabrik + osmium tags-filter (viz README). */
[out:json][timeout:300];
area["ISO3166-1"="CZ"][admin_level=2]->.a;
(
  nwr["tourism"="caravan_site"](area.a);
  nwr["tourism"="camp_site"](area.a);
  nwr["amenity"="sanitary_dump_station"](area.a);
  nwr["amenity"="parking"]["motorhome"~"^(yes|designated)$"](area.a);
  nwr["amenity"="parking"]["overnight"="yes"](area.a);
  nwr["amenity"="parking"]["motorhome_stopover"="yes"](area.a);
  nwr["amenity"="parking"]["maxstay"](area.a);
);
out center tags meta;
