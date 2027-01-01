@echo off
for %%M in (vga_test petscii_test pico_stress) do (
    call "%~dp0..\build_hex.bat" "%~dp0%%M.asm" 3100 "--cpu 65C02" || exit /b 1
)