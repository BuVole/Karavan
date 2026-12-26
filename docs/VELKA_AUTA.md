# Velká obytná auta (8–12 m, nad 3,5 t): plán a stav

## Etapa 1: audit (26. 12. 2026)
- Zveřejněná místa k přespání (kempy, stání, hostitelé, parkoviště): 1 670.
- Známá max. délka: 2 místa. Výška: 16. Šířka: 0. Hmotnost: 1. Limity z OSM tagů (maxlength/maxheight/maxweight): 0.
- Web má 450 míst, z toho 449 bez délkového limitu.
- Kontakty: e-mail u 202 míst, telefon u 272. Osobní odkazy pro provozovatele: 199. Odpovědi provozovatelů: 1 (testovací).
- Návštěvy „Byl/a jsem tu“: 0. Schválené fotky: 0.
- Omezení na silnicích (OSM): 15 770 úseků. Plánování trasy přes Valhalla (truck costing).
- Úvodní stránky webů (326 uložených) zmiňují velká auta, XXL nebo plochu parcel jen u 25 míst. Konkrétní délku neuvádí žádná. Údaje bývají na podstránkách (ceník, provozní řád, „karavany“).

## Opravy hned po auditu
- Detail už netvrdí, že se běžná auta do 3,5 t vejdou. Píše, že limity nejsou uvedené a u vozu nad 8 m nebo 3,5 t je dobré se předem informovat.
- Štítek „Pro velká auta“ se ukáže, jen když místo uvádí délku aspoň 9 m a k ní hmotnost nad 3,5 t nebo výšku aspoň 3,6 m.

## Další etapy
2. Schéma: tabulka `app.vehicle_facts` (údaj, hodnota, zdroj, URL, podklad, způsob, důvěryhodnost, stav schválení, datum), historie změn, pravidla priority zdrojů.
3. Pilot 50 kempů: stažení podstránek z vlastních webů (ceník, karavany, provozní řád, PDF), hledání výrazů CZ/DE/EN/PL/NL, výsledky jako návrhy ke schválení.
4. Celá databáze po dávkách, noční běh, znovu se používají uložené stránky.
5. Stavy vhodnosti (ověřeno provozovatelem / potvrzeno návštěvníky / pravděpodobně / nutná domluva / nezjištěno / nevhodné), vysvětlení, porovnání s vozidlem, filtry.
6. Formulář provozovatele s minutovým dotazníkem, „Byl/a jsem tu“ s profilem vozidla.
7. Administrace „Velká obytná auta“.
8. Testy včetně mobilu a offline.

## Etapa 2: hotovo (26. 12. 2026)
- Evidence `app.vehicle_facts` (20 druhů údajů), důvěryhodnost zdrojů, historie změn, rozpory, propisování nejlepšího údaje, API pro administraci (seznam, schválení nebo zamítnutí s možnou opravou, statistiky).
- Zálohy ve schématu `backup` (`spot_overlay`, `spot_notes`, `spots` k 26. 12. 2026).
- Zapsáno 23 limitů, které už v datech byly (výchozí stav, schválené).

## Etapa 3: pilot (26. 12. 2026)
- 50 náhodných kempů a stání s webem: 192 stránek (úvod + podstránky). Weby fungovaly u 40 z 50. Robots.txt nic nezakázal.
- Nalezené údaje: 3 místa (6 %), všechna jdou ke schválení.
  - Kemp pod hrází: ceník „Obytný automobil nad 3,5 t“, takže nad 3,5 t = ano.
  - Camp Slivenec: parcely přes 50 m².
  - Praguecamp: „Délka vozidla do 7,5 m“. Nejspíš jde o kategorii v rezervačním formuláři, ne o limit, proto je potřeba ruční kontrola.
- Závěr: české kempy rozměry na webu skoro neuvádějí. Automatický sběr přinese málo, hlavní zdroj musí být provozovatelé (formulář) a karavanisté (Byl/a jsem tu). PDF ceníky jsou na 11 stránkách, čtení PDF je další krok.
- Letecký snímek (ortofoto ČÚZK, zoom 19, 0,19 m/px): ruční pilot na 2 místech ukázal, že jde rozpoznat povrch, šířku příjezdu a délku stojících vozů (±1 m). Uložené jako „orientační odhad z leteckého snímku“ (důvěryhodnost 25), ke schválení.

## Letecké snímky: pravidlo měření (26. 12. 2026)
- Měří se volné místo, ne auta, která na snímku stojí. Výsledek zní „vejde se vůz přibližně do X m“, pole `aerial_fit_length_m`, plus popis povrchu, příjezdu a otočení (`aerial_observation`).
- Snímek: ortofoto ČÚZK zoom 19 (19 cm/px), výřez 120 × 120 m s mřížkou 5 m (`/tmp/aer/comp2.py`, kopie ve `scripts/aerial_tile.py`).
- Nikdy se tím nepotvrzuje povolení vjezdu, nosnost ani přespání. Do limitů kempu se nepropisuje.
- Kde bod na snímku neukazuje na rozpoznatelné stání (pole, les), odhad se neukládá.
