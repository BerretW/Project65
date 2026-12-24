@echo off
call "%~dp0..\build_hex.bat" "%~dp0demo.asm" 3100
exit /b %errorlevel%