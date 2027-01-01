@echo off
setlocal EnableExtensions DisableDelayedExpansion
REM ============================================================
REM  AppartusOS - jediny produkcni kernel pro Project65 V12
REM  (EXRAM, SPI flash EE0, BASIC a SHELL jako P65 aplikace)
REM
REM  build_appartus.bat [2|4|8] [--config]   CPU/VIA MHz, vychozi 4
REM
REM  Pozadavky: cc65 (cc65, ca65, ld65) a Python 3.9+ na PATH
REM ============================================================

set "P65_CPU_MHZ=4"
set "CONFIG_ONLY="
if not "%~3"=="" goto :usage_error
if /I "%~1"=="--help" goto :usage
if /I "%~1"=="--config" (
    set "CONFIG_ONLY=1"
    if not "%~2"=="" goto :usage_error
    goto :args_done
)
if not "%~1"=="" set "P65_CPU_MHZ=%~1"
if /I "%~2"=="--config" set "CONFIG_ONLY=1"
if not "%~2"=="" if /I not "%~2"=="--config" goto :usage_error
:args_done
if not "%P65_CPU_MHZ%"=="2" if not "%P65_CPU_MHZ%"=="4" if not "%P65_CPU_MHZ%"=="8" goto :usage_error

set "NAME=APPARTUS_OS"
set "MAPBASE=appartus_os"
set "OUT=%~dp0output\firmware"
set "WORK=%OUT%\appartus\v12"
REM Never overwrite the 4 MHz image with a different tick clock.
if not "%P65_CPU_MHZ%"=="4" (
    set "NAME=APPARTUS_OS_%P65_CPU_MHZ%MHZ"
    set "MAPBASE=appartus_os_%P65_CPU_MHZ%mhz"
    set "WORK=%OUT%\appartus\v12-%P65_CPU_MHZ%mhz"
)
set "MAP=%MAPBASE%.map"
call :print_config
if defined CONFIG_ONLY exit /b 0

for %%T in (cc65.exe ca65.exe ld65.exe) do if "%%~$PATH:T"=="" (
    echo CHYBA: %%T neni na PATH. Nainstaluj cc65 a pridej jeho adresar bin na PATH.
    exit /b 1
)
python -c "import sys; sys.exit(sys.version_info < (3, 9))" >nul 2>&1
if errorlevel 1 (
    echo CHYBA: Pro vypis volne ROM je potreba Python 3.9 nebo novejsi na PATH.
    exit /b 1
)
pushd "%~dp0Firmware\src" || (
    echo CHYBA: Nelze otevrit adresar firmwaru.
    exit /b 1
)
if not exist "%WORK%\" (mkdir "%WORK%" || goto :build_failed)
REM Never leave an older image behind when this build fails.
if exist "%OUT%\%NAME%.bin" del "%OUT%\%NAME%.bin"
if exist "%OUT%\%NAME%.build.txt" del "%OUT%\%NAME%.build.txt"
python "%~dp0tools\build_identity.py" --rom-include "%WORK%\p65_build_id.inc" --manifest "%WORK%\build_identity.txt" --mhz "%P65_CPU_MHZ%"
if errorlevel 1 ( echo CHYBA: Identifikace sestaveni. & goto :build_failed )

cc65 -t none -O --cpu 65C02 main_appartus.c -o "%WORK%\main_appartus.s"
if errorlevel 1 ( echo CHYBA: cc65 main_appartus.c & goto :build_failed )

REM Link order matters: crt0 holds the RESET entry, JMPTBL parts are sequential.
set "DEFS=-D P65_NO_LIB_CRT0=1 -D P65_BUILD_ID=1 -D CPU_MHZ=%P65_CPU_MHZ% -I os -I . -I "%WORK%""
set "OBJECTS="
for %%S in (crt0_p65.asm "%WORK%\main_appartus.s" acia.asm picovga.asm ihex.asm utils.asm routines.asm vectors.asm interrupts.asm zeropage.asm jumptable.asm os\appartus_jmptbl_ext.asm os\appartus_zp.asm os\appartus_console.asm os\appartus_mem.asm os\appartus_ramdisk.asm os\appartus_fileio.asm os\appartus_shell.asm os\appartus_tick.asm os\appartus_flash.asm os\appartus_monitor_ee.asm os\appartus_flash_vfs.asm os\appartus_vfs.asm os\appartus_exram.asm os\appartus_p65.asm os\appartus_modsys.asm) do (
    call :asm "%%~S" || goto :build_failed
)

cd /d "%WORK%" || goto :build_failed
ld65 -C "%~dp0Firmware\config\appartus_os.cfg" -m "%OUT%\%MAP%" %OBJECTS% --lib none.lib -o "%OUT%\%NAME%.bin"
if errorlevel 1 ( echo CHYBA: ld65 linker & goto :build_failed )
for %%F in ("%OUT%\%NAME%.bin") do if not "%%~zF"=="16384" (
    echo CHYBA: %NAME%.bin musi mit presne 16384 bajtu ^(16 KiB banka^)
    goto :build_failed
)

REM Measure linker gaps, not the fixed length of the padded ROM image.
python "%~dp0tools\rom_report.py" "%OUT%\%MAP%" --image "%OUT%\%NAME%.bin" --profile V12 > "%WORK%\rom_budget.txt"
if errorlevel 1 ( echo CHYBA: Nepodarilo se overit volnou ROM. & goto :build_failed )
call :print_config > "%OUT%\%NAME%.build.txt"
if errorlevel 1 goto :build_failed
type "%WORK%\build_identity.txt" >> "%OUT%\%NAME%.build.txt"
if errorlevel 1 goto :build_failed
type "%WORK%\rom_budget.txt" >> "%OUT%\%NAME%.build.txt"
if errorlevel 1 goto :build_failed
popd

echo.
echo ============================================================
echo  Hotovo: "%OUT%\%NAME%.bin"
echo  Map:    "%OUT%\%MAP%"
echo  Zaznam: "%OUT%\%NAME%.build.txt"
type "%WORK%\build_identity.txt"
type "%WORK%\rom_budget.txt"
echo ============================================================
exit /b 0

:asm
ca65 --cpu 65c02 %DEFS% "%~1" -o "%WORK%\%~n1.o" -l "%WORK%\%~n1.lst"
if errorlevel 1 ( echo CHYBA: ca65 %~1 & exit /b 1 )
set "OBJECTS=%OBJECTS% %~n1.o"
exit /b 0

:print_config
echo CONFIG TARGET=V12 CPU_MHZ=%P65_CPU_MHZ%
echo ROM: "%OUT%\%NAME%.bin"
echo MAP: "%OUT%\%MAP%"
echo WORK: "%WORK%"
exit /b 0

:build_failed
if exist "%OUT%\%NAME%.bin" del "%OUT%\%NAME%.bin"
if exist "%OUT%\%NAME%.build.txt" del "%OUT%\%NAME%.build.txt"
popd
exit /b 1

:usage_error
echo CHYBA: build_appartus.bat [2^|4^|8] [--config]
exit /b 1

:usage
echo build_appartus.bat [2^|4^|8] [--config]
echo   Sestavi jediny kernel AppartusOS pro Project65 V12; vychozi 4 MHz.
exit /b 0
