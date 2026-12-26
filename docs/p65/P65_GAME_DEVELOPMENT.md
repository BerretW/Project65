# Building P65 games

Build the examples from the repository root with Python and cc65 on PATH:

```powershell
.\build_p65_examples.bat
```

Images are written to `output/examples/p65/`.
`HELLO.P65` uses only ACIA. `COUNTER.P65` keeps data in its own bank between
runs. `BANKDEMO.P65` calls code in its second bank and returns. `VGADEMO.P65`
uses a PicoVGA sprite packet stored in its second bank.
`HWTEST.P65` runs the real-hardware acceptance checks documented in
[examples/p65/README.md](../../examples/p65/README.md), and `EXRTEST.P65` tests
the bank allocator and copy calls; see the
[acceptance procedure](EXRAM_ACCEPTANCE.md).
`FULL512.P65` occupies all 524288 bytes, including the header, and is useful
for a maximum-size transfer check on an empty 32-bank card. Use `XTEST` for a
destructive whole-card test; no application image is needed. Resident programs
own their banks and `XTEST` is refused; run `XDEL ALL` first.

Assemble banks separately with `ca65 -I Firmware\src`. Use
[p65_bank0.cfg](../../Firmware/config/p65_bank0.cfg) for bank 0: reserve 64 bytes
in segment `HEADER`, and put entry code in `CODE` (starts at `$8040`).
Use [p65_bank.cfg](../../Firmware/config/p65_bank.cfg) for later banks, linked
at `$8000`. Pad each non-final bank to `$4000` bytes before concatenation
via [p65pack.py](../../tools/p65pack.py). Put code and graphics, sound or maps in
separate bank sources; an address within another bank is not a direct
normal pointer. Bank numbers are logical: call another bank with
`OS_MOD_CALL` and get its physical number with `OS_MOD_BANK`, as in
[bankdemo.asm](../../examples/p65/bankdemo.asm) and
[vgademo.asm](../../examples/p65/vgademo.asm). See the
[application ABI](P65_APPLICATION_ABI.md) for the calling contract and the
[file format](P65_FILE_FORMAT.md) for metadata.

On a PicoVGA A5/A6 board, copy the unpadded `.P65` file to FAT storage with
an 8.3 name, then enter `XLOAD /GAMES/HELLO.P65` and `XRUN HELLO`. Root names
also work without a leading slash. Alternatively use
[serial upload](P65_SERIAL_UPLOAD.md). The optional `$FF`-padded export
is for a flash programmer, not the SD or XMODEM loaders.
