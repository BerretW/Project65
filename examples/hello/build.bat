@echo off
call "%~dp0..\build_hex.bat" "%~dp0hello.asm" 3000 "--cpu 65C02"
exit /b %errorlevel%