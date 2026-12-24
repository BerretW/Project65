@echo off
setlocal

pushd "%~dp0" || exit /b 1
set "SRC=examples\shmup"
set "OUT=output\examples\shmup"
python tools\convert_shmup_assets.py
if errorlevel 1 goto :error

ca65 --cpu 65c02 -I Firmware\src -I "%OUT%" "%SRC%\shmup_demo.asm" -o "%OUT%\shmup_demo.o" -l "%OUT%\shmup_demo.lst"
if errorlevel 1 goto :error

ld65 -C "%SRC%\shmup_demo.cfg" -m "%OUT%\shmup_demo.map" -o "%OUT%\shmup_demo.bin" "%OUT%\shmup_demo.o"
if errorlevel 1 goto :error

python tools\bin2ihex.py "%OUT%\shmup_demo.bin" "%OUT%\shmup_demo.hex" --address 0x1800
if errorlevel 1 goto :error

echo.
echo Build OK:
echo   %OUT%\shmup_demo.bin
echo   %OUT%\shmup_demo.hex
popd
exit /b 0

:error
echo Build failed.
popd
exit /b 1
