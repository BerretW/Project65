"""XMAP, XRUN ownership checks and the EXRTEST/HWTEST acceptance programs, on
32, 8 and 0 banks. Loading, failures and capacity are in test_resident.py.

Needs the EXRAM build and its map. Every check covers both the allocator table
and the bytes in the banks. --examples also runs the EXRTEST.P65 acceptance app.
"""

import argparse
from pathlib import Path
import re
import tempfile

from test_exram_bank import APP, KERNEL, RAMDISK, Machine
from test_p65 import frame, send_image, start
from p65_format import BANK_SIZE, HEADER_SIZE, build_image

BASIC, P65 = 0x03, 0x02
MOD = 0x08                      # owner of slot 1; slot n is MOD + n - 1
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
        for name in ("_ex_bank", "mod_state"):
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
        """An image loaded into an empty card occupies banks 0 upwards."""
        for number in range(0, len(data), BANK_SIZE):
            part = data[number:number + BANK_SIZE]
            assert self.bank(number // BANK_SIZE, len(part)) == part, number // BANK_SIZE

    def command(self, line, expected=b"EXRAM OK"):
        result = self.finish(self.send(line + "\r"))
        assert expected in result, (line, result)

    def serial(self, data):
        send_image(self.studio, data)
        self.studio.output(200000)

    def serial_rejected(self, data, message=b"?EXRAM"):
        start(self.studio)
        result = self.finish(self.send(frame(1, data[:128])))
        assert result.startswith(b"\x18\x18") and message in result, (message, result)

    def sd(self, data):
        result = self.finish(self.send(f"XLOAD {FILES[data]}\r", 2000000))
        assert b"EXRAM OK" in result, result


SMALL = image("SMALL", 1, ord("s"))
THREE = image("THREE", 3, ord("t"))
FULL = image("FULL", 32, ord("F"), last=BANK_SIZE)


def xmap(machine, owners):
    """XMAP reports the table exactly and changes no state or probed EXRAM byte."""
    banks = machine.banks

    def state():
        return (machine.table(), machine.peek(machine.mod_state, 8), machine.peek(machine._ex_bank),
                machine.studio.command("status").get("exram_bank"),
                [machine.bank(i) for i in (0, banks - 1) if banks])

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
    last = machine.banks - 1
    xmap(machine, table_of())
    others = ((KERNEL, (2,)), (BASIC, (4,)), (RAMDISK, (last - 1,)), (APP, (last,)))
    sentinels = {}
    for owner, banks in others:
        sentinels |= machine.own(owner, *banks)
    for load in (machine.serial, machine.sd):
        machine.command("XBANK 5")
        xmap(machine, table_of(*others))
        load(THREE)                                     # banks around the others
        xmap(machine, table_of((MOD, (0, 1, 3)), *others))
        load(SMALL)
        xmap(machine, table_of((MOD, (0, 1, 3)), (MOD + 1, (5,)), *others))
        machine.command("XDEL 1")
        xmap(machine, table_of((MOD + 1, (5,)), *others))
        machine.command("XDEL ALL")
        xmap(machine, table_of(*others))

    while machine.alloc(APP) is not None:
        pass
    full = machine.table()
    assert 0 not in full[:machine.banks]
    xmap(machine, full)
    result = machine.send("XTEST\r", 1000000)
    assert b"?EXRAM IN USE" in result and b"ERASE" not in result, result
    xmap(machine, full)
    machine.intact(sentinels)
    for bank, owner in enumerate(full[:machine.banks]):
        assert machine.free(bank, owner)

    if machine.banks == 32:
        machine.sd(FULL)
        xmap(machine, table_of((MOD, range(32))))
        machine.command("XDEL ALL")
    else:
        machine.serial_rejected(FULL, b"?NOT ENOUGH BANKS")
    xmap(machine, table_of())


def test_run_ownership(machine):
    """XRUN removes a module that lost a bank and frees only its own banks."""
    def refuse(*groups):
        result = machine.finish(machine.send("XRUN 1\r"))
        assert result == b"XRUN 1\r\n?EXRAM/P65 ERROR\r\n> ", result
        assert machine.peek(machine.mod_state, 8) == [0] * 8
        assert machine.table() == table_of(*groups), machine.table()

    others = ((KERNEL, (20,)), (APP, (31,)))
    sentinels = machine.own(KERNEL, 20) | machine.own(APP, 31)
    for position in range(3):
        for owner in (0, APP, KERNEL, RAMDISK):
            machine.sd(THREE)
            machine.poke(machine.table_address + position, owner)
            contents = {position: machine.fill(position)} if owner else {}
            taken = ((owner, (position,)),) if owner else ()
            # XMAP only reports the mismatch; XRUN acts on it.
            xmap(machine, table_of((MOD, set(range(3)) - {position}), *taken, *others))
            refuse(*taken, *others)
            machine.intact(contents | sentinels)
            if owner:
                assert machine.free(position, owner)

    # Foreground scratch banks do not count as the module's.
    machine.serial(THREE)
    assert machine.claim(10, P65)
    assert b"tEXRAM OK" in machine.finish(machine.send("XRUN 1\r"))
    assert machine.table() == table_of((MOD, range(3)), *others)
    assert machine.claim(10, P65)
    assert b"?EXRAM IN USE" in machine.send("XTEST\r", 1000000)
    machine.command("XDEL ALL")
    assert machine.table() == table_of(*others)


def import_sd(machine, images):
    FILES.clear()
    with tempfile.TemporaryDirectory() as work:
        for number, data in enumerate(images):
            FILES[data] = f"T{number}.P65"
            path = Path(work) / FILES[data]
            path.write_bytes(data)
            machine.studio.command(f"sd-import-p65 /{FILES[data]} {path}")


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
        machine.serial(SMALL)                   # EXRTEST is relocated away from bank 0
        machine.serial(data)
        modules = ((MOD, (0,)), (MOD + 1, (3,)))

        def prompt():
            result = wait_for(machine, machine.send("XRUN\r"), b"(Y/N) ")
            assert f"Detected banks: ${banks:02X}".encode() in result, result
            return result

        def unchanged(*extra):
            expected = table_of(*modules, *others, *extra)
            assert machine.table() == expected, machine.table()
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
        machine.serial(SMALL)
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
            assert machine.table() == table_of((MOD, (0,)), (MOD + 1, (2,)),
                                               (RAMDISK, (banks - 2,)), *others), machine.table()
            machine.intact(sentinels)
    finally:
        machine.studio.close()


def test_without_card(cli, rom, map_path):
    machine = Lifecycle(cli, rom, map_path, exram=False)
    try:
        xmap(machine, table_of())
        machine.command("XDEL ALL")
        xmap(machine, table_of())
    finally:
        machine.studio.close()


def test(cli, rom, map_path, examples=None, hwtest=False):
    for banks in (32, 8):
        machine = Lifecycle(cli, rom, map_path, banks=banks, sd=True)
        try:
            import_sd(machine, (SMALL, THREE, FULL))
            test_xmap(machine)
            if banks == 32:
                test_run_ownership(machine)
        finally:
            machine.studio.close()
    test_without_card(cli, rom, map_path)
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
    print("P65 XMAP, ownership and acceptance checks passed.")
