@echo off
call "%~dp0..\build_hex.bat" "%~dp0vera_diag.asm" 3100
exit /b %errorlevel%
