# Rozhodnutí

- Existující Rust jádro je dočasně použito přes C ABI: umožňuje navázat na
  funkční model místo neověřeného přepisu CPU. Nesplňuje cílový požadavek
  čistého C++ jádra; nutné rozhodnutí a práce v M1.
- Debuggerový `peek` používá neinvazivní přístup k mapovaným periferiím;
  nemapované oblasti nemají platnou hodnotu. Inspekce nesmí měnit stav stroje.
- GUI zobrazuje pouze implementované operace a neoznačuje existující model za
  přesný na úrovni jednotlivých sběrnicových cyklů.
- Vizuální směr: tmavě modrošedý pracovní podklad, fialové zvýraznění ovládání,
  systémové písmo a monospace data, rozložení pomocí dock panelů. Oddělené
  video okno má vlastní jednoduchý černý rám bez dekorativních efektů.
