@echo off
setlocal
for %%D in ("%~dp1.") do set "OUT=%~dp0..\output\examples\%%~nxD"
if not exist "%OUT%\" (mkdir "%OUT%" || exit /b 1)
pushd "%~dp1" || exit /b 1

ca65 -t none %~3 "%~nx1" -o "%OUT%\%~n1.o" || goto :failed
ld65 -t none -S $%~2 "%OUT%\%~n1.o" -o "%OUT%\%~n1.bin" || goto :failed
python "%~dp0..\tools\ihex_gen.py" "%OUT%\%~n1.bin" %~2 "%OUT%\%~n1.hex" || goto :failed

popd
exit /b 0

:failed
popd
echo ERROR: Could not build "%~nx1".
exit /b 1
