# P65 a EXRAM

- [Vývoj bankovaných her](P65_GAME_DEVELOPMENT.md) – ukázky, linker a spuštění.
- [Formát souboru `.P65`](P65_FILE_FORMAT.md) – hlavička verze 2 s logickými bankami a packer.
- [Aplikační ABI](P65_APPLICATION_ABI.md) – rezidentní moduly, životní cyklus, volání mezi bankami, zdroje nahrávání a typy modulů.
- [Systémové moduly](P65_MODULE_GUIDE.md) – ovladače, knihovny a služby: rozhraní, závislosti, init/shutdown, blokové zařízení a disketový ovladač `FDC.P65`.
- [VFS 2.0 – návrh ABI](VFS_ABI.md) – jednotné cesty, souborové systémy a plán migrace.
- [EXRAM kernel API](EXRAM_KERNEL_API.md) – registry a služby firmware.
- [Správa paměti EXRAM](EXRAM_MEMORY_MANAGEMENT.md) – vlastnictví bank; alokátor, kopírování, až 8 rezidentních programů (`XLIST`, `XDEL`), mapa bank (`XMAP`) a RAMDisk v EXRAM jsou hotové, BankBASIC zatím ne.
- [Sériové nahrávání](P65_SERIAL_UPLOAD.md) – Studio, XMODEM a hardwarové požadavky.
- [Ruční akceptace na hardwaru](EXRAM_ACCEPTANCE.md) – postup, očekávaný výstup a známá omezení (na fyzické desce zatím neprovedeno).

Pro sestavení ROM zapni [profil EXRAM](../../Firmware/README.md#exram-and-p65).
Zdrojové kódy příkladů jsou v [examples/p65](../../examples/p65/).

- [Experimental external BASIC.P65 firmware](BASIC_P65_MIGRATION.md)

- [P65 Commander](COMMANDER.md) – dvoupanelový správce souborů.
