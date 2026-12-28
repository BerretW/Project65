@echo off
setlocal EnableExtensions DisableDelayedExpansion
REM ============================================================
REM  AppartusOS V11 - build script
REM
REM  Obsah: ACIA + ihex + AppartusOS shell + RAMDisk
REM  Vystup: output\firmware\APPARTUS_OS.bin       standardni profil
REM          output\firmware\APPARTUS_OS_EXRAM.bin P65_ENABLE_EXRAM=1
REM          Mapy lezi vedle ROM, listingy v appartus\standard a appartus\exram.
REM
REM  Pozadavky: cc65 (cc65, ca65, ld65) na PATH
REM ============================================================

REM Select a named profile for an interactive build. Explicit feature
REM variables and CI builds retain the existing non-interactive behaviour.
if not "%~1"=="" set "P65_BUILD_PROFILE=%~1"
if defined P65_BUILD_PROFILE goto :profile_select
if defined P65_ENABLE_EXRAM goto :profile_no_prompt
if defined P65_ENABLE_VFS goto :profile_no_prompt
if defined P65_ENABLE_PACK goto :profile_no_prompt
if defined CI goto :profile_no_prompt
if defined GITHUB_ACTIONS goto :profile_no_prompt

echo.
echo Profily AppartusOS:
echo   A - Standardni AppartusOS
echo   B - EXRAM / P65 (kompaktni)
echo   C - EXRAM / P65 + VFS (HW test)
echo   D - EXRAM / P65 (vsechny volitelne funkce)
choice /c ABCD /n /m "Vyberte profil [A-D]: "
if errorlevel 4 goto :profile_choice_d
if errorlevel 3 goto :profile_choice_c
if errorlevel 2 goto :profile_choice_b
if errorlevel 1 goto :profile_choice_a
goto :profile_invalid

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

:profile_select
if /I "%P65_BUILD_PROFILE%"=="A" goto :profile_standard
if /I "%P65_BUILD_PROFILE%"=="B" goto :profile_exram
if /I "%P65_BUILD_PROFILE%"=="C" goto :profile_exram_vfs
if /I "%P65_BUILD_PROFILE%"=="D" goto :profile_exram_full
goto :profile_invalid

:profile_standard
set "P65_BUILD_PROFILE_NAME=Standard AppartusOS"
set "P65_ENABLE_EXRAM=0"
set "P65_ENABLE_VFS=1"
set "P65_ENABLE_PACK=1"
goto :profile_selected

:profile_exram
set "P65_BUILD_PROFILE_NAME=EXRAM / P65 (compact)"
set "P65_ENABLE_EXRAM=1"
set "P65_ENABLE_VFS=0"
set "P65_ENABLE_PACK=0"
goto :profile_selected

:profile_exram_vfs
set "P65_BUILD_PROFILE_NAME=EXRAM / P65 + VFS"
set "P65_ENABLE_EXRAM=1"
set "P65_ENABLE_VFS=1"
set "P65_ENABLE_PACK=0"
goto :profile_selected

:profile_exram_full
REM PACK no longer fits next to VFS (the SD fence needs the space), so D matches C.
REM RDPACK still works in an EXRAM ROM built with VFS=0 and PACK=1.
set "P65_BUILD_PROFILE_NAME=EXRAM / P65 (vsechny volitelne funkce)"
set "P65_ENABLE_EXRAM=1"
set "P65_ENABLE_VFS=1"
set "P65_ENABLE_PACK=0"
goto :profile_selected

:profile_no_prompt
goto :profile_selected

:profile_invalid
echo CHYBA: Neplatny profil "%P65_BUILD_PROFILE%". Zvolte A, B, C nebo D.
exit /b 1

:profile_selected

REM Match the selected CPU/VIA clock jumper. Default: 4 MHz.
if not defined P65_CPU_MHZ set P65_CPU_MHZ=4
if not "%P65_CPU_MHZ%"=="2" if not "%P65_CPU_MHZ%"=="4" if not "%P65_CPU_MHZ%"=="8" (
    echo CHYBA: P65_CPU_MHZ musi byt 2, 4 nebo 8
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
for %%T in (cc65.exe ca65.exe ld65.exe) do if "%%~$PATH:T"=="" (
    echo CHYBA: %%T neni na PATH. Nainstaluj cc65 a pridej jeho adresar bin na PATH.
    exit /b 1
)
pushd "%~dp0Firmware\src" || (
    echo CHYBA: Nelze otevrit adresar firmwaru.
    exit /b 1
)
if "%P65_ENABLE_EXRAM%"=="1" (
    echo Profil: AppartusOS EXRAM / P65
) else (
    echo Profil: AppartusOS standard - bez EXRAM
)
if defined P65_BUILD_PROFILE_NAME echo Vybrano: %P65_BUILD_PROFILE_NAME%

set "PROFILE=standard"
set "NAME=APPARTUS_OS"
set "MAP=appartus_os.map"
if "%P65_ENABLE_EXRAM%"=="1" (
    set "PROFILE=exram"
    set "NAME=APPARTUS_OS_EXRAM"
    set "MAP=appartus_os_exram.map"
)
if "%P65_EXTERNAL_BASIC%"=="1" (
    set "PROFILE=external-basic"
    set "NAME=APPARTUS_OS_EXRAM_EXTERNAL_BASIC"
    set "MAP=appartus_os_exram_external_basic.map"
)
if "%P65_EXTERNAL_SHELL%"=="1" (
    set "PROFILE=external-shell"
    set "NAME=APPARTUS_OS_EXRAM_EXTERNAL_SHELL"
    set "MAP=appartus_os_exram_external_shell.map"
)
set "OUT=%~dp0output\firmware"
set "WORK=%OUT%\appartus\%PROFILE%"
if not exist "%WORK%\" (mkdir "%WORK%" || goto :build_failed)
REM Never leave an older image behind when this build fails.
if exist "%OUT%\%NAME%.bin" del "%OUT%\%NAME%.bin"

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

ca65 --cpu 65c02 -I os -D P65_EXTERNAL_BASIC=%P65_EXTERNAL_BASIC% -D P65_ENABLE_EXRAM=%P65_ENABLE_EXRAM% -D P65_ENABLE_PACK=%P65_ENABLE_PACK% -D P65_ENABLE_VFS=%P65_ENABLE_VFS% os\appartus_ramdisk.asm -o "%WORK%\appartus_ramdisk.o" -l "%WORK%\appartus_ramdisk.lst"
if errorlevel 1 ( echo CHYBA: ca65 appartus_ramdisk.asm & goto :build_failed )

ca65 --cpu 65c02 -D P65_EXTERNAL_BASIC=%P65_EXTERNAL_BASIC% -D P65_ENABLE_EXRAM=%P65_ENABLE_EXRAM% -D P65_ENABLE_VFS=%P65_ENABLE_VFS% -D P65_ENABLE_PACK=%P65_ENABLE_PACK% os\appartus_fileio.asm -o "%WORK%\appartus_fileio.o" -l "%WORK%\appartus_fileio.lst"
if errorlevel 1 ( echo CHYBA: ca65 appartus_fileio.asm & goto :build_failed )

ca65 --cpu 65c02 -D P65_EXTERNAL_SHELL=%P65_EXTERNAL_SHELL% -D P65_EXTERNAL_BASIC=%P65_EXTERNAL_BASIC% -D P65_ENABLE_EXRAM=%P65_ENABLE_EXRAM% -D P65_ENABLE_VFS=%P65_ENABLE_VFS% -D P65_ENABLE_PACK=%P65_ENABLE_PACK% os\appartus_shell.asm -o "%WORK%\appartus_shell.o" -l "%WORK%\appartus_shell.lst"
if errorlevel 1 ( echo CHYBA: ca65 appartus_shell.asm & goto :build_failed )

ca65 --cpu 65c02 -D CPU_MHZ=%P65_CPU_MHZ% -D P65_EXTERNAL_BASIC=%P65_EXTERNAL_BASIC% os\appartus_tick.asm -o "%WORK%\appartus_tick.o" -l "%WORK%\appartus_tick.lst"
if errorlevel 1 ( echo CHYBA: ca65 appartus_tick.asm & goto :build_failed )

ca65 --cpu 65c02 -D P65_EXTERNAL_BASIC=%P65_EXTERNAL_BASIC% -D P65_ENABLE_EXRAM=%P65_ENABLE_EXRAM% -I os -D P65_ENABLE_VFS=%P65_ENABLE_VFS% os\appartus_sd.asm -o "%WORK%\appartus_sd.o" -l "%WORK%\appartus_sd.lst"
if errorlevel 1 ( echo CHYBA: ca65 appartus_sd.asm & goto :build_failed )

ca65 --cpu 65c02 -D P65_EXTERNAL_BASIC=%P65_EXTERNAL_BASIC% -I os -D P65_ENABLE_EXRAM=%P65_ENABLE_EXRAM% -D P65_ENABLE_VFS=%P65_ENABLE_VFS% os\appartus_vfs.asm -o "%WORK%\appartus_vfs.o" -l "%WORK%\appartus_vfs.lst"
if errorlevel 1 ( echo CHYBA: ca65 appartus_vfs.asm & goto :build_failed )

ca65 --cpu 65c02 -D P65_EXTERNAL_SHELL=%P65_EXTERNAL_SHELL% -D P65_EXTERNAL_BASIC=%P65_EXTERNAL_BASIC% -D P65_ENABLE_EXRAM=%P65_ENABLE_EXRAM% -D P65_ENABLE_PACK=%P65_ENABLE_PACK% -D P65_ENABLE_VFS=%P65_ENABLE_VFS% os\appartus_jmptbl_ext.asm -o "%WORK%\appartus_jmptbl_ext.o" -l "%WORK%\appartus_jmptbl_ext.lst"
if errorlevel 1 ( echo CHYBA: ca65 appartus_jmptbl_ext.asm & goto :build_failed )

ca65 --cpu 65c02 -D P65_EXTERNAL_BASIC=%P65_EXTERNAL_BASIC% -D P65_ENABLE_EXRAM=%P65_ENABLE_EXRAM% os\appartus_basic.asm -o "%WORK%\appartus_basic.o" -l "%WORK%\appartus_basic.lst"
if errorlevel 1 ( echo CHYBA: ca65 appartus_basic.asm & goto :build_failed )

if "%P65_ENABLE_EXRAM%"=="1" (
    ca65 --cpu 65c02 os\appartus_exram.asm -o "%WORK%\appartus_exram.o" -l "%WORK%\appartus_exram.lst"
    if errorlevel 1 ( echo CHYBA: ca65 appartus_exram.asm & goto :build_failed )
    ca65 --cpu 65c02 -D P65_EXTERNAL_SHELL=%P65_EXTERNAL_SHELL% -D P65_EXTERNAL_BASIC=%P65_EXTERNAL_BASIC% os\appartus_p65.asm -o "%WORK%\appartus_p65.o" -l "%WORK%\appartus_p65.lst"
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
     appartus_sd.o ^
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

popd

echo.
echo ============================================================
echo  Hotovo: "%OUT%\%NAME%.bin"
echo  Map:    "%OUT%\%MAP%"
echo ============================================================
exit /b 0

:build_failed
popd
exit /b 1
