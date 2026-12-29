# P65 Asset Editor

Samostatný desktopový editor knihovny dlaždic a spritů pro PicoVGA PGA2350
(palety API A3+, tileset API A4+). Běží lokálně, bez serveru.

## Spuštění

Je potřeba Python 3, Tkinter a Pillow. Z kořene repozitáře:

```bat
py -m pip install -r tools\requirements.txt
py tools\asset-editor\editor.py
```

Na systémech, kde je Tkinter samostatný balíček, jej doinstalujte přes
správce balíčků systému. Projektový soubor obsahuje obrázky, takže jej lze
přenášet bez původních PNG/BMP.

## Postup

1. Zvolte **Dlaždice 8×8** nebo **Sprity 16×16**, případně průhlednou barvu
   z levého horního bodu, a přidejte jeden či více obrázků PNG/BMP. Rozměry
   musí být násobkem zvolené velikosti buňky; nic se automaticky neořezává.
   Volba průhledné barvy se ukládá pro každý zdroj při importu.
2. Vyberte zdroj a paletu 0–15. Kliknutím označte jednu buňku nebo tažením
   obdélník buněk a stiskněte **Přidat výběr**. Jedna buňka přidá běžný
   asset, výběr více buněk rovnou vytvoří metaobjekt (nejvýše 256 buněk,
   každý rozměr nejvýše 255).
   Tažení funguje i v opačném směru. Potřebné assety se přidají automaticky;
   již existující buňky se stejnou paletou se znovu použijí. Tlačítko
   **Přidat všechny buňky** přidává jednotlivé assety bez metaobjektu.
   Assety lze odebrat, přejmenovat a měnit jejich pořadí.
   Při vytvoření jednotlivého assetu nebo metaobjektu lze zadat vlastní
   ca65 identifikátor; výchozí názvy jsou `S1`, `S2`… pro sprity a `T1`,
   `T2`… pro dlaždice. Běžné assety a metaobjekty mají samostatné číselné
   řady. Hromadně přidávané buňky se pojmenují automaticky.
   Nové části metaobjektu dostávají názvy podle jeho názvu, například
   `T1_1`, `T1_2`; při kolizi se použije další volné číslo.
   Části použité v metaobjektech jsou ve výstupním seznamu standardně
   skryté; zobrazí je **Zobrazit části metaobjektů**. Skrytí mění pouze
   seznam, nikoli export nebo ID dlaždic. Šipky přesouvají asset mezi
   sousedními viditelnými položkami; jejich pořadí v exportu se tím mění.
   Pomocí **Nový asset** lze vytvořit prázdnou dlaždici nebo sprite podle
   zvoleného typu a palety. **Upravit pixely** otevře vybraný výstupní asset
   (také dvojklikem): levým tlačítkem a tažením kreslete vybranou barvou,
   pravým mažte. Index 0 je průhledný; k dispozici jsou i vymazání a zpět.
   Změny platí po uložení editoru a upravují zdrojovou buňku v projektu,
   tedy i další assety a metaobjekty, které ji sdílejí. Původní PNG/BMP na
   disku se nemění. Klíčová průhlednost upravovaného zdroje se při uložení
   převede na alfa kanál, aby se zachovala i mimo upravenou buňku. Stejné
   neprůhledné barvy palety se při převodu mapují na nejnižší shodný index.
   Přímo ve výběru obrázku lze jednu buňku nebo celý obdélník
   **Kopírovat**, **Vložit** a **Vymazat buňky** (také Ctrl+C, Ctrl+V a
   Delete po kliknutí do výběru). Vložení začíná vlevo nahoře ve vybrané
   oblasti; zdroj i cíl musí mít stejný typ a kopie se musí do cíle vejít.
   Schránka je interní a přenáší zdrojové pixely včetně průhlednosti, nikoli
   přiřazení palety. Vložení a vymazání vyžadují potvrzení a mění zdroj v
   projektu včetně všech sdílených assetů. Vymazání nemaže položky seznamu,
   jen zprůhlední jejich pixely. Klíčová průhlednost cíle se převede na alfa.
3. Kliknutím na vzorek upravte barvu: v dialogu vyberte úroveň modré a
   v mřížce červenou a zelenou (každý kanál 0–7, celkem 512 barev RGB333).
   Případně vytvořte paletu z **celého
   obrázku** nebo z **výběru obrázku**. Výchozí je celý obrázek; pro různé
   sprity na jednom sheetu označte oblast a zvolte výběr.
   Automatika zvolí 15 nejčastějších neprůhledných barev po převodu na RGB333;
   ostatní pixely převede na nejbližší barvu. Výběr palety změní jen náhled;
   vybranému assetu ji přiřadíte tlačítkem **Přiřadit assetu**. Pro vybraný
   metaobjekt tlačítko **Přiřadit paletu všem** změní paletu všech jeho
   assetů; používají-li je jiné metaobjekty, editor upozorní na sdílení.
   Změna samotné barvy v paletě ovlivní všechny assety, které ji používají.
   Vytvoření palety i úprava její barvy obnoví náhled ve vybrané
   paletě, ale samy o sobě ji assetům nepřiřazují.
4. V části **Metaobjekty** lze vytvořený metaobjekt upravit nebo založit
   nový zadáním názvu a rozměrů. Vybraný metaobjekt lze také přejmenovat
   tlačítkem **Přejmenovat**; změní se tím jeho symbol `p65_meta_nazev`
   v exportu. Tlačítko **Přejmenovat části podle metaobjektu** po potvrzení
   upraví názvy existujících částí, které nejsou sdílené s jiným metaobjektem.
   Stejný asset použitý vícekrát v jednom metaobjektu zůstává jediným
   assetem. Změní se jeho exportované symboly, které může používat externí
   kód; pořadí ani ID dlaždic se nemění. Znovu použité existující části
   se při vytváření metaobjektu automaticky nepřejmenovávají.
   V editoru mřížky vyberte existující asset
   stejného typu a kliknutím jej vložte do buňky; volba **(prázdné)** buňku
   vyprázdní. Tlačítko **Naplnit obdélníkem ze zdroje** začíná vybranou
   buňkou v hlavním okně. Výběr v seznamu zobrazí hotový metaobjekt vedle
   seznamu; šachovnice označuje průhlednost. Přepnutí palety dočasně zobrazí
   všechny části v této paletě, aniž by ji přiřadilo.
   Dlaždice použité v metatilech se započítávají do limitu 256 dlaždic.
   Tlačítko **Upravit pixely** otevře celý metaobjekt jako jeden obraz:
   vyberte paletu a barvu, levým tlačítkem kreslete a pravým mažte.
   Index 0 je průhledný; k dispozici jsou také zpět, vymazání, zvětšení
   a posuvníky pro velké metaobjekty. Žluté čáry označují hranice buněk.
   **Použít** přenese změny do editoru mřížky, který je pak nutné uložit.
   Původní sdílené assety se nepřepisují; nezměněné buňky se znovu použijí.
   Změněná buňka musí mít všechny neprůhledné barvy v jedné paletě,
   jinak editor změnu odmítne a umožní ji opravit.
   V editoru metaobjektu otevřete **Posunout / zmenšit**: šipky posouvají
   obsah po pixelech (nebo po zvoleném kroku), aniž by ořízly obraz.
   **Oříznout průhledné okraje** přesune obraz vlevo nahoru a zmenší mřížku
   na nejmenší potřebný počet buněk. Náhled ukazuje i posun vůči původnímu
   počátku; souřadnice vykreslení ve vlastním programu případně upravte o
   opačný posun. Výsledné části jsou nové assety, původní zdroje se nemění.
   Při uložení lze potvrdit odstranění původních částí nepoužitých jinými
   metaobjekty, čímž se zmenší i export. Editor neví, zda je používá externí
   kód; odstranění také může změnit ID dalších dlaždic. Bez odstranění
   původní assety v exportu zůstávají. Pokud se po posunu v jedné buňce
   sejdou barvy, které nelze přesně vyjádřit žádnou jednou paletou,
   editor změnu odmítne; upravte palety nebo posun.
5. Uložte projekt jako `.p65assets.json` a exportujte `assets.inc65`.
   Projekt zahrnuje i zdroje, které ještě nejsou ve výstupu. Starší projekty
   bez metaobjektů zůstávají použitelné.

Průhledný je index 0: PNG alpha menší než 128 nebo zvolená barva klíče.
Ostatní pixely se mapují výhradně na indexy 1–15, včetně neprůhledné černé.
Pro BMP bez alfa kanálu lze použít klíčovou barvu. Náhled zobrazuje
průhlednost šedě. Položku 0 palety lze měnit (používají ji i text/pozadí),
ale pro dlaždice a sprity zůstává průhledná.

## Formát exportu

Soubor je include pro **ca65**, ne hotový program ani sada příkazů pro
PicoVGA. Vložte jej do vhodného segmentu pomocí `.include "assets.inc65"`
a dbejte na dostupnou paměť. Obsahuje:

- `p65_palette_N`: 16 dvojic `LO,HI`, kde `LO = 16*G+B` a `HI = R`,
  pouze pro použité palety. Pro zápis položek pošlete pakety
  `$1B,$06,N,index,LO,HI`; samotná data v include nic nenahrávají.
- `p65_tile_count`, `p65_tileset`, `p65_tileset_end`: vybrané dlaždice
  postupně od ID 0, nejvýše 256; 32 bajtů na dlaždici. Každá má také
  symboly `p65_asset_nazev`, `p65_asset_nazev_id` a
  `p65_asset_nazev_palette`. Data nahrajte do cíle 3
  PicoVGA od bajtové adresy 0. ID 0 není rezervováno; pokud chcete prázdnou
  dlaždici na ID 0, umístěte ji jako první.
- Každý sprite má `p65_asset_nazev`, `p65_asset_nazev_palette` a 128 bajtů
  bitmapy pro příkaz `$1B,$03`. Pořadí obou formátů je po řádcích, levý
  pixel v horním nibblu. Prefix také zabraňuje kolizi s instrukcemi ca65.

Paletu spritu je třeba vybrat příkazem `$1B,$07,ID,paleta`; paleta dlaždice
se nastavuje v buňce mapy jako dvojice `ID,paleta`. Editor nevytváří mapy,
nenahrává data do zařízení a neomezuje počet sprite bitmap podle počtu
současně zobrazených hardwarových spritů. Převod míří na PGA2350: starší
varianty PicoVGA interpretují vícebarevné sprity odlišně.

### BMP

Vedle zvoleného `.inc65` vznikne `<název>_tileset.bmp` a/nebo
`<název>_sprites.bmp` podle použitých typů assetů. Oba jsou 24bitové RGB,
po řádcích v pořadí exportovaných assetů, maximálně 16 buněk v řádku.
Dlaždice ve sheetu odpovídají ID v tilesetu; sprity mají své pořadí v seznamu.
Barvy odpovídají převedeným paletám RGB333. Průhledné pixely i nevyužité
buňky jsou purpurové `#FF00FF`; BMP tímto způsobem **neuchovává alfa kanál**
a stejná neprůhledná barva je od průhlednosti nerozlišitelná.
Metaobjekty tvoří odkazy na stejné assety, nikoli další položky ve sheetech.

### Metaobjekty

`p65_meta_nazev` obsahuje šířku a výšku v buňkách a po nich buňky po řádcích.
Metatil má pro každou buňku dvojici `tile_id,paleta` (prázdná: `$00,$FF`).
Metasprite má pro každou buňku `.word adresa_bitmapy` a `.byte paleta`
(prázdná: `$0000,$FF`). Tyto tabulky jsou formátem editoru, nikoli přímým
paketem PicoVGA. Include obsahuje pouze data a konstanty, nikoli vykreslovací
rutiny; jejich použití zajišťuje vlastní program.

## Testy

```bat
py -m unittest discover -s tools\asset-editor -p "test_*.py"
```

Test sestavení výsledného include se spustí, pokud je dostupný `ca65`.

## CLI – automatizace bez GUI

CLI potřebuje pouze Python 3 a Pillow (nepotřebuje Tkinter ani displej).
Pracuje přímo se stejným projektovým formátem v1 jako desktopový editor.
Příklady z kořene repozitáře (na Windows lze použít `py` místo `python`):

```sh
python tools/asset-editor/cli.py --help
python tools/asset-editor/cli.py -p tools/asset-editor/exampledata/project.p65assets.json info
python tools/asset-editor/cli.py -p game.p65assets.json init
python tools/asset-editor/cli.py -p game.p65assets.json import ship.png --kind sprite --auto-palette --palette 2
python tools/asset-editor/cli.py -p game.p65assets.json add 0 0 0 --name ship --palette 2
python tools/asset-editor/cli.py -p game.p65assets.json render ship ship-preview.png --scale 8
python tools/asset-editor/cli.py -p game.p65assets.json export build/assets
python tools/asset-editor/editor.py game.p65assets.json
```

Každý úspěšný příkaz vypisuje JSON s `ok: true` na stdout; při chybě
zpracování vypíše JSON na stderr a vrátí nenulový kód. Chybná syntaxe
argumentů vypíše nápovědu argparse. Všechny souřadnice, indexy zdrojů,
palet a barev jsou od nuly; zdroj lze označit také jedinečným názvem.
Názvy assetů a metaobjektů se při vyhledávání nerozlišují podle velikosti
písmen. Přesná syntaxe: `cli.py -p projekt.json PŘÍKAZ --help`.

| Příkaz | Účel |
|---|---|
| `init`, `info` / `list`, `validate` | Založení, inventář, validace |
| `import` | PNG/BMP; volitelně `--all`, `--key`, `--auto-palette` |
| `add` | Jedna buňka nebo obdélník (`--width`, `--height`, `--meta NAME`) |
| `new-asset`, `paint`, `replace` | Prázdný asset, pixel, náhrada bitmapy |
| `rename`, `remove`, `move`, `assign` | Správa assetů a jejich pořadí |
| `source-remove` | Odstranění nepoužívaného zdroje |
| `palette-set`, `palette-auto` | RGB333, automatická paleta (i `--rect X Y W H` v buňkách) |
| `meta-create`, `meta-set`, `meta-rename`, `meta-remove` | Správa metatilů a metaspritů |
| `render` | PNG náhled z převáděných dat, `--meta` pro metaobjekt |
| `export` | ca65, BMP, binární data a manifest |
| `batch` | Více změn v jediném uložení |

Například pro generátor her lze připravit soubor `commands.json`:

```json
[
  ["new-asset", "wall", "--kind", "tile", "--palette", "1"],
  ["palette-set", "1", "1", "7", "4", "0"],
  ["paint", "wall", "2", "3", "1"],
  ["meta-create", "floor", "2", "1", "wall", "wall"]
]
```

`python tools/asset-editor/cli.py -p game.p65assets.json batch commands.json`

Batch přijímá pole argumentů (nikoli příkazy shellu). Pokud libovolná
změna selže, původní projekt zůstane beze změny. Jednotlivé mutace se
také validují před uložením. Přejmenování aktualizuje metaobjekty;
odstranění použitého assetu vyžaduje `--detach`. Pozor: změna pořadí nebo
odstranění dlaždice mění následná ID; malování a náhrada obrázku mění
všechny assety sdílející stejnou zdrojovou buňku. Původní PNG se nemění.
Stejné RGB333 barvy v paletě se při balení mapují na nejnižší index.

### Binární výstup

- `assets.inc65`: dosavadní kompatibilní assemblerový export.
- `tiles.bin`: 32 B na dlaždici, v pořadí tile ID.
- `sprites.bin`: 128 B na bitmapu spritu, v pořadí spritů; index
  **není** hardwarové ID spritu.
- `palettes.bin`: všech 16 palet, 32 B každá; dvojice LO, HI jako v ABI.
- `manifest.json`: verze 1, názvy, zdroje, palety, metaobjekty a
  soubor, offset, velikost, index a ca65 symbol každého assetu.
- BMP sheety pro přítomné druhy assetů.

Export a render bez `--force` nepřepisují existující soubory.
Pro opakované sestavení používejte čistý výstupní adresář (export
neodstraňuje starší nepoužívané BMP). Soubory jsou zapisovány atomicky
jednotlivě, ne jako jedna transakce. GUI nově podporuje rychlé ukládání
Ctrl+S, Uložit jako, otevření projektu z příkazové řádky, hledání assetů
(včetně skrytých částí metaobjektů), posuvníky, zoom 1–4× a export
celého binárního balíčku. Pokud byl
projekt mezitím změněn přes CLI, GUI upozorní při uložení a je nutné
projekt znovu otevřít. Kontrola změny na disku není zámek pro souběžné
zápisy v témže okamžiku.

## Herní data – tilemapy, animace, kolize

Otevřete **Herní data…**. V samostatném okně jsou tři záložky.
Změny se přenesou do hlavního projektu tlačítkem **Použít** (poté projekt
uložte). Zrušení zahodí pouze změny herních dat.

- **Tilemapy:** rozměr 1–64 buněk v každém směru, výběr dlaždice,
  paleta buňky, vyplnění, metatilové razítko, kreslení tažením,
  pravé tlačítko maže, zoom a posuvníky. V režimu kolizí lze malovat
  hodnoty 0–255 (význam bitů určuje hra) s červeným překryvem.
  Prázdné části metatilového razítka ponechávají podklad.
- **Animace:** seznam snímků z dlaždic, spritů, metatilů či metaspritů
  stejného typu, délka jednotlivého snímku 1–65535 herních ticků,
  opakování nebo jednorázové přehrání. Náhled běží rychlostí 60 ticků/s;
  vlastní hra může používat jinou frekvenci.
- **Kolizní masky:** pixelové 1bitové masky nad 8×8/16×16 assetem,
  generování podle neprůhlednosti, plná/prázdná maska a ruční kreslení.

Projekt bez herních dat zůstává ve formátu v1. Projekt s herními daty
má verzi 2: nový editor čte obě, starší editor v2 bezpečně odmítne.
Přejmenování assetů a metaobjektů udržuje odkazy; odstranění položky
používané mapou, animací nebo maskou je blokováno.

### CLI

```sh
python tools/asset-editor/cli.py -p game.p65assets.json init
python tools/asset-editor/cli.py -p game.p65assets.json batch tools/asset-editor/examples/game_data_demo.json
python tools/asset-editor/cli.py -p game.p65assets.json render level level.png --map --collision --scale 3
python tools/asset-editor/cli.py -p game.p65assets.json render spark spark.png --anim --frame 1 --scale 8
python tools/asset-editor/cli.py -p game.p65assets.json render spark_hit mask.png --mask --scale 8
python tools/asset-editor/cli.py -p game.p65assets.json export build/assets
```

Ukázka nepoužívá žádné externí obrázky. Seznam všech příkazů
`cli.py --help`; přesný formát argumentů `cli.py -p game.p65assets.json map-set --help`.

| Příkazy | Funkce |
|---|---|
| `map-create`, `map-set`, `map-fill`, `map-stamp` | Vytvořit mapu, malovat dlaždice/metatily |
| `map-collision`, `map-rename`, `map-remove` | Kolizní příznaky a správa map |
| `anim-create`, `anim-add`, `anim-set`, `anim-drop` | Animace a její snímky |
| `anim-loop`, `anim-rename`, `anim-remove` | Opakování a správa animací |
| `mask-create`, `mask-set`, `mask-reset`, `mask-rename`, `mask-remove` | Pixelové masky |

Souřadnice map a masky, index snímku i paleta jsou od nuly.

### Binární ABI herních dat (v2)

Všechny herní soubory mají v manifestu příslušnou položku
`game_files` s názvem, velikostí a assemblerovým symbolem.
Dosavadní soubory a symboly zůstávají beze změny. Nová data jsou
také součástí `assets.inc65` (pro větší projekty používejte jednotlivé
binární soubory, aby se celý balíček nemusel vejít do jedné banky P65).

| Soubor | Obsah |
|---|---|
| `map_NAME.bin` | 8192 B, přesně 64×64 buněk po řádcích, dvojice tile ID a paleta |
| `map_collision_NAME.bin` | 4096 B, jeden byte příznaků na buňku, stride 64 |
| `anim_NAME.bin` | 3 B hlavička + 5 B na snímek |
| `mask_NAME.bin` | 8 B pro 8×8 nebo 32 B pro 16×16; řádky zleva, nejlevější pixel je bit 7 |

Pro neprůhledné dlaždice se používá bitmapa zakódovaná výchozí paletou
assetu. Paleta jednotlivé mapové buňky pouze přebarví existující indexy,
stejně jako na PicoVGA. Pro prázdné buňky i doplnění menší mapy do 64×64
musí projekt obsahovat alespoň jednu plně průhlednou dlaždici; export
sám najde její aktuální ID a odmítne export, pokud chybí.
Mapu lze nahrát do PicoVGA cíle 1 nebo 2 (BG0/BG1), od adresy 0;
přenos je úlohou herního programu, nikoli editoru.

Animace: hlavička `kind, loop, count` (kind 0 tile, 1 sprite,
2 metatile, 3 metasprite). Snímek: `index_lo,index_hi,palette,ticks_lo,ticks_hi`.
Index je tile ID, pořadí sprite bitmapy nebo pořadí metaobjektu v manifestu.
Paleta je výchozí paleta assetu, pro metaobjekt FF (použijí se jeho
palety). Assemblerový export přidá tabulku ukazatelů
`p65_game_sprite_ptrs` nebo `p65_game_meta_ptrs`, pokud ji animace potřebuje.
Nejde o hardwarová čísla sprite slotů. Animace i kolize jsou herní
datové formáty, které musí zpracovat aplikační kód.

Masky používají 1 pro kolizi, 0 pro volný pixel. Příznaky mapy mají
význam definovaný hrou, například bit 0 = pevná stěna, bit 1 = nebezpečí.
Změna grafiky masku automaticky nepřegeneruje; lze ji obnovit explicitně.
