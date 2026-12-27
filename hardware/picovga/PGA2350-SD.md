# PGA2350 SD programming guide (API `$A5` and `$A6`)

SPI0 uses GP34 SCK, GP35 MOSI, GP32 MISO and GP33 software CS. Use **3.3 V only** and an external CS pull-up. No card-detect or write-protect input. Boot does not probe. Removal/replacement cannot be detected reliably until the next probe or failed I/O: **unmount or release before swapping cards**. The firmware can remove files but cannot format, rename, or create or remove directories. Never use RAW writes on a card with valuable data.

## Mailbox

Check `PEEK(BA+15)` is 165 (A5) or 166 (A6). Write the bytes `27,10,op,N,payload...` consecutively to `BA+0` (default BA=49392). `N` counts only payload bytes, not framing; integers are unsigned, little-endian. Max valid N=130. Payload bytes including 27 are literal. A partial frame does nothing; do not interleave producers. Abort an incomplete stream with the external reset, not a magic data byte.

Select a response with `POKE BA+14,bank`, then read `PEEK(BA+14)`. Repeated reads never advance a cursor.

| Bank | Value |
|---|---|
| 4 | Bits 0–1 phase: 0 IDLE, 1 BUSY, 2 DONE, 3 ERROR. Bits 2–3 owner: 0 NONE, 1 RAW, 2 FILE. Bit 7 sticky rejected packet/control since last ACK; other bits zero. |
| 5 | Service error below; zero while idle, busy, or done. |
| 6 | Selected result byte or selected metadata. Initially byte 0 of result (zero if empty). |

Submit an operation **only in IDLE**. Poll for DONE/ERROR; do not just wait for BUSY to disappear after issuing the packet. While BUSY, all packets are ignored (bit 7 set). While terminal, the original result and diagnosis are held until ACK; attempts to start other work are rejected, not queued. The following terminal controls are synchronous and do not require a BUSY wait. Invalid controls set bit 7 and leave the cursor/data unchanged. ACK also clears bit 7.

| Op (decimal) | Payload | Effect |
|---|---|---|
| 0 ACK | empty | Discard result, return IDLE; owner/staging unchanged. |
| 1 CURSOR | offset:u16 | Select `result[offset]`, only if offset < result length. |
| 2 NEXT | empty | Advance one result byte; no wrap/end sentinel. |
| 3 META | index:u8 | Select metadata, without moving cursor. 0,1 = result byte length low/high; 2,3 = actual transferred byte count low/high; 4 = flags (bit 0 file EOF, bit 1 directory end); 5 = original `FRESULT`; 6 = SD transport diagnosis. No other indices. |

The service error codes (bank 5) are 0 OK, 1 malformed/unknown packet, 2 wrong owner, 3 range, 4 missing/incomplete upload, 5 invalid path, 6 missing/conflicting/wrong-access handle, 7 I/O/media invalidated, 8 FatFs error, 9 unsupported mounted filesystem, 10 no space (zero bytes written), 11 short write (volume filled after some bytes), 12 REMOVE target is a directory. Inspect actual count, EOF flags and both diagnoses independently. In particular FatFs `FR_OK` + short count is **not success**. `FR_EXIST` (8) on CREATE means no replacement took place. FAT12 is explicitly rejected (9); exFAT/unrecognized formats ordinarily give `FR_NO_FILESYSTEM` (13) under error 8. A full root directory, for example, can instead yield `FR_DENIED` (7) from CREATE. Zero result length by itself is not an error or EOF.

SD codes: 0 OK; 1 not ready, 2 range, 3 timeout, 4 protocol, 5 unsupported, 6 rejected data, 7 cancelled, 8 bad argument. A bus reset suppresses the cancelled operation's entire reply. There is no asynchronous media-presence bit: a successful PROBE/CLAIM/MOUNT reports the capacity observed at that instant, not continuous card presence.

## Ordering fence (required by Project65)

Writes to `$C0F0`, `$C0FE` and `$C0FF` pass through a FIFO and reads of `$C0FE`
come from a cache, so a read just after a write can return the previous value.
Firmware API `$A6` with the fence (picovga branch `fix/sd-response-synchronization`)
closes this race:

1. After the writes, write `$F0` to `$C0FF`; alternate `$F0` and `$F1` on the
   following fences.
2. Read `$C0FF` until it returns the token just written, with a bounded timeout.
   All earlier writes are then processed and the response cache is current.
3. Write `$F2` to leave fence mode and wait until `$C0FF` reads `$A6` again.

The fence does not wait for SD I/O: poll bank 4 for DONE/ERROR, each time behind
a fence. Firmware without it never echoes the token. Values below 16 written to
`$C0FF` still select a text palette. Never repeat a packet whose fence failed; a
write may already have reached the card.

AppartusOS fences inside `appartus_sd.asm` only, so `$C0FF` reads the API ID
everywhere else. SD access fails closed (`?SD ERROR`) with older firmware, and
boot sends `$F2` in case a reset left the card in fence mode. Code which uses
`OS_SD_COMMAND` or the registers directly must fence on its own.

## Operations

All unlisted payloads are empty; op numbers below are decimal. Operations not described as producing result bytes have length zero.

| Op | Payload | Operation / result |
|---|---|---|
| 16 PROBE | — | NONE only. Initialize/probe, leave NONE. Result = sector count:u32. |
| 17 CLAIM_RAW | — | NONE only. Fresh probe, take RAW. Same result. |
| 18 RELEASE_RAW | — | RAW only. Sync then release, discard staging/geometry. |
| 19 RAW_READ | LBA:u32 | RAW only. Read one sector; result length and count 512. |
| 20 RAW_WRITE | LBA:u32 | RAW only. Write one fully uploaded sector; count 512 on success. |
| 24 BEGIN | — | RAW or FILE. Start a fresh upload: all bytes initially missing. |
| 25 UPLOAD | offset:u16, bytes[1..128] | Copy into current 512-byte upload; `offset + length <= 512`. Overlap allowed. |
| 32 MOUNT | — | NONE only. Fresh probe + mount FAT16/32, take FILE. Result = sector count:u32. |
| 33 UNMOUNT | — | FILE only. Sync/close file if open, close iterator if open, sync card, then discard cache and release. |
| 34 OPEN_READ | path | Open existing file read-only, starting at 0. |
| 35 CREATE | path | Create **new** writable file, fail if already exists. |
| 36 APPEND | path | Open for append, create if absent. Does not truncate. |
| 37 READ | length:u16 | Read 1..512. Result = actual bytes; count = transferred. EOF flag set whenever successful read ends at EOF, including a zero-byte final read. |
| 38 WRITE | length:u16 | Write first 1..512 bytes of current upload; each requested byte must have been supplied since BEGIN. Count = actual bytes. |
| 39 SEEK | offset:u32 | Absolute byte offset, not beyond file size. Append handle may only seek to its end. |
| 40 SYNC | — | Flush open file and synchronize physical device. |
| 41 CLOSE | — | Sync and close open file. |
| 42 STAT | path | Existing named entry → entry record. |
| 43 DIR_OPEN | path | Open iterator on existing directory (`/` permitted). |
| 44 DIR_NEXT | — | Next entry record; directory-end flag and no bytes at end. |
| 45 DIR_END | — | Close iterator. |
| 46 REMOVE | path | Irreversibly remove an existing file; an open file or directory iterator is rejected. Directories and `/` cannot be removed. |

Ops 34–46 require FILE. REMOVE was added during A5 development: older firmware can report the same API ID `165` without supporting it. It returns an error for nonexistent or read-only files; check the FatFs detail. Removal or replacement is not transactional, and failure or power loss can leave data deleted or partially written. Back up the card. One file and one directory iterator can coexist. No implicit switch of owners: in particular RAW_READ is prohibited during FILE. Paths are **1..96 ASCII bytes** including the leading `/`, no NUL terminator; slash-separated 8.3 components, 1..8 base characters, optional dot and 1..3 extension characters. Allowed: letters (either case, FAT case-insensitive), digits, and ``_-$~!#%&'()@^`{}``. No empty components, trailing slash (except root), spaces, drive letters, `.` or `..`. No silent truncation. Record format: byte 0 FAT attributes (directory bit `0x10`), bytes 1..4 size:u32, remaining 1..12 bytes 8.3 name without NUL. Names of existing third-party files returned in the directory are OEM CP437.

**Staging is not a write cache.** READ/RAW_READ, successful open/close, STAT, DIR_NEXT and an attempted REMOVE of an existing file reuse/invalidate staging. A write attempt handed to the device/filesystem consumes the upload even on failure/short transfer. Reissue BEGIN and upload the exact bytes for each new write. Range and completeness rejection do not modify staging. An uploaded byte is never implicitly valid from a previous read/write. Do not create another writer or mount on another host while the firmware owns the card.

**Recovery:** I/O failure discards handles, ownership and staging, preserving the failed command's diagnosis (and actual file transfer count). A failed sync never hands control to RAW. ACK and perform a fresh probe/claim/mount. A reset immediately returns the host side to IDLE/NONE, invalidates the generation, and defers worker cleanup without flushing stale file data. A new command may be submitted while teardown finishes. Neither reset, unplug, nor power failure is a transactional rollback. An unconfirmed write **may already have reached the card**. Never automatically replay it. For durable handoff wait for successful sync/close/unmount or release; use a separate backup.

## Build and verification

Include `storage/storage.cmake` **after** declaring `pet_vga`, only for PGA2350. Also link `hardware/sd_spi.c`, `hardware_spi` and the Pico SDK. The include checks normalized SHA-256 of SDK 2.3.1 TinyUSB `lib/fatfs/source/{ff.c,ff.h,diskio.h}` (FatFs R0.15 patch1) and stages them unmodified beside our private `ffconf.h`. No USB disk driver, network fetch or SDK edits. Original ChaN copyright, redistribution condition and disclaimer remain in the SDK sources and staged copies. Single volume, fixed 512-byte sectors, CP437 short names, tiny shared FatFs window, no heap/LFN/exFAT/mkfs/RTC; fixed timestamp 2022-01-01 00:00. Cold code placement is controlled by the PGA linker configuration, not by the host tests.

`storage_init()` before enabling the bus; `storage_command(op,payload,n)` from the single core-0 bus producer; `storage_response(bank)` in the same core's bus/cache service; `storage_poll()` repeatedly in core-0 background; `storage_reset()` IRQ-safe; `storage_cancelled()` used by the worker transport. Do not call the worker concurrently. The worker only masks IRQs to swap a mailbox slot or publish generation-checked status, never during SPI/FatFs. Refresh the selected hardware response cache after worker completion as well as IRQ-side controls. No promise of measured board throughput.

Run the isolated host suite from the repository root, e.g.:

```powershell
cmake -S VGA-2350\tests\storage -B build-storage-host -DPICO_SDK_PATH=C:\pico-sdk-2.3.1
cmake --build build-storage-host --config Release
ctest --test-dir build-storage-host -C Release --output-on-failure
```

The Python/ctypes suite drives the compiled C mailbox, diskio and real FatFs against sparse memory images; an independent FAT-chain reader checks the persisted file contents. It does not simulate SPI electrical behavior, PIO timing, or power-loss atomicity. `examples/pga2350-sd.bas` probes, reads LBA 0 without writing, lists the root directory in pages of 15 and offers to create `/PGADEMO.TXT` with 12 `A` characters. If it exists, the user can explicitly confirm deletion or replacement; replacement deletes then creates and is not atomic. After writing, the example syncs, closes, remounts and compares. The user confirmed the firmware works on the PGA2350 prototype; the detailed scope of hardware checks for deletion and replacement was not recorded.
