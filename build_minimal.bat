@echo off
setlocal EnableExtensions DisableDelayedExpansion

for %%T in (cc65.exe ca65.exe ld65.exe) do if "%%~$PATH:T"=="" (
    echo ERROR: %%T was not found on PATH.
    exit /b 1
)
for %%T in (cc65.exe) do for %%D in ("%%~dp$PATH:T..\lib\none.lib") do set "CC65_LIB=%%~fD"

set "OUT=%~dp0output\firmware"
set "WORK=%OUT%\minimal"
if not exist "%WORK%\" (mkdir "%WORK%" || exit /b 1)
pushd "%~dp0Firmware\src" || exit /b 1

cc65 -t none -O --cpu 65C02 main_min.c -o "%WORK%\main_min.s" || goto :build_failed
ca65 --cpu 65c02 "%WORK%\main_min.s" -o "%WORK%\main_min.o" -l "%WORK%\main_min.lst" || goto :build_failed
for %%M in (crt0_p65 acia ewoz utils picovga jumptable routines vectors interrupts zeropage ihex) do (
    ca65 --cpu 65c02 -D P65_MINIMAL=1 %%M.asm -o "%WORK%\%%M.o" -l "%WORK%\%%M.lst" || goto :build_failed
)

cd /d "%WORK%" || goto :build_failed
ld65 -C "%~dp0Firmware\config\MIN_ROM.cfg" ^
     -m "%OUT%\min_rom.map" ^
     crt0_p65.o main_min.o acia.o ewoz.o utils.o jumptable.o routines.o ^
     vectors.o interrupts.o zeropage.o ihex.o picovga.o "%CC65_LIB%" ^
     -o "%OUT%\MIN_ROM.bin" || goto :build_failed
for %%F in ("%OUT%\MIN_ROM.bin") do if not "%%~zF"=="16384" (
    echo ERROR: MIN_ROM.bin must be exactly 16384 bytes.
    goto :build_failed
)
popd
echo Built "%OUT%\MIN_ROM.bin"
exit /b 0

:build_failed
popd
echo ERROR: Minimal ROM build failed.
exit /b 1
