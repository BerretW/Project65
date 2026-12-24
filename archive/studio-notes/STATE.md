# Stav

- Existující Rust TUI zůstává zachováno.
- C++ W65C02 běží ve Studiu a CLI přes C ABI se stávající Rust sběrnicí a
  periferiemi; Rust TUI nadále používá svůj původní procesor.
- Qt desktop obsahuje načítání ROM/BIN, Intel HEX, S-record a PRG do RAM,
  Run/Pause/Step/Step over/Reset, registry,
  výpis paměti, editaci RAM, dump RAM, sériový terminál, vykonávací a základní
  paměťové breakpointy, run-to-cursor,
  základní W65C02 disassembly, omezený instrukční trace, monitor zápisů PicoVGA,
  editaci CPU registrů
  a okno PicoVGA s
  fullscreen režimem a exportem snímku. PicoVGA umožňuje import a export
  znakové i barevné paměti, volbu textového nebo sprite protokolu, škálování
  a uložení video předvoleb. Exportovat lze také ROM a vybraný rozsah RAM.
  Ovládání rychlosti cílí 0,1×–10× základního 1 MHz, vlastní frekvenci nebo
  neomezený běh, podle počtu emulovaných instrukčních cyklů; závisí na výkonu
  hostitele a není modelem sběrnicových cyklů. Náhledy mapovaných periferií
  jsou neinvazivní. Rozložení doků a umístění oken se ukládá do
  uživatelského nastavení Qt.
  Není kompletní debugger.
- Chybí výběr CPU, 65C816, profily, plný memory editor, pokročilý disassembler,
  podmíněné breakpointy, plný sériový terminál a další milníky.
- Požadavek na výhradně C++ emulační jádro dosud není splněn.
- Rust i samostatné C++ CPU prošly dvěma externími funkčními sadami na ploché
  paměti; přerušení, WAI/STP, sběrnicové časování a periferie tím nejsou
  plně ověřeny.
- Windows Qt sestavení a základní ovládání byly integračně ověřeny; systémový
  dialog pro výběr ROM a Linux zatím ověřeny nebyly.
