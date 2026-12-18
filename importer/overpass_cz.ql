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
)->.base;
// voda jen u kempů / stání / výlevek (do 300 m) nebo výslovně pro obytné vozy
nwr["amenity"="water_point"]["drinking_water"!="no"](around.base:300)->.w1;
(
  nwr["amenity"~"^(water_point|drinking_water)$"]["motorhome"~"^(yes|designated)$"](area.a);
  nwr["amenity"~"^(water_point|drinking_water)$"]["caravans"~"^(yes|designated)$"](area.a);
)->.w2;
(.base; .w1; .w2;);
out center tags meta;
