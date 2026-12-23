@echo on
REM ============================================================
REM  AppartusOS V11 - build script
REM
REM  Obsah: ACIA + ihex + AppartusOS shell + RAMDisk
REM  Vystup: output/APPARTUS_OS.bin (16 KiB 39SF010 bank image, firmware at $C100)
REM
REM  Pozadavky: cc65 (cc65, ca65, ld65) na PATH
REM ============================================================

REM Match the selected CPU/VIA clock jumper. Default: 4 MHz.
if not defined P65_CPU_MHZ set P65_CPU_MHZ=4
if not "%P65_CPU_MHZ%"=="2" if not "%P65_CPU_MHZ%"=="4" if not "%P65_CPU_MHZ%"=="8" (
    echo CHYBA: P65_CPU_MHZ musi byt 2, 4 nebo 8
    exit /b 1
)

REM ROM feature switches: RENUM is optional and off in the default image.
if not defined P65_ENABLE_RENUM set P65_ENABLE_RENUM=0
if not defined P65_ENABLE_AUTO set P65_ENABLE_AUTO=1
if not defined P65_ENABLE_VFS set P65_ENABLE_VFS=1
if not defined P65_ENABLE_PACK set P65_ENABLE_PACK=1
if not "%P65_ENABLE_RENUM%"=="0" if not "%P65_ENABLE_RENUM%"=="1" (
    echo CHYBA: P65_ENABLE_RENUM musi byt 0 nebo 1
    exit /b 1
)
if not "%P65_ENABLE_AUTO%"=="0" if not "%P65_ENABLE_AUTO%"=="1" (
    echo CHYBA: P65_ENABLE_AUTO musi byt 0 nebo 1
    exit /b 1
)
if not "%P65_ENABLE_VFS%"=="0" if not "%P65_ENABLE_VFS%"=="1" (
    echo CHYBA: P65_ENABLE_VFS musi byt 0 nebo 1
    exit /b 1
)
if not "%P65_ENABLE_PACK%"=="0" if not "%P65_ENABLE_PACK%"=="1" (
    echo CHYBA: P65_ENABLE_PACK musi byt 0 nebo 1
    exit /b 1
)

REM Zjisti cestu ke cc65 knihovnam
for /f "tokens=*" %%i in ('where cc65') do set CC65_FULL=%%i
for %%i in ("%CC65_FULL%") do set CC65_BINDIR=%%~dpi
set CC65_LIB=%CC65_BINDIR%..\lib\none.lib
echo Pouzivam cc65 knihovnu: %CC65_LIB%

REM Vytvor vystupni adresare
if not exist "output" mkdir output
if not exist "lst"    mkdir lst

REM Vycisti predchozi build
del /Q .\output\*.*  2>nul

cd .\src

REM ----------------------------------------------------------
REM  Kompilace C souboru
REM ----------------------------------------------------------
cc65 -t none -O --cpu 65C02 main_appartus.c
if errorlevel 1 ( echo CHYBA: cc65 main_appartus.c & cd .. & exit /b 1 )

REM ----------------------------------------------------------
REM  Assembler - spolecne moduly
REM ----------------------------------------------------------
ca65 --cpu 65c02 -D P65_NO_LIB_CRT0=1 crt0_p65.asm -o ..\output\crt0_p65.o -l ..\lst\crt0_p65.lst
if errorlevel 1 ( echo CHYBA: ca65 crt0_p65.asm & cd .. & exit /b 1 )

ca65 --cpu 65c02 main_appartus.s    -o ..\output\main_appartus.o   -l ..\lst\main_appartus.lst
if errorlevel 1 ( echo CHYBA: ca65 main_appartus.s & cd .. & exit /b 1 )

ca65 --cpu 65c02 acia.asm           -o ..\output\acia.o            -l ..\lst\acia.lst
if errorlevel 1 ( echo CHYBA: ca65 acia.asm & cd .. & exit /b 1 )

ca65 --cpu 65c02 ihex.asm           -o ..\output\ihex.o            -l ..\lst\ihex.lst
if errorlevel 1 ( echo CHYBA: ca65 ihex.asm & cd .. & exit /b 1 )

ca65 --cpu 65c02 utils.asm          -o ..\output\utils.o           -l ..\lst\utils.lst
if errorlevel 1 ( echo CHYBA: ca65 utils.asm & cd .. & exit /b 1 )

ca65 --cpu 65c02 picovga.asm        -o ..\output\picovga.o
if errorlevel 1 ( echo CHYBA: ca65 picovga.asm & cd .. & exit /b 1 )

ca65 --cpu 65c02 routines.asm       -o ..\output\routines.o        -l ..\lst\routines.lst
if errorlevel 1 ( echo CHYBA: ca65 routines.asm & cd .. & exit /b 1 )

ca65 --cpu 65c02 vectors.asm        -o ..\output\vectors.o
if errorlevel 1 ( echo CHYBA: ca65 vectors.asm & cd .. & exit /b 1 )

ca65 --cpu 65c02 interrupts.asm     -o ..\output\interrupts.o      -l ..\lst\interrupts.lst
if errorlevel 1 ( echo CHYBA: ca65 interrupts.asm & cd .. & exit /b 1 )

ca65 --cpu 65c02 zeropage.asm       -o ..\output\zeropage.o
if errorlevel 1 ( echo CHYBA: ca65 zeropage.asm & cd .. & exit /b 1 )

ca65 --cpu 65c02 jumptable.asm      -o ..\output\jumptable.o       -l ..\lst\jumptable.lst
if errorlevel 1 ( echo CHYBA: ca65 jumptable.asm & cd .. & exit /b 1 )

REM ----------------------------------------------------------
REM  Assembler - AppartusOS moduly
REM ----------------------------------------------------------
ca65 --cpu 65c02 os\appartus_zp.asm          -o ..\output\appartus_zp.o         -l ..\lst\appartus_zp.lst
if errorlevel 1 ( echo CHYBA: ca65 appartus_zp.asm & cd .. & exit /b 1 )

ca65 --cpu 65c02 -D P65_ENABLE_PACK=%P65_ENABLE_PACK% os\appartus_ramdisk.asm -o ..\output\appartus_ramdisk.o -l ..\lst\appartus_ramdisk.lst
if errorlevel 1 ( echo CHYBA: ca65 appartus_ramdisk.asm & cd .. & exit /b 1 )

ca65 --cpu 65c02 -D P65_ENABLE_VFS=%P65_ENABLE_VFS% os\appartus_fileio.asm -o ..\output\appartus_fileio.o -l ..\lst\appartus_fileio.lst
if errorlevel 1 ( echo CHYBA: ca65 appartus_fileio.asm & cd .. & exit /b 1 )

ca65 --cpu 65c02 -D P65_ENABLE_VFS=%P65_ENABLE_VFS% -D P65_ENABLE_PACK=%P65_ENABLE_PACK% os\appartus_shell.asm -o ..\output\appartus_shell.o -l ..\lst\appartus_shell.lst
if errorlevel 1 ( echo CHYBA: ca65 appartus_shell.asm & cd .. & exit /b 1 )

ca65 --cpu 65c02 -D CPU_MHZ=%P65_CPU_MHZ% os\appartus_tick.asm -o ..\output\appartus_tick.o -l ..\lst\appartus_tick.lst
if errorlevel 1 ( echo CHYBA: ca65 appartus_tick.asm & cd .. & exit /b 1 )

ca65 --cpu 65c02 os\appartus_sd.asm -o ..\output\appartus_sd.o -l ..\lst\appartus_sd.lst
if errorlevel 1 ( echo CHYBA: ca65 appartus_sd.asm & cd .. & exit /b 1 )

ca65 --cpu 65c02 os\appartus_jmptbl_ext.asm  -o ..\output\appartus_jmptbl_ext.o -l ..\lst\appartus_jmptbl_ext.lst
if errorlevel 1 ( echo CHYBA: ca65 appartus_jmptbl_ext.asm & cd .. & exit /b 1 )

ca65 --cpu 65c02 -D P65_ENABLE_RENUM=%P65_ENABLE_RENUM% -D P65_ENABLE_AUTO=%P65_ENABLE_AUTO% os\appartus_basic.asm -o ..\output\appartus_basic.o -l ..\lst\appartus_basic.lst
if errorlevel 1 ( echo CHYBA: ca65 appartus_basic.asm & cd .. & exit /b 1 )

REM Presun vygenerovane .s soubory
move /Y *.s ..\output  1>nul

cd ..\output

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
ld65 -C ..\config\appartus_os.cfg ^
     -m appartus_os.map ^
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
     appartus_ramdisk.o ^
     appartus_fileio.o ^
     appartus_shell.o ^
     appartus_tick.o ^
     appartus_sd.o ^
     appartus_basic.o ^
     %CC65_LIB% ^
     -o APPARTUS_OS.bin
if errorlevel 1 ( echo CHYBA: ld65 linker & cd .. & exit /b 1 )
for %%F in (APPARTUS_OS.bin) do if not "%%~zF"=="16384" (
    echo CHYBA: APPARTUS_OS.bin musi mit presne 16384 bajtu ^(16 KiB banka^)
    cd ..
    exit /b 1
)

cd ..

echo.
echo ============================================================
echo  Hotovo: Firmware\output\APPARTUS_OS.bin
echo  Map:    Firmware\output\appartus_os.map
echo ============================================================
