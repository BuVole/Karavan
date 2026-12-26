# Rozhodnutí a odchylky od zadání v1.0

Zadání v1.0 (29. 11. 2026) platí. Tento soubor eviduje místa, kde se kód od zadání liší nebo kde zadání upřesňuje. Každou položku má schválit Aleš.

## 1. Tabulka `spots` nedrží atributy (oprava rozporu 5.4 × 6.3)

Kapitola 6.3 dávala do `spots` sloupce jako limity, služby nebo cenu. Kapitola 5.4 ale požaduje, aby se OSM a partnerská data neslévala do jedné tabulky.

**Řešení:**
- `spots` drží jen ID, bod, typ, stav a zemi.
- Atributy leží ve vrstvách `osm.objects`, `partner.listings` a `app.spot_overlay`. Všechny tři mají stejnou sadu sloupců.
- Pohled `spot_effective` je skládá za běhu. Pořadí přednosti je redakce > partner (jen zapnutý) > OSM.
- Ke každému poli vrací `<pole>_src`, tedy zdroj (provenance), který se ukazuje v detailu místa.
- Vypnutím partnera zmizí jen jeho vrstva (akceptace v2).
- ODbL export (`/v1/export/osm-derivative`) čte jen `osm.objects`.

## 2. Filtr vozidla (oprava 4.3 a 6.2)

- Filtruje se podle **celkové délky soupravy**: `combined_length`, jinak délka vozu + délka karavanu.
- Filtruje se i podle šířky, pokud je zadaná.
- Měkký režim (výchozí):
  - vyřadí jen to, o čem víme, že nesedí (limit je nižší, nebo `allows_caravan = no`),
  - neznámé limity řadí níž.
- Přísný režim „jen kam se určitě vejdu“ vyřadí i neznámé limity a neznámé povolení karavanu.
- Služba ve stavu `customers_only` se ve filtru počítá jako dostupná (host kempu ji využije). V UI je odlišená.

## 3. Pátý zobrazovací stav legality: „Podle OSM, neověřeno“

V datech zůstávají čtyři stavy (`overnight_allowed`, `day_only`, `forbidden`, `unknown`). Pro zobrazení vzniká `osm_hint`: stav je `overnight_allowed`, základem je `osm_tag` a `verified_at` je prázdné.

- Pin má světle zelenou výplň a zelený obrys.
- Plnou zelenou dostane až ověřené místo.

Akceptační kritérium „jeden ze čtyř štítků“ navrhuji upravit na „jeden ze čtyř štítků, nebo jasně ‚podle OSM, neověřeno‘“.

## 4. Freshness bez ověření

`freshness_at` je nejnovější z těchto údajů:
- ověření legality,
- schválené ověření návštěvou,
- schválená recenze,
- import partnera.

Místo, které nikdo neověřil, má skóre 0 a štítek „neověřeno“. Každé otevřené hlášení „zakázáno“ nebo „zavřeno“ ubírá 30 bodů (kapitola 7.3).

## 5. Výchozí filtr legality: povolené + neznámé (šedě)

Podle zadání 8.1 je přepínač „jen přespání povoleno“ ve výchozím stavu zapnutý. Při zhruba 147 objektech `caravan_site` v ČR a nulovém ověření by mapa v betě vypadala prázdná.

**Návrh:**
- Výchozí zobrazení ukazuje povolená místa a šedě i neznámá.
- Přepínač „Jen přespání povoleno“ je v liště a jedním klepnutím neznámá skryje.
- Zakázaná místa nejsou ve výchozím pohledu nikdy.
- Místa „jen denní stání“ se ukazují až v režimu „vše“.

**Je potřeba rozhodnutí Aleše.**

## 6. Plán B

- Okruh začíná na 25 km, dá se rozšířit na 50 a 100 km.
- Platí stejný filtr vozidla.
- Místa s dnešním hlášením „plno“ se řadí na konec.
- Dál se řadí podle shody služeb s původním místem.
- Zakázané místo plán B nikdy nenavrhne.

## 7. Vývojová basemapa

Bez `VITE_PMTILES_URL` používá frontend rastrové dlaždice tile.openstreetmap.org. To je **jen pro lokální vývoj**. Produkce musí mít vlastní PMTiles (kapitola 3.3), protože pravidla OSM Tile Usage Policy aplikace s provozem nepovolují.

## 8. Pracovní název

Projekt se v kódu jmenuje `stani` / „Stání“. Značka je otevřená otázka č. 1.

## 9. Stack GitHub + Vercel + Supabase místo vlastního serveru

Aleš chce stejný provoz jako u ukoly-alpha: GitHub, Vercel a Supabase. Zadání 3.3 počítalo s FastAPI nebo Fastify, Redisem a vlastním hostingem.

**Úprava:**
- API ze zadání 4.2 běží jako funkce v Supabase: `api_search_spots`, `api_spot_detail`, `api_plan_b`, `api_rules`, `api_osm_export`. Kontrakt zůstává stejný.
- Odpadá samostatný server, jeho hosting i Redis.
- Import OSM běží jednou týdně v GitHub Actions. Fronta úloh (fotky, e-maily) se ve fázi 1 vyřeší přes Supabase Edge Functions / Storage.
- Přihlašování a potvrzovací e-maily obstará Supabase Auth. To odpovídá zadání (e-mail + jednorázový kód nebo magic link).
- Supabase umí region EU (Frankfurt), takže požadavek na EU hosting je splnitelný. Vercel servíruje jen statický web.
- Porovnání s vozidlem a věta „čím se liší“ v plánu B se skládají v prohlížeči z dat, která API vrátí.

## 10. Plán B nenabízí „jen denní stání“

Zadání 8.3 zakazuje jen místa ve stavu forbidden. Plán B ale slouží k přespání, takže vynechává i `day_only`.

## 11. Import OSM běží přímo v Supabase

Týdenní import nepotřebuje GitHub ani heslo k databázi:
- pg_cron každé pondělí v 02:17 UTC spustí `osm.import_from_overpass('cz')`,
- ta stáhne data z Overpass přes rozšíření `http`,
- a předá je `osm.import_elements()`, což je SQL verze logiky z `pipeline/app/osm_tags.py` a `osm_import.py`.

Na demo datech dávají obě verze shodný výsledek, ověřuje to test. Python importér zůstává pro lokální vývoj a jako ruční záloha v GitHub Actions.

## 12. Dočasně GitHub Pages místo Vercelu

Vercel je připojený k GitHub účtu aleshalouzka-ops, ale repozitář je na účtu BuVole. Propojení vyžaduje ruční krok v okně GitHubu. Do té doby se appka zveřejňuje přes GitHub Pages (`.github/workflows/pages.yml`, base `/Karavan/`).

Přechod na Vercel znamená:
- import projektu s Root Directory `frontend`,
- nastavit proměnné `VITE_SUPABASE_*` (`VITE_BASE` nechat prázdné).

## 13. Parkoviště jen s tagem pro obytné vozy, automatické sloučení jasných duplicit

**Parkoviště:** zadání 5.3 bralo i `amenity=parking` s `maxstay`. V ČR to bylo asi 960 obyčejných městských parkovišť (maxstay 24 h a 22 h). Parkoviště proto bereme jen s tagem `motorhome=yes|designated`, `overnight=yes` nebo `motorhome_stopover=yes`.

**maxstay:** hodnotu bez jednotky ignorujeme. V OSM je nejednoznačná, často jde o minuty.

**Duplicity:** po každém importu se automaticky sloučí jasné dvojice, tedy pokud platí vše:
- stejný nebo skoro stejný název (podobnost aspoň 0,8),
- kemp nebo stání do 150 m, ostatní do 30 m,
- legalita se neliší.

Při sloučení:
- poražené místo se archivuje s `redirect_to`, uživatelský obsah i zdroje přejdou na vítěze,
- pohled `spot_effective` skládá atributy ze všech OSM objektů místa,
- ostatní dvojice dál čekají na moderátora.

První běh: 967 parkovišť archivováno, 19 duplicit sloučeno, zůstává 1 312 míst.

14. **Mapový podklad** – vlastní výřez ČR (Protomaps, z0–13, ~540 MB) se při každém nasazení Pages stáhne z denního buildu Protomaps (cache 1 měsíc) a publikuje jako `tiles/cz.pmtiles`. Nad z13 MapLibre jen zvětšuje. Žádná závislost na tile.openstreetmap.org. Limit GitHub Pages je 1 GB, proto ne z14 (~1 GB).

15. **Registr ubytovacích zařízení ČSÚ** – druhý datový zdroj vedle OSM. Dataset „Hromadná ubytovací zařízení (adresní body)“ (data.gov.cz, CC BY 4.0, bez zvláštního práva k databázi) se stahuje 1. den v měsíci přímo v Supabase (`official.import_from_csu`, pg_cron). Bereme kempy a zařízení s místy pro karavany a stany (~790). Vrstva `official.objects` má **nejnižší přednost** – OSM i redakce ji vždy přebijí; slouží k doplnění chybějících míst. Záznam do 300 m od existujícího kempu se napojí na něj; jinak vznikne nové místo s legalitou „neznámo“ (registr nic neříká o pravidlech přespání). Když OSM později stejný kemp přidá, místo z registru se sloučí do OSM místa. První běh: 347 napojeno, 441 nových míst. Do OSM exportu se data ČSÚ nedostávají. Zdroj je uveden v mapě i v detailu místa.

16. **Zdroje, které nepoužíváme**: park4night, Campercontact, Stellplatz.info, ADAC/Pincamp, promobil, Mapy.com – podmínky zakazují přebírání obsahu bez souhlasu; jen případná smluvní spolupráce (vrstva `partner`).

17. **Voda a výlevky z OSM** – kromě výlevek (`amenity=sanitary_dump_station`) importujeme i místa na doplnění vody: `amenity=water_point` a `amenity=drinking_water` jen s `motorhome`/`caravans=yes|designated` (běžné pítka nebereme). Druh místa „Jen servis“, služba voda = ano.

18. **Filtr „určitě se vejdu“** – rozměrové limity zatím v datech prakticky chybí, proto při prázdném výsledku appka vysvětlí proč a nabídne ukázat i místa s neznámým limitem. Místa, kam se vůz prokazatelně nevejde, se schovávají vždy.

19. **Dohledávání na webu přes ChatGPT** – Edge Function `ai-research` (OpenAI Responses API + nástroj `web_search`, strukturovaný výstup). Spouští ji pg_cron v noci (2–5 h) po 2 místech, max `ai.settings.daily_limit` (výchozí 25) míst denně; každé místo znovu nejdřív za 180 dní. Ověření volání tokenem z Supabase Vault (`ai_cron_ok`), klíč `OPENAI_API_KEY` jen v tajemstvích Edge Functions.
    - AI vrací jen fakta s URL zdroje a jistotou; použijí se jen `high`/`medium` se zdrojem. Výsledek je vrstva `ai.objects` pod OSM a nad ČSÚ; v detailu je fialové upozornění „dohledala AI, neověřeno“ a odkazy na zdroje.
    - Legalitu přespání AI nemění – návrh jde do `moderation_queue`.
    - Nepřebíráme texty ani recenze, katalogy stání nepoužíváme jako zdroj.
    - Vypnutí: `update ai.settings set enabled = false;` Model a denní limit se mění tamtéž.

20. **Výlevka / voda / stání uvnitř kempu** – místo bez vlastního jména (nebo jen „Výlevka“, „Stání pro obytné vozy“…) dostane název nejbližšího pojmenovaného kempu do 400 m: „Výlevka · Autokemp Seč Pláž“, v detailu odkaz „Patří k: …“. Předpočítává `refresh_spot_context()` denně ve 4:55 (po importech) do `app.spot_context`.

21. **Voda jen pro obytné vozy** (oprava bodu 17) – `amenity=water_point` je v ČR často obyčejný kohoutek (hřbitovy, obce), žádný z 93 nebyl v OSM označený pro obytné vozy. Bereme proto jen vodu do 300 m od kempu / stání / výlevky / parkoviště pro obytné vozy (filtr `around` přímo v dotazu do Overpassu) nebo výslovně `motorhome`/`caravans=yes|designated`; užitkovou vodu (`drinking_water=no`) nikdy. Po změně zůstalo 16 míst, 76 bylo archivováno.

22. **Hledat** – při psaní našeptává místa z naší databáze (`api_find_spots`, bez diakritiky, snese překlepy). Obce a adresy přes Nominatim (OSMF) jen na Enter / tlačítko – jejich podmínky zakazují našeptávání; max. 1 dotaz/s, paměť dotazů, uvedení zdroje. Vypnutí na dálku: `update app.config set value = '"off"' where key = 'geocoder';`

23. **Vzhled** – přepínač Automaticky / Světlý / Tmavý v hlavičce (uloženo v zařízení, `data-theme` na `<html>` nastavené ještě před vykreslením). Mapa se přepne bez znovunačtení.

24. **Moje poloha** – při zakázaném přístupu appka řekne proč a jak ho povolit (Permissions API), při časovém limitu zkusí znovu s přesnou polohou; vždy nabídne hledání obce jako náhradu.

25. **Podrobnosti v detailu z veřejných zdrojů** – „Kontakt a informace“ (web, telefon, e-mail, vybavení, kapacita, provozovatel z OSM; sezóna, počet míst a lůžek z ČSÚ; web/telefon z AI vrstvy jen jako záloha), „V okolí“ (nejbližší LPG, čerpací stanice, supermarket, prádelna do 25 km; tabulka `osm.pois`, import každé pondělí 2:47), „Fotky z okolí“ (Wikimedia Commons, geosearch do 1 km přímo z prohlížeče, s autorem a licencí, upozornění, že fotka nemusí zachycovat přímo místo).

26. **Obytný vůz odvozený z karavanu.** Kemp, místo pro karavany nebo aire s `allows_caravan = yes` a bez údaje o obytných vozech dostane `allows_motorhome = yes` se zdrojem `derived` (v detailu „odvozeno“). Explicitní „no“ z kteréhokoli zdroje má přednost. Po nasazení: 683 míst.
27. **Rozměrové limity.** Kempy je prakticky nezveřejňují (0 z 1 753 v OSM). Místo toho ukazujeme omezení na silnicích do 400 m od místa (OSM `maxheight/maxweight/maxwidth/maxlength`, tabulka `osm.restrictions`, ~15,8 tis. úseků v ČR, týdenní cron). Je to vzdušnou čarou, proto jen jako upozornění a porovnání s vozem uživatele, ne jako tvrdý filtr.
28. **Formulář pro provozovatele** (`?doplnit=<id místa>`, odkaz i v detailu „Jste provozovatel?“). Veřejný, bez přihlášení; údaje jdou do `app.operator_submissions` a do moderace, zveřejní se až po schválení funkcí `operator_apply(id)` do redakční vrstvy. Kontakt odesílatele se nezveřejňuje. Ochrana: honeypot, max. 3 čekající hlášení na místo, 300 za den, validace hodnot.
29. **Filtry Zdarma / Celoročně / Se psem** (`p_extra` v `api_search_spots`). Celoročně = ČSÚ „Celoroční provoz“ nebo OSM `opening_hours=24/7`. „Se psem“ jen při výslovném `pets=yes` (zatím málo dat, doplní kempy ve formuláři).
30. **Oblíbená místa (srdíčko)** jen pro přihlášené, uložená na serveru (`app.favorites`), aby byla v telefonu i v počítači. Při sloučení duplicit se přenášejí. Max. 1000 na uživatele.
31. **Návrh nového místa uživatelem** (`api_propose_spot`): poloha = křížek uprostřed mapy, místo vznikne jako `in_review` (neviditelné) a jde do moderace; zveřejní `spot_publish(id)`. Duplicita do 40 m se odmítne s odkazem na existující místo. Max. 10 návrhů denně.
32. **Fotky od provozovatele** ve formuláři (sprchy, toalety, výlevka, stání, příjezd, areál; max. 12). Prohlížeč je zmenší na 1600 px JPEG, nahrají se do soukromého úložiště `spot-photos/inbox/<místo>/`, vidět jsou až po schválení (`operator_apply`) přes podepsané odkazy. Úložiště: max. 8 MB, jen JPG/PNG/WebP.
33. **Administrace** (`?admin`, v menu účtu jen pro roli `admin`): schvalování údajů od kempů (včetně náhledu fotek), návrhů nových míst a nahlášených problémů; každé rozhodnutí jde do `audit_log`. Role se přiděluje ručně v databázi.
34. **Klíč OpenAI z administrace** se ukládá šifrovaně do Supabase Vault (`openai_api_key`), appka ho zpět nevrací (jen poslední 4 znaky). Edge Function bere nejdřív tajemství `OPENAI_API_KEY`, jinak klíč z Vaultu přes `ai_openai_key()` (jen service_role). V administraci jde dohledávání zapnout/vypnout a nastavit denní limit.
35. **„Otevřeno celoročně“ od provozovatele** (`app.spot_overlay.year_round`) má přednost před ČSÚ i OSM ve filtru Celoročně.
36. **Administrace II** – záložky Přehled (čísla, co čeká), Ke schválení (kempy, návrhy míst, problémy, návrhy legality od AI se zdrojem), Místa (hledání i skrytých, úprava redakční vrstvy, legalita s poznámkou a příznakem „ověřeno na místě“, skrýt/zveřejnit), ChatGPT (klíč, zapnutí, limit, „spustit teď“ = stejné volání jako noční cron, poslední běhy), Uživatelé (role, blokace; sám sobě správce odebrat nejde). Každá změna do `audit_log`.
37. **Plán cesty podle rozměrů vozu.** Trasu počítá prohlížeč přes veřejný server Valhalla (FOSSGIS, profil `truck` s výškou, šířkou, délkou a hmotností z „Moje vozidlo“; bez rozměrů jako osobní auto), jen na kliknutí, se zdrojem. Vypínač `app.config.router = "off"`. Místa podél trasy vrací `api_spots_along` (linie zjednodušená na ≤500 bodů, 2–20 km od trasy, stejné filtry jako mapa, seřazeno podle km od startu). Při větším provozu přejít na vlastní Valhallu nebo placenou službu.
38. **Uložené trasy se zastávkami** (`app.trips`, `app.trip_stops`, k účtu, max. 100 tras a 60 zastávek). Zastávka se přidá v detailu místa („Přidat do trasy“), když je otevřený plán cesty. Ukládá se zjednodušená linie (≤500 bodů), takže otevření trasy nevolá výpočet znovu. „Navigovat přes zastávky“ otevře Google Mapy s až 9 zastávkami.
39. **Offline mapy po krajích.** Dlaždice (z0–8 celá ČR, z9–13 kraj) se stahují po kouscích z našeho `cz.pmtiles` (HTTP range, bez dalšího hostingu) do IndexedDB; mapa je bere nejdřív z telefonu (`offlineFirst` kolem pmtiles protokolu), TileJSON se ukládá pro offline start. Data všech míst ČR s detailem (bez fotek) jsou předpočítaná v `app.offline_pack` (cron 5:25) a stahují se s prvním krajem; offline hledání a filtry běží nad nimi stejně jako na serveru. Písma a ikony podkladu ukládá service worker. Prohlížeč může offline data při nedostatku místa smazat – žádáme `navigator.storage.persist()`.
40. **Našeptávač obcí** z vlastní tabulky `osm.places` (17 tis. obcí a částí z OSM, měsíční cron), protože Nominatim našeptávání zakazuje. Obce v hledání i v plánu cesty; adresy dál Nominatim po Enteru.
41. **Krátký popis místa** se skládá v appce (`summary.ts`) jen z údajů, které o místě máme (druh, nejbližší obec do 6 km z `osm.places`, sezóna, vozidla, služby, kapacita, cena, limity, okolí). Nic se nedomýšlí, funguje i offline. Popis z OSM (`description`) se ukazuje zvlášť s uvedením zdroje.
42. **Aktualizace appky:** service worker se kontroluje při startu, každou hodinu a při návratu do appky; nová verze se načte sama. Verze (čas sestavení) je v legendě.
43. **Provozovatel vs. návštěvník.** Kemp dostane e-mailem osobní odkaz `?doplnit=<id>&k=<klíč>` (`app.operator_tokens`, jeden tajný klíč na místo, lze zneplatnit). Údaje přes něj jsou „ověřený odkaz provozovatele“ (v administraci nahoře, zdroj „Provozovatel (ověřený odkaz)“). Veřejné tlačítko u místa je „Navrhnout úpravu“ – stejný formulář bez klíče, zdroj „Návrh úpravy od uživatele“. Obojí jde přes schválení. Vyžádání odkazu na oficiální e-mail kempu přijde s vlastní doménou a odesíláním pošty.
44. **Importy se opakují:** úlohy běží denně přes `app.run_import(job, interval, sql)`, ale importují jen když poslední úspěch je starší než interval (OSM 6 dní, obce a ČSÚ 27 dní); stav v `app.import_state`. Výpadek Overpass tak znamená zpoždění o den, ne o týden.
45. **Automatické slučování duplicit** (`app.auto_merge_duplicates`, denně 4:50): stejný název po očištění do 250 m, bezejmenné místo do 60 m od pojmenovaného, dvě bezejmenná do 25 m. Vítěz: pojmenovaný > bez „recepce“ > kemp > delší název > víc zdrojů > starší. Při prvním běhu sloučeno 36 dvojic. `merge_spots` přenáší i fotky, formuláře, klíče provozovatelů a zastávky tras; staré odkazy přesměrují.
46. **Sdílení a stránky pro vyhledávače.** Každé místo má statickou stránku `misto/<název>-<8 znaků id>/` (generuje `frontend/scripts/seo.ts` po buildu z `api_offline_pack`, denně v 6:41 UTC): titulek, popis, JSON-LD Campground, OG náhled pro sdílení, odkaz do mapy `?misto=<id>`. Plus `mista/` (přehled), `sitemap.xml`. Tlačítko Sdílet v detailu posílá tuto stránku (pěkný náhled ve WhatsAppu/Messengeru). Uloženou trasu lze sdílet odkazem `?trasa=<klíč>` (`app.trips.share_token`, lze zrušit). `robots.txt` začne platit až na vlastní doméně (na github.io musí být v kořeni domény).

## 47. Fotky od karavanistů a hlídání importů (25. 12. 2026)
- Přihlášený uživatel může v detailu místa přidat až 6 fotek (zmenšené v prohlížeči na 1600 px), s kategorií a popiskem. Limit 30 fotek za den na uživatele.
- Fotky jdou do `inbox/` a zveřejní se až po schválení v administraci (Ke schválení → Fotky od lidí).
- Přehled v administraci ukazuje stav importů (poslední úspěch, chyba, zpoždění).

## 48. Doplňování údajů z webů kempů (26. 12. 2026)
- Zdroj: jen vlastní weby provozovatelů (odkaz z OSM). Stahuje je databáze (`app.web_fetch`, StaniBot), text je v `app.web_snap`.
- Údaje (obytné vozy, karavany, voda, elektřina) zapisujeme do vrstvy `ai.objects`, a to jen tam, kde zatím nic nebylo. Zdrojový odkaz je v `ai.runs.result`.
- Park4night, Campercontact, Google Maps, Mapy.com ani Facebook nepoužíváme: jejich podmínky zakazují stahování a databáze jsou chráněné.
- První dávka: 221 webů vyhodnoceno ručně, doplněno 125 údajů u 90 míst.

## 49. Duplicity se stejným názvem dál od sebe (26. 12. 2026)
- ČSÚ dává bod podle adresy provozovatele, OSM areál kempu. Bývají od sebe až 3 km, takže dřívější limit 250 m je nesloučil.
- Nové pravidlo: stejný normalizovaný název do 3 km se sloučí. Obecné názvy (skautské tábořiště, Sektor…) se neslučují. Při vzdálenosti nad 250 m vyhrává záznam s OSM, protože má přesnější polohu.
- Dvojice s odlišně napsaným názvem slučujeme po ruční kontrole (`app.merge_by_id8`).

## 50. Tipy od karavanistů a počty u filtrů (26. 12. 2026)
- Nový druh místa `user_tip`: neověřené místo, kde někdo přespal bez problémů. Na mapě má fialovou barvu a ikonu podání rukou. V detailu je upozornění, že přespání je na vlastní odpovědnost. Nemá stránku pro vyhledávače.
- Uživatel ho přidává přes „Navrhnout místo“ volbou „Tip: přespal/a jsem tu bez problémů“. Před zveřejněním ho schvaluje administrátor.
- Hromadně tipy ze sociálních sítí nepřebíráme. Tabulky od uživatele neměly polohu a obsahovaly cizí příspěvky.
- Filtry služeb ukazují počet míst s danou službou v aktuálním výřezu mapy.

## 51. Import tabulky „Karavany a kempy Česko“ a poznámky k místům (26. 12. 2026)
- Tabulku dodal provozovatel aplikace (1 349 řádků s polohou). Nahraná je do `app.import_rows`, dávka `tabulka-2026-12-26`.
- Nová místa (dál než 150 m od existujících): 108 kempů a stání a 102 tipů karavanistů (list Parkování, jen „Popsaná noc“ a „Noční stání“). Řádky s podkladem „Katalog AKK“ nejsou zahrnuté, čekáme na souhlas AKK ČR.
- U existujících míst jsme doplnili jen chybějící údaje do `app.spot_overlay`.
- Poznámky jsou v `app.spot_notes` a detail je zobrazuje. `spot_info` je teď obal nad `spot_info_base`.
- Facebooková tabulka (512 názvů) byla dohledána přes Nominatim. Co OSM zná, ve Stání už je. Zbytek nemá dohledatelnou polohu.

## 52. Letecký pohled z ortofota ČÚZK (26. 12. 2026)
- Pokud k místu nikdo nepřidal fotky, ukazuje detail výřez z ortofota ČÚZK (dlaždice ORTOFOTO_WM, zoom 18) se špendlíkem. Ortofoto je od 1. 7. 2023 otevřená data pod CC BY 4.0, uvádíme „© ČÚZK, CC BY 4.0“.
- Snímky z Mapy.cz ani Google nepoužíváme, jejich podmínky to nedovolují.

## 53. Zmínky ze sítí (26. 12. 2026)
- Nový druh `user_mention`: parkoviště, o kterých někdo napsal, že se tam dá přespat, ale noc nepopsal. Z tabulky jde o „Pouhá zmínka“ a „Bez potvrzení“.
- Na mapě má žlutou barvu a ikonu bubliny. V detailu je upozornění, ať má člověk náhradní plán. Nemá stránku pro vyhledávače.

## 54. Služby z výlevky a vody uvnitř kempu (26. 12. 2026)
- Když v kempu, který bere obytné vozy nebo karavany, leží samostatná výlevka nebo voda (do 200 m, podle `app.spot_context`), kemp dostane výlevka/voda = ano. Přepisuje se jen tam, kde údaj chyběl.
- Běží každou noc ve 4:58 (`inherit-child-services`).

## 55. Rychlejší načítání (26. 12. 2026)
- Velké knihovny (MapLibre, PMTiles, Supabase) jsou v samostatných souborech. Stahují se souběžně a při nové verzi appky zůstanou v mezipaměti.
- Administrace, formulář pro kempy, plán trasy, offline, přidání místa a akce v detailu se stahují až při otevření.
- Service worker drží všechny soubory appky v telefonu, další návštěvy jsou okamžité.

## 56. Evidence údajů pro velká auta (26. 12. 2026)
- `app.vehicle_facts`: jeden řádek je jeden údaj o jednom místě. Má hodnotu, zdroj, URL, krátký podklad, způsob získání, stav (čeká / schváleno / zamítnuto) a datum. Každá změna se zapisuje do `app.vehicle_facts_history`.
- Důvěryhodnost zdrojů je v `app.vehicle_trust`: admin 95, provozovatel 90, návštěvníci 75, web provozovatele 70, OSM 55, podklady Stání 50, automatické dohledání 45, letecký snímek 25. Platí vždy schválený údaj s nejvyšší důvěryhodností (`app.vehicle_best`). Do základních limitů se propíše jen ten, takže horší zdroj lepší nepřepíše.
- Rozpory nad 10 % hlídá `app.vehicle_conflicts`.
- Před změnou jsou zálohy ve schématu `backup` (`*_20261226`).

## 57. Procházení webů kempů (26. 12. 2026)
- `app.crawl_spot` stáhne úvodní stránku a až 6 podstránek ze stejné domény, které podle adresy nebo textu vypadají užitečně (ceník, karavany, provozní řád, FAQ, služby). Respektuje robots.txt. Stažené stránky si 30 dní pamatuje v `app.web_pages`, takže se znovu nestahují.
- `app.extract_vehicle_facts` hledá v textu CZ/DE/EN/PL/NL výrazy pro max. délku, výšku, hmotnost, parcelu, nad 3,5 t, XXL a velká auta. Výsledky ukládá jako čekající údaje se zdrojovou URL a krátkým úryvkem. „Po domluvě“ jde do pole big_by_arrangement.
- Z plochy parcely se délka vozidla neodvozuje.
- PDF zatím nečteme (binární obsah). Je to další krok.
