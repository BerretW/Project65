@echo off
setlocal EnableExtensions DisableDelayedExpansion
REM ============================================================
REM  AppartusOS V11 - build script
REM
REM  Menu: A standard, B kompaktni, C/D legacy VFS, E externi BASIC,
REM        F externi BASIC + SHELL, R servisni RDPACK.
REM  build_appartus.bat F 4  (profil, CPU/VIA MHz); --list pro prehled.
REM  Kazdy profil ma vlastni ROM, mapu, listing a zaznam funkci.
REM
REM  Pozadavky: cc65 (cc65, ca65, ld65) a Python 3.9+ na PATH
REM ============================================================

REM Named profiles are deterministic: inherited feature switches cannot
REM turn a selected legacy ROM into an external BASIC/shell ROM.
REM With no arguments, show a menu. CI and ENV retain explicit flag mode.
set "INTERACTIVE_BUILD="
set "CONFIG_ONLY="
set "P65_NATIVE_FLASH=0"
set "P65_BUILD_PROFILE_NAME="
if not "%~4"=="" goto :usage_error
if /I "%~1"=="--help" goto :usage
if /I "%~1"=="--list" goto :usage
if not "%~3"=="" if /I not "%~3"=="--config" if /I not "%~3"=="--spi-dev" goto :usage_error
if /I "%~3"=="--spi-dev" set "P65_NATIVE_FLASH=1"
if /I "%~3"=="--config" set "CONFIG_ONLY=1"
if not "%~1"=="" (
    set "P65_BUILD_PROFILE=%~1"
    goto :profile_select
)
if defined CI goto :profile_ci
if defined GITHUB_ACTIONS goto :profile_ci
set "INTERACTIVE_BUILD=1"
call :profile_menu
choice /c ABCDEFR /n /m "Vyberte profil [A-F/R]: "
if errorlevel 255 goto :profile_invalid
if errorlevel 7 goto :profile_choice_r
if errorlevel 6 goto :profile_choice_f
if errorlevel 5 goto :profile_choice_e
if errorlevel 4 goto :profile_choice_d
if errorlevel 3 goto :profile_choice_c
if errorlevel 2 goto :profile_choice_b
if errorlevel 1 goto :profile_choice_a
goto :profile_invalid

:profile_ci
if not defined P65_BUILD_PROFILE set "P65_BUILD_PROFILE=ENV"
goto :profile_select

:profile_choice_a
set "P65_BUILD_PROFILE=A"
goto :profile_select
:profile_choice_b
set "P65_BUILD_PROFILE=B"
goto :profile_select
:profile_choice_c
set "P65_BUILD_PROFILE=C"
goto :profile_select
:profile_choice_d
set "P65_BUILD_PROFILE=D"
goto :profile_select
:profile_choice_e
set "P65_BUILD_PROFILE=E"
goto :profile_select
:profile_choice_f
set "P65_BUILD_PROFILE=F"
goto :profile_select
:profile_choice_r
set "P65_BUILD_PROFILE=R"
goto :profile_select

:profile_select
if /I "%P65_BUILD_PROFILE%"=="ENV" goto :profile_env
set "P65_ENABLE_EXRAM=1"
set "P65_ENABLE_VFS=0"
set "P65_ENABLE_PACK=0"
set "P65_EXTERNAL_BASIC=0"
set "P65_EXTERNAL_SHELL=0"
set "P65_CPU_MHZ=4"
if /I "%P65_BUILD_PROFILE%"=="A" goto :profile_standard
if /I "%P65_BUILD_PROFILE%"=="B" goto :profile_exram
if /I "%P65_BUILD_PROFILE%"=="C" goto :profile_exram_vfs
if /I "%P65_BUILD_PROFILE%"=="D" goto :profile_exram_full
if /I "%P65_BUILD_PROFILE%"=="E" goto :profile_external_basic
if /I "%P65_BUILD_PROFILE%"=="F" goto :profile_external_shell
if /I "%P65_BUILD_PROFILE%"=="R" goto :profile_rdpack
goto :profile_invalid

:profile_standard
set "P65_BUILD_PROFILE_NAME=Standard - bez EXRAM"
set "P65_ENABLE_EXRAM=0"
set "P65_ENABLE_VFS=1"
set "P65_ENABLE_PACK=1"
goto :profile_selected

:profile_exram
set "P65_BUILD_PROFILE_NAME=EXRAM kompaktni - bez VFS"
goto :profile_selected

:profile_exram_vfs
set "P65_BUILD_PROFILE_NAME=EXRAM + VFS (legacy)"
set "P65_ENABLE_VFS=1"
goto :profile_selected

:profile_exram_full
REM The historical D is an exact alias of C, not a second feature set.
set "P65_BUILD_PROFILE_NAME=EXRAM + VFS (D = C)"
set "P65_ENABLE_VFS=1"
goto :profile_selected

:profile_external_basic
set "P65_BUILD_PROFILE_NAME=EXRAM - externi BASIC, ROM shell"
set "P65_ENABLE_VFS=1"
set "P65_ENABLE_PACK=1"
set "P65_EXTERNAL_BASIC=1"
goto :profile_selected

:profile_external_shell
set "P65_BUILD_PROFILE_NAME=EXRAM - externi BASIC a SHELL (aktualni vyvoj)"
set "P65_ENABLE_VFS=1"
set "P65_ENABLE_PACK=1"
set "P65_EXTERNAL_BASIC=1"
set "P65_EXTERNAL_SHELL=1"
goto :profile_selected

:profile_rdpack
set "P65_BUILD_PROFILE_NAME=EXRAM - servisni RDPACK, bez VFS"
set "P65_ENABLE_PACK=1"
goto :profile_selected

:profile_env
set "P65_BUILD_PROFILE_NAME=Vlastni konfigurace (ENV)"
goto :profile_selected

:profile_invalid
echo CHYBA: Neplatny profil "%P65_BUILD_PROFILE%". Zvolte A, B, C, D, E, F, R nebo ENV.
exit /b 1

:profile_selected
REM Named builds default to 4 MHz and accept an explicit second argument.
REM The interactive picker does not inherit stale variables from the terminal.
if not "%~2"=="" set "P65_CPU_MHZ=%~2"
if not defined P65_CPU_MHZ set "P65_CPU_MHZ=4"
if not defined INTERACTIVE_BUILD goto :clock_selected
if /I "%P65_BUILD_PROFILE%"=="C" goto :clock_legacy
if /I "%P65_BUILD_PROFILE%"=="D" goto :clock_legacy
echo.
choice /c 248 /n /d 4 /t 8 /m "CPU/VIA frekvence [2/4/8 MHz, vychozi 4]: "
if errorlevel 255 goto :usage_error
if errorlevel 3 goto :clock_8
if errorlevel 2 goto :clock_4
if errorlevel 1 goto :clock_2
goto :usage_error
:clock_legacy
echo.
choice /c 24 /n /d 4 /t 8 /m "CPU/VIA frekvence [2/4 MHz, 8 MHz se do C/D nevejde]: "
if errorlevel 255 goto :usage_error
if errorlevel 2 goto :clock_4
if errorlevel 1 goto :clock_2
goto :usage_error
:clock_8
set "P65_CPU_MHZ=8"
goto :clock_selected
:clock_4
set "P65_CPU_MHZ=4"
goto :clock_selected
:clock_2
set "P65_CPU_MHZ=2"
goto :clock_selected

:clock_selected
if not "%P65_CPU_MHZ%"=="2" if not "%P65_CPU_MHZ%"=="4" if not "%P65_CPU_MHZ%"=="8" (
    echo CHYBA: CPU/VIA frekvence musi byt 2, 4 nebo 8 MHz.
    exit /b 1
)
REM ROM feature switches: EXRAM is off in the default image. The EXRAM image
REM leaves VFS and PACK out unless they are requested. PACK is a shell command of
REM the standard ROM; the EXRAM ROM gets OS_RD_MAINT for RDPACK.P65 instead.
REM AUTO and RENUM live in the BASICEXT.P65 extension, not in ROM; BASIC has no
REM graphics statements. ld65 stops the build if the ROM ever overflows.
if not defined P65_ENABLE_EXRAM set P65_ENABLE_EXRAM=0
if not "%P65_ENABLE_EXRAM%"=="0" if not "%P65_ENABLE_EXRAM%"=="1" (
    echo ERROR: P65_ENABLE_EXRAM must be 0 or 1
    exit /b 1
)
set "EXRAM_OBJECTS="
set "OPTIONAL_DEFAULT=1"
if "%P65_ENABLE_EXRAM%"=="1" (
    set "EXRAM_OBJECTS=appartus_exram.o appartus_p65.o appartus_modsys.o"
    set "OPTIONAL_DEFAULT=0"
)
if not defined P65_ENABLE_VFS set "P65_ENABLE_VFS=%OPTIONAL_DEFAULT%"
if not defined P65_ENABLE_PACK set "P65_ENABLE_PACK=%OPTIONAL_DEFAULT%"
if not "%P65_ENABLE_VFS%"=="0" if not "%P65_ENABLE_VFS%"=="1" (
    echo CHYBA: P65_ENABLE_VFS musi byt 0 nebo 1
    exit /b 1
)
if not "%P65_ENABLE_PACK%"=="0" if not "%P65_ENABLE_PACK%"=="1" (
    echo CHYBA: P65_ENABLE_PACK musi byt 0 nebo 1
    exit /b 1
)
REM Experimental build; keep the known-good ROM image separate.
if not defined P65_EXTERNAL_BASIC set "P65_EXTERNAL_BASIC=0"
if not "%P65_EXTERNAL_BASIC%"=="0" if not "%P65_EXTERNAL_BASIC%"=="1" exit /b 1
if "%P65_EXTERNAL_BASIC%"=="1" (
    if not "%P65_ENABLE_EXRAM%"=="1" exit /b 1
    set "P65_ENABLE_VFS=1"
    set "P65_ENABLE_PACK=1"
)
if not defined P65_EXTERNAL_SHELL set "P65_EXTERNAL_SHELL=0"
if not "%P65_EXTERNAL_SHELL%"=="0" if not "%P65_EXTERNAL_SHELL%"=="1" exit /b 1
if "%P65_EXTERNAL_SHELL%"=="1" if not "%P65_EXTERNAL_BASIC%"=="1" exit /b 1
REM The 8 MHz T1 divider exceeds the tiny legacy EXRAM+VFS ROM budget.
if "%P65_CPU_MHZ%"=="8" if "%P65_ENABLE_EXRAM%"=="1" if "%P65_ENABLE_VFS%"=="1" if "%P65_ENABLE_PACK%"=="0" if "%P65_EXTERNAL_BASIC%"=="0" (
    echo CHYBA: Legacy profil EXRAM + VFS se pri 8 MHz nevejde do 16 KiB ROM. Pouzijte 2/4 MHz nebo profil E/F.
    exit /b 1
)
set "PROFILE=standard"
set "NAME=APPARTUS_OS"
set "MAPBASE=appartus_os"
if "%P65_ENABLE_EXRAM%"=="1" (
    set "PROFILE=exram"
    set "NAME=APPARTUS_OS_EXRAM"
    set "MAPBASE=appartus_os_exram"
)
if /I "%P65_BUILD_PROFILE%"=="B" (
    set "PROFILE=exram-compact"
    set "NAME=APPARTUS_OS_EXRAM_COMPACT"
    set "MAPBASE=appartus_os_exram_compact"
)
if /I "%P65_BUILD_PROFILE%"=="R" (
    set "PROFILE=exram-rdpack"
    set "NAME=APPARTUS_OS_EXRAM_RDPACK"
    set "MAPBASE=appartus_os_exram_rdpack"
)
if "%P65_EXTERNAL_BASIC%"=="1" (
    set "PROFILE=external-basic"
    set "NAME=APPARTUS_OS_EXRAM_EXTERNAL_BASIC"
    set "MAPBASE=appartus_os_exram_external_basic"
)
if "%P65_EXTERNAL_SHELL%"=="1" (
    set "PROFILE=external-shell"
    set "NAME=APPARTUS_OS_EXRAM_EXTERNAL_SHELL"
    set "MAPBASE=appartus_os_exram_external_shell"
)
set "STORAGE_OBJECTS=appartus_sd.o"
if "%P65_NATIVE_FLASH%"=="1" (
    set "PROFILE=%PROFILE%-spi-dev"
    set "NAME=%NAME%_SPI_DEV"
    set "MAPBASE=%MAPBASE%_spi_dev"
    set "STORAGE_OBJECTS=appartus_flash.o appartus_flash_legacy.o appartus_flash_vfs.o"
)
REM Never overwrite the standard 4 MHz image with a different tick clock.
if not "%P65_CPU_MHZ%"=="4" (
    set "PROFILE=%PROFILE%-%P65_CPU_MHZ%mhz"
    set "NAME=%NAME%_%P65_CPU_MHZ%MHZ"
    set "MAPBASE=%MAPBASE%_%P65_CPU_MHZ%mhz"
)
set "MAP=%MAPBASE%.map"
set "OUT=%~dp0output\firmware"
set "WORK=%OUT%\appartus\%PROFILE%"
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
python "%~dp0tools\build_identity.py" --rom-include "%WORK%\p65_build_id.inc" --manifest "%WORK%\build_identity.txt" --profile "%P65_BUILD_PROFILE%" --mhz "%P65_CPU_MHZ%"
if errorlevel 1 ( echo CHYBA: Identifikace sestaveni. & goto :build_failed )

REM ----------------------------------------------------------
REM  Kompilace C souboru
REM ----------------------------------------------------------
cc65 -t none -O --cpu 65C02 main_appartus.c -o "%WORK%\main_appartus.s"
if errorlevel 1 ( echo CHYBA: cc65 main_appartus.c & goto :build_failed )

REM ----------------------------------------------------------
REM  Assembler - spolecne moduly
REM ----------------------------------------------------------
ca65 --cpu 65c02 -D P65_NO_LIB_CRT0=1 crt0_p65.asm -o "%WORK%\crt0_p65.o" -l "%WORK%\crt0_p65.lst"
if errorlevel 1 ( echo CHYBA: ca65 crt0_p65.asm & goto :build_failed )

ca65 --cpu 65c02 "%WORK%\main_appartus.s" -o "%WORK%\main_appartus.o" -l "%WORK%\main_appartus.lst"
if errorlevel 1 ( echo CHYBA: ca65 main_appartus.s & goto :build_failed )

ca65 --cpu 65c02 acia.asm -o "%WORK%\acia.o" -l "%WORK%\acia.lst"
if errorlevel 1 ( echo CHYBA: ca65 acia.asm & goto :build_failed )

ca65 --cpu 65c02 ihex.asm -o "%WORK%\ihex.o" -l "%WORK%\ihex.lst"
if errorlevel 1 ( echo CHYBA: ca65 ihex.asm & goto :build_failed )

ca65 --cpu 65c02 utils.asm -o "%WORK%\utils.o" -l "%WORK%\utils.lst"
if errorlevel 1 ( echo CHYBA: ca65 utils.asm & goto :build_failed )

ca65 --cpu 65c02 picovga.asm -o "%WORK%\picovga.o"
if errorlevel 1 ( echo CHYBA: ca65 picovga.asm & goto :build_failed )

ca65 --cpu 65c02 routines.asm -o "%WORK%\routines.o" -l "%WORK%\routines.lst"
if errorlevel 1 ( echo CHYBA: ca65 routines.asm & goto :build_failed )

ca65 --cpu 65c02 vectors.asm -o "%WORK%\vectors.o"
if errorlevel 1 ( echo CHYBA: ca65 vectors.asm & goto :build_failed )

ca65 --cpu 65c02 -D P65_EXTERNAL_BASIC=%P65_EXTERNAL_BASIC% interrupts.asm -o "%WORK%\interrupts.o" -l "%WORK%\interrupts.lst"
if errorlevel 1 ( echo CHYBA: ca65 interrupts.asm & goto :build_failed )

ca65 --cpu 65c02 zeropage.asm -o "%WORK%\zeropage.o"
if errorlevel 1 ( echo CHYBA: ca65 zeropage.asm & goto :build_failed )

ca65 --cpu 65c02 jumptable.asm -o "%WORK%\jumptable.o" -l "%WORK%\jumptable.lst"
if errorlevel 1 ( echo CHYBA: ca65 jumptable.asm & goto :build_failed )

REM ----------------------------------------------------------
REM  Assembler - AppartusOS moduly
REM ----------------------------------------------------------
ca65 --cpu 65c02 os\appartus_zp.asm -o "%WORK%\appartus_zp.o" -l "%WORK%\appartus_zp.lst"
if errorlevel 1 ( echo CHYBA: ca65 appartus_zp.asm & goto :build_failed )

ca65 --cpu 65c02 -D P65_EXTERNAL_BASIC=%P65_EXTERNAL_BASIC% -D P65_ENABLE_EXRAM=%P65_ENABLE_EXRAM% -D P65_ENABLE_PACK=%P65_ENABLE_PACK% os\appartus_console.asm -o "%WORK%\appartus_console.o" -l "%WORK%\appartus_console.lst"
if errorlevel 1 ( echo CHYBA: ca65 appartus_console.asm & goto :build_failed )

ca65 --cpu 65c02 os\appartus_mem.asm -o "%WORK%\appartus_mem.o" -l "%WORK%\appartus_mem.lst"
if errorlevel 1 ( echo CHYBA: ca65 appartus_mem.asm & goto :build_failed )

ca65 --cpu 65c02 -D P65_EXTERNAL_SHELL=%P65_EXTERNAL_SHELL% -I os -D P65_EXTERNAL_BASIC=%P65_EXTERNAL_BASIC% -D P65_ENABLE_EXRAM=%P65_ENABLE_EXRAM% -D P65_ENABLE_PACK=%P65_ENABLE_PACK% -D P65_ENABLE_VFS=%P65_ENABLE_VFS% os\appartus_ramdisk.asm -o "%WORK%\appartus_ramdisk.o" -l "%WORK%\appartus_ramdisk.lst"
if errorlevel 1 ( echo CHYBA: ca65 appartus_ramdisk.asm & goto :build_failed )

ca65 --cpu 65c02 -D P65_NATIVE_FLASH=%P65_NATIVE_FLASH% -D P65_EXTERNAL_BASIC=%P65_EXTERNAL_BASIC% -D P65_ENABLE_EXRAM=%P65_ENABLE_EXRAM% -D P65_ENABLE_VFS=%P65_ENABLE_VFS% -D P65_ENABLE_PACK=%P65_ENABLE_PACK% os\appartus_fileio.asm -o "%WORK%\appartus_fileio.o" -l "%WORK%\appartus_fileio.lst"
if errorlevel 1 ( echo CHYBA: ca65 appartus_fileio.asm & goto :build_failed )

ca65 --cpu 65c02 -D P65_NATIVE_FLASH=%P65_NATIVE_FLASH% -I "%WORK%" -D P65_BUILD_ID=1 -D P65_EXTERNAL_SHELL=%P65_EXTERNAL_SHELL% -D P65_EXTERNAL_BASIC=%P65_EXTERNAL_BASIC% -D P65_ENABLE_EXRAM=%P65_ENABLE_EXRAM% -D P65_ENABLE_VFS=%P65_ENABLE_VFS% -D P65_ENABLE_PACK=%P65_ENABLE_PACK% os\appartus_shell.asm -o "%WORK%\appartus_shell.o" -l "%WORK%\appartus_shell.lst"
if errorlevel 1 ( echo CHYBA: ca65 appartus_shell.asm & goto :build_failed )

ca65 --cpu 65c02 -D CPU_MHZ=%P65_CPU_MHZ% -D P65_EXTERNAL_BASIC=%P65_EXTERNAL_BASIC% os\appartus_tick.asm -o "%WORK%\appartus_tick.o" -l "%WORK%\appartus_tick.lst"
if errorlevel 1 ( echo CHYBA: ca65 appartus_tick.asm & goto :build_failed )

REM Compile the native SPI backend in every profile while the migration is in progress.
REM Only --spi-dev links the replacement; normal images keep their existing backend.
ca65 --cpu 65c02 -I . os\appartus_flash.asm -o "%WORK%\appartus_flash.o" -l "%WORK%\appartus_flash.lst"
if errorlevel 1 ( echo CHYBA: ca65 appartus_flash.asm & goto :build_failed )

ca65 --cpu 65c02 -I . os\appartus_flash_legacy.asm -o "%WORK%\appartus_flash_legacy.o" -l "%WORK%\appartus_flash_legacy.lst"
if errorlevel 1 ( echo CHYBA: ca65 appartus_flash_legacy.asm & goto :build_failed )

ca65 --cpu 65c02 -I . os\appartus_flash_vfs.asm -o "%WORK%\appartus_flash_vfs.o" -l "%WORK%\appartus_flash_vfs.lst"
if errorlevel 1 ( echo CHYBA: ca65 appartus_flash_vfs.asm & goto :build_failed )

ca65 --cpu 65c02 -D P65_EXTERNAL_SHELL=%P65_EXTERNAL_SHELL% -D P65_EXTERNAL_BASIC=%P65_EXTERNAL_BASIC% -D P65_ENABLE_EXRAM=%P65_ENABLE_EXRAM% -I os -D P65_ENABLE_VFS=%P65_ENABLE_VFS% os\appartus_sd.asm -o "%WORK%\appartus_sd.o" -l "%WORK%\appartus_sd.lst"
if errorlevel 1 ( echo CHYBA: ca65 appartus_sd.asm & goto :build_failed )

ca65 --cpu 65c02 -D P65_NATIVE_FLASH=%P65_NATIVE_FLASH% -D P65_EXTERNAL_SHELL=%P65_EXTERNAL_SHELL% -D P65_EXTERNAL_BASIC=%P65_EXTERNAL_BASIC% -I os -D P65_ENABLE_EXRAM=%P65_ENABLE_EXRAM% -D P65_ENABLE_VFS=%P65_ENABLE_VFS% os\appartus_vfs.asm -o "%WORK%\appartus_vfs.o" -l "%WORK%\appartus_vfs.lst"
if errorlevel 1 ( echo CHYBA: ca65 appartus_vfs.asm & goto :build_failed )

ca65 --cpu 65c02 -D P65_NATIVE_FLASH=%P65_NATIVE_FLASH% -D P65_EXTERNAL_SHELL=%P65_EXTERNAL_SHELL% -D P65_EXTERNAL_BASIC=%P65_EXTERNAL_BASIC% -D P65_ENABLE_EXRAM=%P65_ENABLE_EXRAM% -D P65_ENABLE_PACK=%P65_ENABLE_PACK% -D P65_ENABLE_VFS=%P65_ENABLE_VFS% os\appartus_jmptbl_ext.asm -o "%WORK%\appartus_jmptbl_ext.o" -l "%WORK%\appartus_jmptbl_ext.lst"
if errorlevel 1 ( echo CHYBA: ca65 appartus_jmptbl_ext.asm & goto :build_failed )

ca65 --cpu 65c02 -D P65_EXTERNAL_BASIC=%P65_EXTERNAL_BASIC% -D P65_ENABLE_EXRAM=%P65_ENABLE_EXRAM% os\appartus_basic.asm -o "%WORK%\appartus_basic.o" -l "%WORK%\appartus_basic.lst"
if errorlevel 1 ( echo CHYBA: ca65 appartus_basic.asm & goto :build_failed )

if "%P65_ENABLE_EXRAM%"=="1" (
    ca65 --cpu 65c02 -D P65_NATIVE_FLASH=%P65_NATIVE_FLASH% -D P65_ENABLE_EXRAM=1 os\appartus_exram.asm -o "%WORK%\appartus_exram.o" -l "%WORK%\appartus_exram.lst"
    if errorlevel 1 ( echo CHYBA: ca65 appartus_exram.asm & goto :build_failed )
    ca65 --cpu 65c02 -D P65_NATIVE_FLASH=%P65_NATIVE_FLASH% -D P65_EXTERNAL_SHELL=%P65_EXTERNAL_SHELL% -D P65_EXTERNAL_BASIC=%P65_EXTERNAL_BASIC% os\appartus_p65.asm -o "%WORK%\appartus_p65.o" -l "%WORK%\appartus_p65.lst"
    if errorlevel 1 ( echo CHYBA: ca65 appartus_p65.asm & goto :build_failed )
    ca65 --cpu 65c02 -D P65_EXTERNAL_SHELL=%P65_EXTERNAL_SHELL% -D P65_EXTERNAL_BASIC=%P65_EXTERNAL_BASIC% os\appartus_modsys.asm -o "%WORK%\appartus_modsys.o" -l "%WORK%\appartus_modsys.lst"
    if errorlevel 1 ( echo CHYBA: ca65 appartus_modsys.asm & goto :build_failed )
)

cd /d "%WORK%" || goto :build_failed

REM ----------------------------------------------------------
REM  Linker
REM  Poradi objektu:
REM    1. crt0 (definuje _init = RESET vektor)
REM    2. main_appartus
REM    3. spolecne moduly
REM    4. jumptable (JMPTBL od $FF00)
REM    5. appartus_jmptbl_ext (JMPTBL pokracovani od $FF36)
REM    6. OS moduly
REM    7. none.lib
REM ----------------------------------------------------------
ld65 -C "%~dp0Firmware\config\appartus_os.cfg" ^
     -m "%OUT%\%MAP%" ^
     crt0_p65.o ^
     main_appartus.o ^
     acia.o ^
     picovga.o ^
     ihex.o ^
     utils.o ^
     routines.o ^
     vectors.o ^
     interrupts.o ^
     zeropage.o ^
     jumptable.o ^
     appartus_jmptbl_ext.o ^
     appartus_zp.o ^
     appartus_console.o ^
     appartus_mem.o ^
     appartus_ramdisk.o ^
     appartus_fileio.o ^
     appartus_shell.o ^
     appartus_tick.o ^
     %STORAGE_OBJECTS% ^
     appartus_vfs.o ^
     appartus_basic.o ^
     %EXRAM_OBJECTS% ^
     --lib none.lib ^
     -o "%OUT%\%NAME%.bin"
if errorlevel 1 ( echo CHYBA: ld65 linker & goto :build_failed )
for %%F in ("%OUT%\%NAME%.bin") do if not "%%~zF"=="16384" (
    echo CHYBA: %NAME%.bin musi mit presne 16384 bajtu ^(16 KiB banka^)
    goto :build_failed
)

REM Measure linker gaps, not the fixed length of the padded ROM image.
python "%~dp0tools\rom_report.py" "%OUT%\%MAP%" --image "%OUT%\%NAME%.bin" --profile "%P65_BUILD_PROFILE%" > "%WORK%\rom_budget.txt"
if errorlevel 1 ( echo CHYBA: Nepodarilo se overit volnou ROM. & goto :build_failed )
call :print_config > "%OUT%\%NAME%.build.txt"
if errorlevel 1 goto :build_failed
type "%WORK%\build_identity.txt" >> "%OUT%\%NAME%.build.txt"
if errorlevel 1 goto :build_failed
type "%WORK%\rom_budget.txt" >> "%OUT%\%NAME%.build.txt"
if errorlevel 1 goto :build_failed
REM Verify the final artifacts before reporting success.
if not exist "%OUT%\%NAME%.bin" (
    echo CHYBA: ROM nebyla vytvorena.
    goto :build_failed
)
for %%F in ("%OUT%\%NAME%.bin") do if not "%%~zF"=="16384" (
    echo CHYBA: ROM musi mit presne 16384 bajtu.
    goto :build_failed
)
if not exist "%OUT%\%NAME%.build.txt" (
    echo CHYBA: Chybi zaznam konfigurace.
    goto :build_failed
)
for %%F in ("%OUT%\%NAME%.build.txt") do if "%%~zF"=="0" (
    echo CHYBA: Zaznam konfigurace je prazdny.
    goto :build_failed
)
if not exist "%OUT%\%MAP%" (
    echo CHYBA: Chybi mapa ROM.
    goto :build_failed
)
for %%F in ("%OUT%\%MAP%") do if "%%~zF"=="0" (
    echo CHYBA: Mapa ROM je prazdna.
    goto :build_failed
)
popd

echo.
echo ============================================================
echo  Hotovo: "%OUT%\%NAME%.bin"
echo  Map:    "%OUT%\%MAP%"
echo  Funkce: "%OUT%\%NAME%.build.txt"
type "%WORK%\build_identity.txt"
type "%WORK%\rom_budget.txt"
echo ============================================================
exit /b 0

:build_failed
if exist "%OUT%\%NAME%.bin" del "%OUT%\%NAME%.bin"
if exist "%OUT%\%NAME%.build.txt" del "%OUT%\%NAME%.build.txt"
popd
exit /b 1

:usage_error
echo CHYBA: build_appartus.bat [A-F/R/ENV] [2/4/8] [--config/--spi-dev]
exit /b 1

:usage
call :profile_menu
echo.
echo build_appartus.bat F       - externi SHELL, 4 MHz
echo build_appartus.bat E 2     - externi BASIC, 2 MHz
echo build_appartus.bat F 4 --config - pouze vypis konfigurace
echo build_appartus.bat ENV     - rucni prepinace prostredi
echo Bez parametru: vyber profilu a frekvence.
exit /b 0

:profile_menu
echo.
echo ============================================================
echo                 AppartusOS - BUILD PROFILY
echo ============================================================
echo   A - Bez EXRAM: ROM BASIC, ROM shell, VFS read, PACK
echo   B - EXRAM kompaktni: ROM BASIC/shell, P65, bez VFS/PACK
echo   C - EXRAM legacy: ROM BASIC/shell, P65, VFS read [2/4 MHz]
echo   D - Historicky alias C [stejne funkce]
echo   E - EXRAM: BASIC.P65, ROM shell, VFS R/W, IRQ, RDPACK
echo   F - EXRAM: BASIC.P65 + SHELL.P65, VFS R/W, IRQ, RDPACK
echo       Doporuceny profil pro aktualni Project65 s EXRAM
echo   R - EXRAM servisni: ROM BASIC/shell, RDPACK, bez VFS
echo ============================================================
exit /b 0

:print_config
echo.
echo ============================================================
echo Profil: %P65_BUILD_PROFILE% - %P65_BUILD_PROFILE_NAME%
echo CPU/VIA: %P65_CPU_MHZ% MHz
echo NATIVE_SPI_DEV=%P65_NATIVE_FLASH%
echo CONFIG EXRAM=%P65_ENABLE_EXRAM% VFS=%P65_ENABLE_VFS% PACK=%P65_ENABLE_PACK% EXTERNAL_BASIC=%P65_EXTERNAL_BASIC% EXTERNAL_SHELL=%P65_EXTERNAL_SHELL% CPU_MHZ=%P65_CPU_MHZ%
if "%P65_ENABLE_EXRAM%"=="1" (echo EXRAM/P65: ANO) else (echo EXRAM/P65: NE)
if "%P65_EXTERNAL_BASIC%"=="1" (echo BASIC: samostatny BASIC.P65) else (echo BASIC: v ROM)
if "%P65_EXTERNAL_SHELL%"=="1" (echo Shell: SHELL.P65 + zachranny ROM monitor) else (echo Shell: v ROM)
if "%P65_ENABLE_VFS%"=="0" echo VFS: NE - zakladni SD prikazy zustavaji
if "%P65_ENABLE_VFS%"=="1" if "%P65_EXTERNAL_BASIC%"=="0" echo VFS: read - RAM/SD
if "%P65_ENABLE_VFS%"=="1" if "%P65_EXTERNAL_BASIC%"=="1" echo VFS: read/write + rozsirujici filesystemy
if "%P65_ENABLE_PACK%"=="0" echo RAMDisk PACK: NE
if "%P65_ENABLE_PACK%"=="1" if "%P65_ENABLE_EXRAM%"=="0" echo RAMDisk PACK: prikaz v ROM
if "%P65_ENABLE_PACK%"=="1" if "%P65_ENABLE_EXRAM%"=="1" echo RAMDisk PACK: ovladani pres RDPACK.P65
if "%P65_EXTERNAL_BASIC%"=="1" echo IRQ: IRQD/IRQA + ochrana proti trvalemu IRQ
if "%P65_EXTERNAL_BASIC%"=="0" echo IRQ: systemovy VIA T1
if "%P65_EXTERNAL_BASIC%"=="1" echo FDC/FAT12: samostatne moduly, nejsou soucasti ROM
echo ROM: "%OUT%\%NAME%.bin"
echo MAP: "%OUT%\%MAP%"
echo LISTING: "%WORK%"
echo ============================================================
exit /b 0
