# Demonstrace

1. Nainstalujte CMake, C++20, Rust a Qt 6.4+ Widgets.
2. Sestavte a spusťte CTest podle `studio/README.md`.
3. Spusťte `p65studio`, zvolte 8192B ROM a použijte Step/Run/Pause/Reset.
   Sledujte registry a zero page. ROM musí existovat lokálně; výsledky závisí
   na jejím obsahu.
4. Okno PicoVGA lze zavřít a tlačítkem PicoVGA znovu otevřít. Při zápisech
   firmware do zařízení se má zobrazit odpovídající obraz.
5. CLI: `p65studio-cli ROM.bin 1000` vypíše skutečný stav po nejvýše 1000
   krocích. Tato ukázka není testem kompletní instrukční sady.
