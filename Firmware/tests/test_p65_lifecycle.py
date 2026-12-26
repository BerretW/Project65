"""P65 application lifecycle: bank reservations, replacement, failures, XDEL,
XMAP and XRUN ownership checks, on 32, 8 and 0 banks.

Needs the EXRAM build and its map. Every check covers both the allocator table
and the bytes in the banks. --examples also runs the EXRTEST.P65 acceptance app.
"""

import argparse
from pathlib import Path
import re
import tempfile

from test_exram_bank import APP, KERNEL, P65, RAMDISK, SHELL, Machine
from test_p65 import frame, send_image, start
from p65_format import BANK_SIZE, HEADER_SIZE, build_image

BASIC = 0x03
COPY, READ = 0xFF96, 0xFF81
FILES = {}


def image(name, banks, tag, last=200, **options):
    """An application printing tag; every bank after the first has its own fill."""
    bank0 = bytes(HEADER_SIZE) + options.pop("code", bytes((0xA9, tag, 0x20, 0x09, 0xFF, 0x60)))
    data = [bank0]
    if banks > 1:
        data = [bank0.ljust(BANK_SIZE, bytes((tag,)))]
        data += [bytes((tag ^ i,)) * BANK_SIZE for i in range(1, banks - 1)]
        data.append(bytes((tag ^ (banks - 1),)) * last)
    return build_image(data, name, 0, 0x8040, **options)


def table_of(*groups):
    """Expected owner table from (owner, banks) pairs."""
    expected = [0] * 32
    for owner, banks in groups:
        for bank in banks:
            expected[bank] = owner
    return expected


class Lifecycle(Machine):
    def __init__(self, cli, rom, map_path, **options):
        super().__init__(cli, rom, map_path, **options)
        text = map_path.read_text(encoding="utf-8")
        for name in ("_ex_bank", "p65_valid", "p65_header"):
            setattr(self, name, int(re.search(rf"\b{name}\s+([0-9A-F]{{6}})", text)[1], 16))

    def send(self, data, steps=200000):
        return self.studio.send(data, steps)

    def finish(self, result=b""):
        for _ in range(200):
            if result.endswith(b"> "):
                return result
            result += self.studio.output(2000000)
        raise AssertionError(result[-200:])

    def peek(self, address, count=1):
        return self.studio.command(f"read {address:x} {count}")["bytes"]

    def poke(self, address, *values):
        self.studio.command(f"write {address:x} {bytes(values).hex()}")

    def bank(self, bank, count=256):
        data = b""
        while len(data) < count:
            chunk = min(4096, count - len(data))
            data += bytes.fromhex(self.studio.command(
                f"read-bank {bank} {0x8000 + len(data):x} {chunk}")["hex"])
        return data

    def fill(self, bank):
        """Put a sentinel pattern into the first page of a bank."""
        shadow = self._ex_bank
        # A bank is selected by writing to $C080+bank.
        self.go(bytes((0xA2, bank, 0x9D, 0x80, 0xC0, 0xA2, 0, 0x8A, 0x49, bank ^ 0x5A,
                       0x9D, 0, 0x80, 0xE8, 0xD0, 0xF7, 0xAE, shadow & 255, shadow >> 8,
                       0x9D, 0x80, 0xC0, 0x60)))
        sentinel = bytes(i ^ bank ^ 0x5A for i in range(256))
        assert self.bank(bank) == sentinel, bank
        return sentinel

    def own(self, owner, *banks):
        """Claim banks for another owner and return their sentinel contents."""
        contents = {}
        for bank in banks:
            assert self.claim(bank, owner), (bank, owner)
            contents[bank] = self.fill(bank)
        return contents

    def intact(self, contents):
        for bank, data in contents.items():
            assert self.bank(bank, len(data)) == data, bank

    def check_banks(self, data):
        for number in range(0, len(data), BANK_SIZE):
            part = data[number:number + BANK_SIZE]
            assert self.bank(number // BANK_SIZE, len(part)) == part, number // BANK_SIZE

    def loaded(self, data, *others):
        """The application is valid, intact, listed and owns exactly its banks."""
        banks = data[7]
        name = data[0x18:0x38].rstrip(b"\0")
        assert self.peek(self.p65_valid) == [1]
        assert self.table() == table_of((P65, range(banks)), *others), self.table()
        assert b" " + name + b" " in self.send("XINFO\r"), name
        self.check_banks(data)
        tag = data[HEADER_SIZE + 1:HEADER_SIZE + 2]
        assert tag + b"EXRAM OK" in self.send("XRUN\r"), name

    def unloaded(self, *others):
        assert self.peek(self.p65_valid) == [0]
        assert self.table() == table_of(*others), self.table()
        assert f"/{self.banks:02X} NO P65\r\n".encode() in self.send("XINFO\r")
        assert b"?EXRAM" in self.send("XRUN\r")

    def command(self, line, expected=b"EXRAM OK"):
        result = self.send(line + "\r")
        assert expected in result, (line, result)

    def serial(self, data):
        send_image(self.studio, data)
        self.studio.output(200000)

    def serial_partial(self, data, blocks):
        start(self.studio)
        for i in range(blocks):
            assert self.send(frame((i + 1) & 255, data[i * 128:(i + 1) * 128])) == b"\x06", i

    def serial_rejected(self, data):
        start(self.studio)
        result = self.finish(self.send(frame(1, data[:128])))
        assert result.startswith(b"\x18\x18") and b"?EXRAM" in result, result

    def sd(self, data):
        result = self.finish(self.send(f"XLOAD {FILES[data]}\r", 2000000))
        assert b"EXRAM OK" in result, result

    def sd_rejected(self, data):
        result = self.finish(self.send(f"XLOAD {FILES[data]}\r", 2000000))
        assert b"?EXRAM" in result, result


SMALL = image("SMALL", 1, ord("s"))
THREE = image("THREE", 3, ord("t"))
FIVE = image("FIVE", 5, ord("f"))
FULL = image("FULL", 32, ord("F"), last=BANK_SIZE)
AUDIO = image("AUDIO", 1, ord("a"), required_hardware=0x04)
LEAVE = image("LEAVE", 2, ord("l"), code=bytes((0x4C, SHELL & 255, SHELL >> 8)))


def test_load_and_replace(machine, load):
    """Smaller and larger replacements, XDEL, reuse and unrelated banks."""
    others = ((KERNEL, (30,)), (APP, (31,)))
    sentinels = machine.own(KERNEL, 30) | machine.own(APP, 31)

    load(THREE)
    machine.loaded(THREE, *others)
    # Banks the program claimed for itself with owner $02 leave with it.
    assert machine.claim(10, P65)
    load(SMALL)
    machine.loaded(SMALL, *others)
    assert machine.bank(1, BANK_SIZE) == THREE[BANK_SIZE:2 * BANK_SIZE]   # not zeroed
    assert machine.count() == 32 - 3
    load(FIVE)
    machine.loaded(FIVE, *others)
    load(FIVE)                          # its own banks are no conflict
    machine.loaded(FIVE, *others)

    machine.command("XBANK 29")
    machine.command("XDEL")
    assert machine.studio.command("status")["exram_bank"] == 0
    assert machine.peek(machine._ex_bank) == [0]
    machine.unloaded(*others)
    machine.check_banks(FIVE)
    for _ in range(2):
        machine.command("XDEL")
        machine.unloaded(*others)
    machine.intact(sentinels)

    # Released banks are available again to the allocator and to the loader.
    assert machine.alloc(APP) == 29
    assert machine.claim(0, APP) and machine.free(0, APP) and machine.free(29, APP)
    load(THREE)
    machine.loaded(THREE, *others)
    machine.intact(sentinels)
    machine.command("XDEL")
    assert machine.free(30, KERNEL) and machine.free(31, APP)
    assert machine.table() == [0] * 32


def test_conflicts(machine):
    """Any foreign bank inside the required range rejects the load untouched."""
    for owner in (KERNEL, BASIC, RAMDISK, APP):
        for position in range(3):
            if position:
                machine.serial(SMALL)
            sentinel = machine.own(owner, position)
            machine.serial_rejected(THREE)
            machine.sd_rejected(THREE)
            machine.intact(sentinel)
            if position:
                machine.loaded(SMALL, (owner, (position,)))
                machine.command("XDEL")
            else:
                machine.unloaded((owner, (0,)))
                assert machine.bank(0) == sentinel[0]
            assert machine.free(position, owner)


def test_full_image(machine):
    for load in (machine.serial, machine.sd):
        load(SMALL)
        sentinel = machine.own(RAMDISK, 31)
        machine.serial_rejected(FULL)
        machine.sd_rejected(FULL)
        machine.loaded(SMALL, (RAMDISK, (31,)))
        machine.intact(sentinel)
        assert machine.free(31, RAMDISK)
        load(FULL)
        machine.loaded(FULL)
        assert machine.count() == 0 and machine.alloc(APP) is None
        machine.command("XDEL")
        machine.unloaded()
        machine.check_banks(FULL)
        assert machine.alloc(APP) == 31 and machine.free(31, APP)


def test_untouched_failures(machine):
    """Everything that fails before the first write keeps the old program."""
    sentinel = machine.own(RAMDISK, 20)
    others = ((RAMDISK, (20,)),)
    machine.serial(THREE)

    machine.serial_rejected(AUDIO)
    machine.sd_rejected(AUDIO)
    machine.serial_rejected(b"!" + FIVE[1:])
    result = machine.finish(machine.send("XLOAD NOFILE.P65\r", 2000000))
    assert b"?EXRAM" in result, result
    for answer in (b"\x18\x18", b"\x04"):
        start(machine.studio)
        assert b"?EXRAM" in machine.finish(machine.send(answer))
    start(machine.studio)                           # sender never starts
    assert b"?EXRAM" in machine.finish()
    start(machine.studio)                           # first block stays corrupt
    damaged = frame(1, FIVE[:128])
    damaged = damaged[:-1] + bytes((damaged[-1] ^ 1,))
    for _ in range(9):
        assert machine.send(damaged) == b"\x15"
    assert b"?EXRAM" in machine.finish(machine.send(damaged))

    machine.loaded(THREE, *others)
    machine.intact(sentinel)
    machine.command("XDEL")
    assert machine.free(20, RAMDISK)


def test_interrupted_serial(machine):
    sentinel = machine.own(KERNEL, 20)
    others = ((KERNEL, (20,)),)

    def cancel():
        return machine.send(b"\x18\x18")

    def silence():
        return machine.studio.output(2000000)

    def corrupt():
        damaged = frame(3, FIVE[256:384])
        damaged = damaged[:-1] + bytes((damaged[-1] ^ 1,))
        for _ in range(9):
            assert machine.send(damaged) == b"\x15"
        return machine.send(damaged)

    def truncated():
        return machine.send(b"\x04")

    for failure in (cancel, silence, corrupt, truncated):
        machine.serial(THREE)
        machine.serial_partial(FIVE, 2)
        assert machine.table() == table_of((P65, range(5)), *others)
        result = machine.finish(failure())
        assert b"?EXRAM" in result and b"\x18\x18" in result, result
        machine.unloaded(*others)
        machine.intact(sentinel)

    # Complete transfer with a wrong checksum, deep in the last bank.
    machine.serial(SMALL)
    bad = THREE[:-1] + bytes((THREE[-1] ^ 1,))
    machine.serial_partial(bad, (len(bad) + 127) // 128)
    result = machine.finish(machine.send(b"\x04"))
    assert result.startswith(b"\x18\x18") and b"?EXRAM" in result, result
    machine.unloaded(*others)
    assert machine.bank(2, 200) == bad[2 * BANK_SIZE:]
    machine.intact(sentinel)
    machine.serial(THREE)                           # the released banks work again
    machine.loaded(THREE, *others)
    machine.command("XDEL")
    assert machine.free(20, KERNEL)


def test_interrupted_sd(machine):
    """Damage the loader's expected CRC or length while it is still reading."""
    sentinel = machine.own(KERNEL, 20)
    others = ((KERNEL, (20,)),)
    checksum = machine.p65_header + 64 + 16
    remaining = machine.p65_header + 128

    def bad_checksum():
        machine.poke(checksum, machine.peek(checksum)[0] ^ 1)

    def short_file():
        machine.poke(remaining + 1, (machine.peek(remaining + 1)[0] + 1) & 255)

    def long_file():
        machine.poke(remaining, 1, 0, 0)

    for damage in (bad_checksum, short_file, long_file):
        machine.sd(SMALL)
        result = machine.send(f"XLOAD {FILES[FIVE]}\r", 20000)
        for _ in range(1000):
            if machine.table()[4] == P65 and machine.bank(1, 1) == FIVE[BANK_SIZE:BANK_SIZE + 1]:
                break
            result += machine.studio.output(20000)
        assert not result.endswith(b"> "), result
        damage()
        result = machine.finish(result)
        assert b"?EXRAM" in result, (damage.__name__, result)
        machine.unloaded(*others)
        machine.intact(sentinel)
    machine.sd(FIVE)
    machine.loaded(FIVE, *others)
    machine.command("XDEL")
    assert machine.free(20, KERNEL)


def test_shell_lifecycle(machine):
    """Soft RESET, OS_SHELL, stale images, XDEL corner cases and XTEST."""
    others = ((KERNEL, (20,)), (RAMDISK, (21,)))
    sentinels = machine.own(KERNEL, 20) | machine.own(RAMDISK, 21)

    def soft_reset():
        assert b"AppartusOS" in machine.finish(machine.send("RESET\r", 1000000))

    def os_shell():
        machine.go(bytes((0x4C, SHELL & 255, SHELL >> 8)), 1000000)

    for leave in (soft_reset, os_shell):
        machine.serial(THREE)
        leave()
        machine.unloaded(*others)
        machine.check_banks(THREE)
        machine.intact(sentinels)

    machine.serial(LEAVE)                   # a program returning through OS_SHELL
    assert b"AppartusOS" in machine.finish(machine.send("XRUN\r", 1000000))
    machine.unloaded(*others)

    machine.serial(THREE)
    result = machine.send("XTEST\r", 1000000)
    assert b"?EXRAM IN USE" in result and b"ERASE" not in result, result
    machine.loaded(THREE, *others)

    # An image replaced behind the kernel's back is dropped with its banks.
    with tempfile.TemporaryDirectory() as work:
        path = Path(work) / "other.p65"
        path.write_bytes(SMALL)
        machine.studio.command(f"load-p65 {path}")
    assert b"?EXRAM" in machine.send("XRUN\r")
    machine.unloaded(*others)
    machine.intact(sentinels)

    # XDEL and XTEST rely on the table alone while the card does not answer.
    machine.serial(THREE)
    machine.force_count(0)
    machine.command("XDEL")
    assert machine.table() == table_of(*others)
    machine.force_count(0)
    machine.command("XTEST", b"?EXRAM IN USE")
    machine.unloaded(*others)
    machine.intact(sentinels)

    assert machine.free(20, KERNEL) and machine.free(21, RAMDISK)
    assert machine.claim(7, P65)            # orphan without any application
    machine.command("XTEST", b"?EXRAM IN USE")
    machine.command("XDEL")
    machine.unloaded()
    machine.command("XTEST", b"ERASE ALL EXRAM? Y/N")
    assert b"Cancel." in machine.send("N")


def xmap(machine, owners):
    """XMAP reports the table exactly and changes no state or probed EXRAM byte."""
    banks = machine.banks

    def state():
        return (machine.table(), machine.peek(machine.p65_valid), machine.peek(machine._ex_bank),
                machine.studio.command("status").get("exram_bank"),
                [machine.bank(i) for i in (0, 8, 29) if banks])

    before = state()
    used = banks - owners[:banks].count(0)
    lines = ["XMAP", f"EXRAM: {banks * 16} KiB",
             f"BANK: {before[2][0]:02X} FREE: {banks - used:02X} USED: {used:02X}"]
    lines += [" ".join(f"{i:02X}:{owners[i]:02X}" for i in range(row, row + 4))
              for row in range(0, banks, 4)]
    result = machine.finish(machine.send("XMAP\r"))
    assert result == "".join(f"{line}\r\n" for line in lines).encode() + b"> ", result
    assert state() == before


def test_xmap(machine):
    """Counts and owners through loads, XDEL, several owners and a full card."""
    xmap(machine, table_of())
    others = ((KERNEL, (4,)), (BASIC, (5,)), (RAMDISK, (16,)), (0xFF, (30,)), (APP, (31,)))
    sentinels = {}
    for owner, banks in others:
        sentinels |= machine.own(owner, *banks)
    for load in (machine.serial, machine.sd):
        for _ in range(2):
            machine.command("XBANK 29")
            xmap(machine, table_of(*others))
        load(THREE)
        xmap(machine, table_of((P65, range(3)), *others))
        machine.command("XBANK 29")
        xmap(machine, table_of((P65, range(3)), *others))
        machine.loaded(THREE, *others)
        machine.command("XDEL")
        xmap(machine, table_of(*others))

    while machine.alloc(APP) is not None:
        pass
    full = machine.table()
    assert 0 not in full
    xmap(machine, full)
    result = machine.send("XTEST\r", 1000000)
    assert b"?EXRAM IN USE" in result and b"ERASE" not in result, result
    xmap(machine, full)
    machine.intact(sentinels)
    for bank, owner in enumerate(full):
        assert machine.free(bank, owner)

    machine.sd(FULL)
    xmap(machine, table_of((P65, range(32))))
    machine.command("XDEL")
    xmap(machine, table_of())


def test_run_ownership(machine):
    """XRUN refuses a program that lost a bank and frees only P65 banks."""
    def refuse(*groups):
        result = machine.send("XRUN\r")
        assert result == b"XRUN\r\n?EXRAM/P65 ERROR\r\n> ", result
        machine.unloaded(*groups)

    others = ((KERNEL, (20,)), (APP, (31,)))
    sentinels = machine.own(KERNEL, 20) | machine.own(APP, 31)
    cases = [(position, owner) for position in range(3) for owner in (None, APP)]
    cases += [(1, owner) for owner in (KERNEL, BASIC, RAMDISK)]
    for position, owner in cases:
        machine.sd(THREE)
        assert machine.free(position, P65)
        taken, contents = (), {}
        if owner:
            contents = machine.own(owner, position)
            taken = ((owner, (position,)),)
        # XMAP only reports the mismatch; XRUN acts on it.
        xmap(machine, table_of((P65, set(range(3)) - {position}), *taken, *others))
        refuse(*taken, *others)
        machine.intact(contents | sentinels)
        if owner:
            assert machine.free(position, owner)

    # Extra $02 banks of the program itself are no mismatch.
    machine.serial(THREE)
    assert machine.claim(10, P65)
    assert b"tEXRAM OK" in machine.send("XRUN\r")
    machine.command("XDEL")
    assert machine.free(20, KERNEL) and machine.free(31, APP)

    machine.sd(FULL)                        # the last of all 32 banks counts too
    assert machine.free(31, P65)
    sentinel = machine.own(RAMDISK, 31)
    refuse((RAMDISK, (31,)))
    machine.intact(sentinel)
    assert machine.free(31, RAMDISK)


def import_sd(machine, images):
    FILES.clear()
    with tempfile.TemporaryDirectory() as work:
        for number, data in enumerate(images):
            FILES[data] = f"T{number}.P65"
            path = Path(work) / FILES[data]
            path.write_bytes(data)
            machine.studio.command(f"sd-import-p65 /{FILES[data]} {path}")


def test_eight_banks(cli, rom, map_path):
    """A real 128 KiB card: mirrored banks 8-31 are never handed out."""
    nine = image("NINE", 9, ord("n"))
    full = image("MAX128", 8, ord("m"), last=BANK_SIZE)
    machine = Lifecycle(cli, rom, map_path, banks=8, sd=True)
    try:
        import_sd(machine, (SMALL, THREE, nine, full, FULL))
        xmap(machine, table_of())
        sentinel = machine.own(RAMDISK, 7)
        others = (RAMDISK, (7,))
        machine.serial(THREE)
        xmap(machine, table_of((P65, range(3)), others))
        while machine.alloc(APP) is not None:
            pass
        xmap(machine, table_of((P65, range(3)), (APP, range(3, 7)), others))
        assert machine.free(5, APP)
        xmap(machine, table_of((P65, range(3)), (APP, (3, 4, 6)), others))
        machine.command("XDEL")
        xmap(machine, table_of((APP, (3, 4, 6)), others))
        machine.intact(sentinel)
        for bank in (3, 4, 6):
            assert machine.free(bank, APP)
        assert machine.free(7, RAMDISK)

        # Oversized images are refused before the first write.
        for load in (machine.serial_rejected, machine.sd_rejected):
            for data in (nine, FULL):
                load(data)
                machine.unloaded()
        machine.serial(SMALL)
        for load in (machine.serial_rejected, machine.sd_rejected):
            load(nine)
            machine.loaded(SMALL)

        for load in (machine.serial, machine.sd):
            load(full)
            machine.loaded(full)
            assert machine.count() == 0 and machine.alloc(APP) is None
            machine.command("XDEL")
            machine.unloaded()
    finally:
        machine.studio.close()


def wait_for(machine, result, marker):
    for _ in range(100):
        if result.endswith(marker):
            return result
        result += machine.studio.output(2000000)
    raise AssertionError(result[-400:])


def test_acceptance(cli, rom, map_path, directory, banks):
    """EXRTEST.P65 passes, skips what cannot fit and releases its banks on failure."""
    data = (directory / "EXRTEST.P65").read_bytes()
    machine = Lifecycle(cli, rom, map_path, banks=banks)
    try:
        others = ((KERNEL, (1,)), (BASIC, (2,)), (APP, (banks - 2,)), (RAMDISK, (banks - 1,)))
        sentinels = {}
        for owner, owned in others:
            sentinels |= machine.own(owner, *owned)
        machine.serial(data)

        def prompt():
            result = wait_for(machine, machine.send("XRUN\r"), b"(Y/N) ")
            assert f"Detected banks: ${banks:02X}".encode() in result, result
            return result

        def unchanged(*extra):
            assert machine.table() == table_of((P65, (0,)), *others, *extra), machine.table()
            machine.intact(sentinels)

        prompt()
        result = machine.finish(machine.send("n", 2000000))
        assert b"Cancelled, nothing was changed" in result, result
        unchanged()

        def run(skipped):
            prompt()
            result = machine.finish(machine.send("Y", 2000000))
            assert b"ALL EXRAM TESTS PASSED\r\nEXRAM OK" in result, result
            assert b"FAIL" not in result and b"WARNING" not in result, result
            assert result.count(b"SKIP") == skipped, result
            assert result.count(b"PASS: ") == 6 - skipped, result
            unchanged()

        run(0)
        free = [bank for bank, owner in enumerate(machine.table()[:banks]) if not owner]
        for bank in free[1:]:
            assert machine.claim(bank, APP)
        others += ((APP, free[1:]),)
        run(1)                                  # one free bank: no bank-to-bank copy
        assert machine.claim(free[0], APP)
        others = others[:-1] + ((APP, free),)
        run(4)
        for bank in free:
            assert machine.free(bank, APP)
        others = others[:-1]

        # A bank taken over while the test copies into it fails the test.
        prompt()
        machine.send("Y", 1)
        for _ in range(100):
            registers = machine.studio.command(f"run 10000000 {COPY:x}")["registers"]
            if registers["pc"] == COPY:
                break
        assert registers["pc"] == COPY, registers
        stolen = registers["y"]
        machine.poke(machine.table_address + stolen, KERNEL)
        result = machine.finish(machine.studio.output(2000000))
        assert b"FAIL: bank-to-bank copies\r\nWARNING: bank counts changed" in result, result
        assert b"EXRAM TEST FAILED\r\nEXRAM OK" in result, result
        unchanged((KERNEL, (1, stolen)))
    finally:
        machine.studio.close()


def test_hwtest(cli, rom, map_path, directory, banks):
    """HWTEST.P65 writes only free banks and releases them, also after a failure."""
    data = (directory / "HWTEST.P65").read_bytes()
    machine = Lifecycle(cli, rom, map_path, banks=banks)
    try:
        others = ((KERNEL, (1,)), (APP, (banks - 1,)))
        sentinels = machine.own(KERNEL, 1) | machine.own(APP, banks - 1)
        machine.serial(data)
        for fail in (False, True):
            wait_for(machine, machine.send("XRUN\r"), b"input: ")
            machine.send("K\r", 1)
            if fail:        # an EXRAM read in a free bank reports an error
                for _ in range(100000):
                    machine.studio.command("step 1")
                    registers = machine.studio.command(f"run 10000000 {READ:x}")["registers"]
                    if registers["pc"] == READ and registers["x"]:
                        break
                machine.studio.command("set x ff")
            result = machine.finish(machine.studio.output(2000000))
            if fail:
                assert b"FAIL: EXRAM API or readback" in result, result
            else:
                assert b"ALL REQUIRED P65 TESTS PASSED" in result and b"FAIL" not in result, result
            # Its RAMDisk file "HWTEST" now holds the next bank from the top.
            assert machine.table() == table_of((P65, (0,)), (RAMDISK, (banks - 2,)),
                                               *others), machine.table()
            machine.intact(sentinels)
    finally:
        machine.studio.close()


def test_without_card(cli, rom, map_path):
    machine = Lifecycle(cli, rom, map_path, exram=False)
    try:
        for _ in range(2):
            machine.command("XDEL")
            xmap(machine, table_of())
        assert b"00/00 NO P65\r\n" in machine.send("XINFO\r")
        machine.serial_rejected(SMALL)
        assert machine.table() == [0] * 32
    finally:
        machine.studio.close()


def test(cli, rom, map_path, examples=None, hwtest=False):
    machine = Lifecycle(cli, rom, map_path, sd=True)
    try:
        import_sd(machine, (SMALL, THREE, FIVE, FULL, AUDIO))
        test_load_and_replace(machine, machine.serial)
        test_load_and_replace(machine, machine.sd)
        test_conflicts(machine)
        test_full_image(machine)
        test_untouched_failures(machine)
        test_interrupted_serial(machine)
        test_interrupted_sd(machine)
        test_shell_lifecycle(machine)
        test_xmap(machine)
        test_run_ownership(machine)
    finally:
        machine.studio.close()
    test_without_card(cli, rom, map_path)
    test_eight_banks(cli, rom, map_path)
    if examples:
        for banks in (32, 8):
            test_acceptance(cli, rom, map_path, examples, banks)
            if hwtest:
                test_hwtest(cli, rom, map_path, examples, banks)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cli", type=Path, required=True)
    parser.add_argument("--rom", type=Path, required=True)
    parser.add_argument("--map", type=Path, required=True)
    parser.add_argument("--examples", type=Path, help="built examples/p65 output")
    parser.add_argument("--hwtest", action="store_true",
                        help="also run HWTEST.P65 (needs a VFS ROM)")
    args = parser.parse_args()
    test(args.cli.resolve(), args.rom.resolve(), args.map.resolve(),
         args.examples and args.examples.resolve(), args.hwtest)
    print("P65 lifecycle, XDEL, XMAP and ownership checks passed.")
