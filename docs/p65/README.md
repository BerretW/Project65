# P65 a EXRAM

- [Vývoj bankovaných her](P65_GAME_DEVELOPMENT.md) – ukázky, linker a spuštění.
- [Formát souboru `.P65`](P65_FILE_FORMAT.md) – hlavička, banky a packer.
- [Aplikační ABI](P65_APPLICATION_ABI.md) – vstupní bod, návrat a volání mezi bankami.
- [EXRAM kernel API](EXRAM_KERNEL_API.md) – registry a služby firmware.
- [Správa paměti EXRAM](EXRAM_MEMORY_MANAGEMENT.md) – vlastnictví bank; alokátor, kopírování, správa P65 programů (`XDEL`) a mapa bank (`XMAP`) jsou hotové, RAMDisk a BankBASIC v EXRAM zatím ne.
- [Sériové nahrávání](P65_SERIAL_UPLOAD.md) – Studio, XMODEM a hardwarové požadavky.
- [Ruční akceptace na hardwaru](EXRAM_ACCEPTANCE.md) – postup, očekávaný výstup a známá omezení (na fyzické desce zatím neprovedeno).

Pro sestavení ROM zapni [profil EXRAM](../../Firmware/README.md#exram-512-and-p65).
Zdrojové kódy příkladů jsou v [examples/p65](../../examples/p65/).
