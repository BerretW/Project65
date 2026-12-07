@echo off
cd /d "%~dp0"
ca65 -t none vera_diag.asm -o vera_diag.o
if errorlevel 1 exit /b 1
ld65 -t none -S $3100 vera_diag.o -o vera_diag.bin
if errorlevel 1 exit /b 1
python ..\ihex_gen.py vera_diag.bin 3100 vera_diag.hex
if errorlevel 1 exit /b 1
