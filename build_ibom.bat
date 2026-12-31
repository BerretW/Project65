@echo off
setlocal
cd /d "%~dp0"
if not exist ".venv-ibom\Scripts\python.exe" (
  py -3.11 -m venv .venv-ibom || exit /b 1
)
.venv-ibom\Scripts\python.exe -m pip install -r requirements-ibom.txt || exit /b 1
.venv-ibom\Scripts\python.exe tools\generate_ibom.py %*
exit /b %errorlevel%
