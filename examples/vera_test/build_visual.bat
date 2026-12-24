@echo off
call "%~dp0..\build_hex.bat" "%~dp0vera_visual.asm" 3100
exit /b %errorlevel%
