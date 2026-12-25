"""Exercise a built AppartusOS ROM through the Studio2 machine CLI."""

import argparse
import json
import subprocess
from pathlib import Path


ROOT = Path(__file__).resolve().parents[2]
PROFILE = ROOT / "emulators" / "Studio2" / "boards" / "BigBoard-V11-2-1" / "machine.json"


def test_basic(cli, rom):
    process = subprocess.Popen(
        [str(cli), "--machine-interactive", str(PROFILE), str(rom), "--pico-slot", "15"],
        stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True,
    )

    def read():
        line = process.stdout.readline()
        if not line:
            raise RuntimeError("Studio2 exited unexpectedly")
        result = json.loads(line)
        if not result["ok"]:
            raise RuntimeError(result["error"])
        return result

    def command(name, **fields):
        process.stdin.write(json.dumps({"command": name, **fields}) + "\n")
        process.stdin.flush()
        return read()

    def send(text):
        command("serial.send", bytes=list(text.encode("ascii")))

    def output():
        return bytes(command("serial.read", count=65536)["bytes"]).decode("ascii")

    try:
        read()
        command("cpu.run", steps=500000)
        assert "> " in output()
        send("BASIC\r")
        command("cpu.run", steps=1000000)
        assert "BASIC>" in output()
        send(
            "10 DIM D(130):FOR I=0 TO 3:D(I)=2^I:NEXT I\r"
            "20 PRINT D(0);\",\";D(3);\",\";0b11001110;\",\";0B11001110:END\r"
            "RUN\r"
        )
        command("cpu.run", steps=4000000)
        text = output()
        assert "\r\n1,8,206,206\r\nReady." in text, text
        send("NEW\r10 PRINT 0B11001110\r")
        command("cpu.run", steps=1000000)
        output()
        command("memory.write", address=0x2009, value=ord("b"))
        send("RUN\r")
        command("cpu.run", steps=1000000)
        text = output()
        assert "\r\n206\r\nReady." in text, text
        send("NEW\r10 INPUT A:PRINT A:END\rRUN\r0b11001110\r")
        command("cpu.run", steps=4000000)
        text = output()
        assert "? 0B11001110\r\n206\r\nReady." in text, text
        command("quit")
    finally:
        process.stdin.close()
        process.stdout.close()
        if process.wait(timeout=10) != 0:
            raise RuntimeError("Studio2 failed")


def test_sd_roundtrip_16bit(cli, rom):
    process = subprocess.Popen(
        [str(cli), "--machine-interactive", str(PROFILE), str(rom), "--pico-slot", "15",
         "--pga-sd-volatile"],
        stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True,
    )

    def read():
        line = process.stdout.readline()
        if not line:
            raise RuntimeError("Studio2 exited unexpectedly")
        result = json.loads(line)
        if not result["ok"]:
            raise RuntimeError(result["error"])
        return result

    def command(name, **fields):
        process.stdin.write(json.dumps({"command": name, **fields}) + "\n")
        process.stdin.flush()
        return read()

    def send(text):
        command("serial.send", bytes=list(text.encode("ascii")))

    def output():
        return bytes(command("serial.read", count=65536)["bytes"]).decode("ascii")

    try:
        read()
        command("cpu.run", steps=500000)
        output()
        send("BASIC\r")
        command("cpu.run", steps=1000000)
        assert "BASIC>" in output()
        program = (ROOT / "Firmware" / "tests" / "fixtures" /
                   "pga2350-sd-original.bas").read_text(encoding="ascii")
        send(program.replace("\n", "\r") + "RUN\rY\r")
        command("cpu.run", steps=10000000)
        command("cpu.run", steps=10000000)
        text = output()
        assert "LBA 0 LAST TWO BYTES:85170" in text, text
        assert "SYNC, CLOSE, REMOUNT AND READBACK OK" in text, text
        assert "SYNTAX" not in text, text
        send("RUN\rY\r")
        command("cpu.run", steps=10000000)
        command("cpu.run", steps=10000000)
        text = output()
        assert "OP35 ERROR8" in text and "FATFS8" in text, text
        basic_program = program.replace('"/PGADEMO.TXT"', '"/PROG.BAS"').replace(
            '"PGA2350 TEST"', '"10 PRINT 123:END"')
        send("NEW\r" + basic_program.replace("\n", "\r") + "RUN\rY\r")
        command("cpu.run", steps=10000000)
        command("cpu.run", steps=10000000)
        assert "SYNC, CLOSE, REMOUNT AND READBACK OK" in output()
        send("BYE\rSDDIR\rSDDIR /MISSING\rSDDIR /\rSDRUN /PROG.BAS\rBYE\r")
        command("cpu.run", steps=10000000)
        text = output()
        assert text.count("F PGADEMO.TXT") == 2, text
        assert text.count("F PROG.BAS") == 2, text
        assert "?SD ERROR" in text, text
        assert "\r\n123\r\nReady." in text, text
        command("quit")
    finally:
        process.stdin.close()
        process.stdout.close()
        if process.wait(timeout=10) != 0:
            raise RuntimeError("Studio2 failed")


def test_sd_command_api(cli, rom):
    process = subprocess.Popen(
        [str(cli), "--machine-interactive", str(PROFILE), str(rom), "--pico-slot", "15",
         "--pga-sd-volatile"],
        stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True,
    )

    def command(name, **fields):
        process.stdin.write(json.dumps({"command": name, **fields}) + "\n")
        process.stdin.flush()
        result = json.loads(process.stdout.readline())
        if not result["ok"]:
            raise RuntimeError(result["error"])
        return result

    def send(text):
        command("serial.send", bytes=list(text.encode("ascii")))

    def output():
        return bytes(command("serial.read", count=65536)["bytes"]).decode("ascii")

    # PROBE succeeds, a second PROBE is rejected until ACK, then ACK succeeds.
    # Invalid arguments and an unsupported device operation report errors.
    program = bytes.fromhex(
        "a910 a200 206fff 08 8d0031 68 8d0131 "
        "a910 a200 206fff 08 8d0231 68 8d0331 "
        "a900 a200 206fff 08 8d0431 68 8d0531 "
        "a904 a200 206fff 08 8d0631 68 8d0731 "
        "a910 a283 206fff 08 8d0831 68 8d0931 "
        "a92f a200 206fff 08 8d0a31 68 8d0b31 60"
    )
    try:
        initial = json.loads(process.stdout.readline())
        assert initial["ok"]
        command("cpu.run", steps=500000)
        assert "> " in output()
        for offset, byte in enumerate(program):
            command("memory.write", address=0x3000 + offset, value=byte)
        send(f"SAVE SDTEST 3000 {len(program):04X}\rRUN SDTEST\r")
        command("cpu.run", steps=2000000)
        assert "Done." in output()
        result = command("memory.read", address=0x3100, count=12)["values"]
        assert result[0] == 0 and result[1] & 1 == 0, result
        assert result[2] == 3 and result[3] & 1 == 1, result
        assert result[4] == 0 and result[5] & 1 == 0, result
        assert result[6] == 2 and result[7] & 1 == 1, result
        assert result[8] == 2 and result[9] & 1 == 1, result
        assert result[10] == 5 and result[11] & 1 == 1, result
        command("quit")
    finally:
        process.stdin.close()
        process.stdout.close()
        if process.wait(timeout=10) != 0:
            raise RuntimeError("Studio2 failed")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cli", type=Path, required=True)
    parser.add_argument("--rom", type=Path, required=True)
    args = parser.parse_args()
    test_basic(args.cli, args.rom)
    test_sd_roundtrip_16bit(args.cli, args.rom)
    test_sd_command_api(args.cli, args.rom)
