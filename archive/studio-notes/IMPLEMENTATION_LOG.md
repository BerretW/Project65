# Záznam implementace

- Přidáno samostatné C++ W65C02 a zapojeno do Studia/CLI přes Rust sběrnici;
  testováno dvěma externími CPU sadami a skutečnou ROM se stress programem.
- Analýza lokálního Rust emulátoru, Project65 mapy a PicoVGA dokumentace.
- Přidána statická knihovna s C ABI, C++20 RAII API, CLI a CMake/CTest.
- Přidán základ Qt Widgets s pracovním vláknem a samostatným PicoVGA oknem.
- Přidána základní sériová konzole a test RX/TX přes skutečný model ACIA.
- Přidány základní vykonávací breakpointy kontrolované před načtením instrukce,
  navigace/editace RAM, nahrání BIN a export RAM.
- Přidán W65C02 disassembler, inspektory I/O, zásobníku a PicoVGA paměti,
  jednotlivé memory watches a omezený instrukční trace s CSV exportem.
- Doplněny řízení cílové rychlosti, měření skutečné frekvence, sériový vstup
  po klávesách, fullscreen a PNG snímek PicoVGA.
- Sjednoceno posouvání periferií podle cyklů CPU pro Rust TUI i Studio.
- Přidány breakpointy na rozsahy čtení/zápisu, run-to-cursor, editace
  registrů a příznaků, ASCII náhled RAM a uložení rozložení debuggeru.
- Přidán omezený monitor zápisů PicoVGA a dekódování sprite paketů.
- Přidán import Intel HEX do RAM s validací a možností nastavit PC.
- Přidán import/export znakové a barevné paměti PicoVGA a export rozsahu RAM.
- Stress program PicoVGA byl spuštěn se skutečnou AppartusOS ROM v emulátoru.
- Přidána volba textového nebo sprite protokolu PicoVGA podle verze firmware.
- Opraven decimal ADC/SBC a jeho instrukční časování; doplněny vyčerpávající
  testy všech kombinací operandů a carry.
- Integrační GUI test spouští dostupnou AppartusOS ROM, příkaz VER a volání
  firmware API pro PicoVGA.
- Stávající CPU prošel dvěma externími funkčními sadami s plochou pamětí;
  rozsah a omezení výsledků jsou v TESTS.md.
- Přidána konfigurace CI; její běh na GitHubu dosud nebyl ověřen.
