@echo off
setlocal

pushd "%~dp0..\.." 
python tools\convert_shmup_assets.py ^
    --tilemap Firmware\examples\tilemap.bmp ^
    --sprites Firmware\examples\sprites.bmp ^
    --out Firmware\examples
if errorlevel 1 goto :error

ca65 --cpu 65c02 Firmware\examples\shmup_demo.asm -o Firmware\examples\shmup_demo.o -l Firmware\examples\shmup_demo.lst
if errorlevel 1 goto :error

ld65 -C Firmware\examples\shmup_demo.cfg -m Firmware\examples\shmup_demo.map -o Firmware\examples\shmup_demo.bin Firmware\examples\shmup_demo.o
if errorlevel 1 goto :error

python tools\bin2ihex.py Firmware\examples\shmup_demo.bin Firmware\examples\shmup_demo.hex --address 0x1800
if errorlevel 1 goto :error

echo.
echo Build OK:
echo   Firmware\examples\shmup_demo.bin
echo   Firmware\examples\shmup_demo.hex
popd
exit /b 0

:error
echo Build failed.
popd
exit /b 1
