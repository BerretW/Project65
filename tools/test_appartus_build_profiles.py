"""Run the actual Windows batch profile selector without writing ROM files."""
import os
from pathlib import Path
import re
import subprocess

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

if __name__ == "__main__":
    test()
