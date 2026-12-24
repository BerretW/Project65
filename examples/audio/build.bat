@echo off
setlocal
set "OUT=%~dp0..\..\output\examples\audio"
if not exist "%OUT%\" (mkdir "%OUT%" || exit /b 1)
pushd "%~dp0" || exit /b 1
ca65 -t none --cpu 65C02 hello.asm -o "%OUT%\hello.o" || goto :failed
ca65 -t none --cpu 65C02 aprts_audio.asm -o "%OUT%\audio.o" || goto :failed
ld65 -t none -S $3000 "%OUT%\hello.o" "%OUT%\audio.o" -o "%OUT%\hello.bin" || goto :failed
python "%~dp0..\..\tools\ihex_gen.py" "%OUT%\hello.bin" 3000 "%OUT%\hello.hex" || goto :failed
popd
exit /b 0

:failed
popd
echo ERROR: Audio example build failed.
exit /b 1