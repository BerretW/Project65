@echo off
call "%~dp0..\build_hex.bat" "%~dp0galaxian.asm" 3100 "--cpu 65C02"
exit /b %errorlevel%
