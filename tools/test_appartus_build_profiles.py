"""Check Windows build profile selection and final firmware artifacts."""
import os
from contextlib import redirect_stdout
from io import StringIO
import sys
from pathlib import Path
import re
import subprocess

from rom_report import print_current

ROOT = Path(__file__).resolve().parents[1]
# EXRAM, VFS, PACK, external BASIC, external shell
PROFILES = {
    "A": ((0, 1, 1, 0, 0), "APPARTUS_OS", "standard"),
    "B": ((1, 0, 0, 0, 0), "APPARTUS_OS_EXRAM_COMPACT", "exram-compact"),
    "C": ((1, 1, 0, 0, 0), "APPARTUS_OS_EXRAM", "exram"),
    "D": ((1, 1, 0, 0, 0), "APPARTUS_OS_EXRAM", "exram"),
    "E": ((1, 1, 1, 1, 0), "APPARTUS_OS_EXRAM_EXTERNAL_BASIC", "external-basic"),
    "F": ((1, 1, 1, 1, 1), "APPARTUS_OS_EXRAM_EXTERNAL_SHELL", "external-shell"),
    "R": ((1, 0, 1, 0, 0), "APPARTUS_OS_EXRAM_RDPACK", "exram-rdpack"),
}
RE = re.compile(r"CONFIG EXRAM=(\d) VFS=(\d) PACK=(\d) EXTERNAL_BASIC=(\d) "
                r"EXTERNAL_SHELL=(\d) CPU_MHZ=(\d)")

def run(*args, env=None, ok=True):
    p = subprocess.run(["cmd.exe", "/d", "/c", "build_appartus.bat", *args],
                       cwd=ROOT, env=env, text=True, capture_output=True, timeout=15)
    assert (p.returncode == 0) == ok, (args, p.returncode, p.stdout, p.stderr)
    return p.stdout

def test():
    # Deliberately stale/contradictory inherited vars: named profiles must win.
    env = dict(os.environ, P65_ENABLE_EXRAM="0", P65_ENABLE_VFS="0",
               P65_ENABLE_PACK="1", P65_EXTERNAL_BASIC="1",
               P65_EXTERNAL_SHELL="1", P65_CPU_MHZ="8", P65_BUILD_PROFILE="F")
    for profile, (flags, name, listing) in PROFILES.items():
        for mhz in (2, 4, 8):
            if profile in ("C", "D") and mhz == 8:
                run(profile, str(mhz), "--config", env=env, ok=False)
                continue
            out = run(profile, str(mhz), "--config", env=env)
            match = RE.search(out)
            assert match and tuple(map(int, match.groups())) == (*flags, mhz), out
            suffix = "" if mhz == 4 else f"_{mhz}MHZ"
            listing_suffix = "" if mhz == 4 else f"-{mhz}mhz"
            assert f'\\{name}{suffix}.bin"' in out, out
            assert f'\\{name.lower()}{suffix.lower()}.map"' in out, out
            assert f'\\appartus\\{listing}{listing_suffix}"' in out, out
    # Custom environment builds remain available, including CI's legacy entry point.
    custom = dict(env, P65_ENABLE_EXRAM="1", P65_EXTERNAL_BASIC="0",
                  P65_EXTERNAL_SHELL="0", P65_CPU_MHZ="4")
    out = run("ENV", "4", "--config", env=custom)
    assert tuple(map(int, RE.search(out).groups())) == (1, 0, 1, 0, 0, 4), out
    run("Z", "4", "--config", env=env, ok=False)
    run("F", "3", "--config", env=env, ok=False)
    run("F", "4", "--typo", env=env, ok=False)
    assert "F - EXRAM" in run("--list", env=env)
    print("APPARTUS BUILD PROFILES PASS")

def verify_built(output=ROOT / "output" / "firmware"):
    for profile, (flags, name, _) in PROFILES.items():
        if profile == "D":  # Alias of C; same files.
            continue
        rom = output / f"{name}.bin"
        link_map = output / f"{name.lower()}.map"
        manifest = output / f"{name}.build.txt"
        assert rom.is_file() and rom.stat().st_size == 16384, f"Missing/invalid ROM: {rom}"
        assert link_map.is_file() and link_map.stat().st_size > 0, f"Missing/empty map: {link_map}"
        assert manifest.is_file(), f"Missing configuration: {manifest}"
        config = manifest.read_text(encoding="ascii")
        match = RE.search(config)
        assert match and tuple(map(int, match.groups())) == (*flags, 4), config
        assert f'\\{name}.bin"' in config, config
        actual_profile = re.search(r"^Profil: (\w+) -", config, re.MULTILINE)
        assert actual_profile and actual_profile[1] in (("C", "D") if profile == "C" else (profile,)), config
        expected = StringIO()
        with redirect_stdout(expected):
            print_current(link_map, rom, actual_profile[1])
        assert expected.getvalue() in config, f"Missing or incorrect ROM budget: {manifest}"
        commit = re.search(r"^GIT_COMMIT=([0-9A-F]{40}|UNKNOWN)$", config, re.MULTILINE)
        assert commit and re.search(r"^GIT_DIRTY=(YES|NO)$", config, re.MULTILINE), config
        if profile == "F":
            assert f"ROM F 4MHz GIT {commit[1]}".encode() in rom.read_bytes()
    print("APPARTUS BUILD ARTIFACTS PASS")

if __name__ == "__main__":
    if sys.argv[1:] == ["--verify-built"]:
        verify_built()
    elif not sys.argv[1:]:
        test()
    else:
        raise SystemExit("Usage: test_appartus_build_profiles.py [--verify-built]")
