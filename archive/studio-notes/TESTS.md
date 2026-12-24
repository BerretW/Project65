# Testy

- Samostatné C++ W65C02 prošlo oběma externími Klaus sadami (30 646 176 a
  21 986 985 instrukcí), testem všech 262 144 kombinací decimal operandů
  a carry a cílenými testy WAI, STP, NMI a adresování. Přes C ABI bylo
  ověřeno NMI z VIA1 po přesunu objektu Machine, včetně probuzení WAI a zápisů
  zásobníku. Samostatně byl ověřen boot skutečné ROM a PicoVGA stress program v obou
  režimech. Windows CTest a standardní Rust testy prošly. Jde o instrukční,
  nikoli sběrnicově přesný model.
- Výchozí `cargo test --manifest-path emulator/Cargo.toml --offline` prošel;
  ignorovaný test PicoVGA firmware API byl spuštěn samostatně a prošel.
- Dva ignorované BASIC testy selhaly i na původním sestavení se stávající ROM.
- Průběžné Windows MSVC/CMake/CTest: test skutečného vykonání LDA, STA, STP,
  resetovacího vektoru, RAM, obrazu PicoVGA, ACIA RX/TX a neinvazivního
  I/O čtení prošel. Po doplnění konzole prošly build i CTest znovu.
- Windows Qt 6.8.3: při spuštění vizuálně ověřena obě okna a registry.
  Integrační CTest ověřil programové načtení ROM přes GUI, Step a Run,
  načtení RAM programu a nastavení PC, navigaci a editaci paměti, RAM dump,
  výstup ACIA, vykreslení PicoVGA a zavření/znovuotevření video okna.
  Celočíselné a plynulé škálování ověřují testy geometrie a vykreslení,
  včetně běhu s měřítkem displeje 125 %.
  Intel HEX parser testuje checksumy, formát, adresní režimy, hranice, překryvy
  a chybějící EOF; GUI test spouští načtený program a ověřuje, že chybný
  soubor nezmění RAM. Lokální stress test PicoVGA byl porovnán HEX proti BIN
  bajt po bajtu na skutečných adresách. Ignorovaný Rust integrační test
  skutečnou AppartusOS ROM nabootuje a stress program provede až po závěrečný
  text v PicoVGA paměti a potvrzení přes ACIA.
  PRG a Motorola S-record testují adresy, validitu záznamů a hranice; GUI
  načtený S-record spustí a chybný soubor nesmí změnit RAM.
  Volba textového a sprite protokolu ověřuje chování ESC, reset a přerušení
  rozpracovaného paketu; C++ test prochází přes stejné rozhraní jako Studio.
  Step over ověřuje rekurzivní návrat na stejnou adresu s jiným SP,
  zachování breakpointů a náhradní jednotlivý krok mimo JSR.
  GUI test používá izolovaný INI soubor; před touto opravou mohl na Windows
  změnit běžná uživatelská nastavení rozložení a video voleb Studia.
  Integrační test ověřil i vykonávací breakpoint; Rust test navíc ověřuje
  zastavení na vstupu IRQ před načtením první instrukce handleru.
  Neinvazivní čtení ACIA, VIA, TMS9918A a PicoVGA bylo ověřeno Rust testem.
  Řízení rychlosti ověřuje deterministický test výpočtu i běžící smyčka na
  0,1× s horní tolerancí; výběr vlastní frekvence a zrušení dialogu ověřuje
  GUI test. Efektivní frekvenci měřenou panelem ověřuje tentýž běh.
  Cílová rychlost není zárukou výkonu hostitele.
  Integrační test ověřil přepnutí fullscreen a obsah uloženého PNG snímku.
  Disassembler ověřuje různé adresovací režimy, větvení, nedostupnou paměť a
  GUI sledování PC, přechod na zadanou adresu i navigaci na cíl větvení.
  Inspektor zásobníku ověřuje skutečnou instrukci PHA a změnu SP a RAM.
  Inspektor PicoVGA ověřuje skutečný zápis programu a editaci poslední buňky
  v obou pamětech, včetně zachování adresového registru.
  Přehled I/O ověřuje rozlišení VIA1/IC18 a VIA2/IC16 a dostupnost registrů
  PicoVGA; vedlejší účinky čtení ověřují samostatné testy Rust jádra.
  Trace je ověřen vůči vykonaným instrukcím, breakpointu a limitu bufferu;
  GUI test ověřuje zapnutí, obsah, CSV export a vymazání.
  Paměťové watch body jsou ověřeny přidáním, změnou hodnoty, nemapovanou
  adresou a odstraněním.
  Editace CPU registrů je ověřena přes nativní API a Qt worker. Uložení
  rozložení se testuje skrytím panelu a obnovením v novém okně s izolovanými
  testovacími nastaveními. Oba CTest testy prošly třikrát po sobě.
  GUI test ověřuje také DEC/BIN formát a předchozí zobrazenou hodnotu registru.
  Nastavení a vynulování jednotlivého příznaku je ověřeno přes Qt worker.
  Paměťové breakpointy zachycují čtení, zápis, fetch i I/O; testováno je
  pořadí při read-modify-write, neinvazivní čtení debuggeru, zápis při vstupu
  IRQ a zastavení GUI po zápisu do PicoVGA. Run-to-cursor a jednorázové
  zastavení na vektoru přerušení jsou ověřeny v GUI a testu jádra.
  Překrývající se paměťové rozsahy, jejich nezávislé odstranění a limit 64
  pravidel ověřují testy jádra a rozsah přes API i GUI.
  Monitor PicoVGA byl ověřen vůči skutečnému zápisu programu i zrcadlené
  adrese, limitu kruhového bufferu, vypnutí a vymazání záznamu. Čas události
  je pouze cyklus začátku instrukce, nikoli odhad sběrnicového cyklu.
  Dekódování sprite paketů kontroluje platné, neplatné a neznámé příkazy a
  bitmapové parametry; GUI test ověřuje zobrazení skutečně odeslaných paketů.
  Volitelný desktopový test s lokální APPARTUS_OS.bin třikrát ověřil boot,
  výpis promptu, odeslání `VER` přes GUI terminál a odpověď skutečného shellu.
  Rovněž volá firmware API pro zařízení PICO a přímý PICO_PUTC a kontroluje
  výsledný obsah video paměti.
  Okamžitý sériový vstup ověřuje znaky, Ctrl+R, Enter a odmítnutí znaků mimo
  Latin-1; řádkový režim je ověřen samostatně. Přeplnění fronty vstupu odmítne
  celý zápis a po uvolnění místa dovolí opakování.
  Nativní dialog otevření souboru nebyl kvůli přístupnosti ověřen.
  CLI spustilo lokální AppartusOS ROM po 1000 krocích.
- Externí funkční binárky Klaus Dormann prošly na samostatné ploché 64KiB
  sběrnici: 6502 po 30 646 176 a 65C02 extended po 21 986 985 instrukcích.
  Neověřují časování sběrnice ani skutečné periférie; použitá 65C02 binárka
  vynechává WAI a STP. Reprodukce a SHA-256 jsou v `studio/README.md`.
  Samostatné cílené testy ověřují probuzení WAI maskovaným IRQ, prioritu NMI,
  uložení a obnovu stavu a hranové spouštění NMI.
  Počítadlo instrukcí ověřuje běh LDA/STA/STP a nezapočtení WAI idle a STP.
  Společná cesta TUI i Studia ověřuje posun VIA timeru o instrukční i IRQ
  cykly a počítání idle cyklů během WAI.
  ADC/SBC v decimal mode mají vyčerpávající test všech 40 000 kombinací
  platných BCD operandů a samostatný test všech 262 144 kombinací bajtů a
  vstupního carry, včetně N/V/Z/C; přídavný cyklus se testuje v každém
  adresovacím režimu a jeho propagace do VIA timeru. Obě externí CPU
  funkční sady znovu prošly po opravě.
- Linux CI a fyzický hardware nebyly ověřeny.
