@echo off
call "%~dp0..\build_hex.bat" "%~dp0mem_mon.asm" 3200
exit /b %errorlevel%
