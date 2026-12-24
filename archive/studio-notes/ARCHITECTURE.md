# Architektura

Studio a CLI vykonávají instrukce pomocí samostatného C++20 W65C02; Rust
`p65core` zatím poskytuje sběrnici a zařízení přes interní C ABI s callbacky.
Rust TUI si zachovává vlastní procesor. C++ `EmulatorCore` zajišťuje správu
životnosti a nepoužívá Qt.
Qt Widgets aplikace vlastní emulátor výhradně v pracovním vlákně a předává
GUI kopie registrů, RAM a framebufferu; sériová fronta komunikuje přes stejné
vlastní pracovní vlákno. CLI a CTest používají stejné jádro.

Omezení: tento mezikrok není čistě C++ jádro požadované zadáním. Časování je
po instrukcích, nikoli po jednotlivých sběrnicových cyklech. Rozhraní podporuje
vykonávací breakpointy a omezený instrukční trace, ale nemá profily,
deterministický replay ani stabilní verzované ABI.
