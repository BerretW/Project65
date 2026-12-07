@echo off
cd /d "%~dp0"
ca65 -t none vera_visual.asm -o vera_visual.o
if errorlevel 1 exit /b 1
ld65 -t none -S $3100 vera_visual.o -o vera_visual.bin
if errorlevel 1 exit /b 1
python ..\ihex_gen.py vera_visual.bin 3100 vera_visual.hex
if errorlevel 1 exit /b 1
