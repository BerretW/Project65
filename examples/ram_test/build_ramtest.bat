@echo off
setlocal
pushd "%~dp0" || exit /b 1

for /f "delims=" %%i in ('where ca65 2^>nul') do set CA65=%%i
for /f "delims=" %%i in ('where ld65 2^>nul') do set LD65=%%i
if not defined CA65 (
    echo ERROR: ca65 was not found in PATH.
    popd
    exit /b 1
)
if not defined LD65 (
    echo ERROR: ld65 was not found in PATH.
    popd
    exit /b 1
)

set "OUT=%~dp0..\..\output\examples\ram_test"
if not exist "%OUT%\" (mkdir "%OUT%" || (popd & exit /b 1))

ca65 --cpu 65c02 ramtest.asm -o "%OUT%\ramtest.o" -l "%OUT%\ramtest.lst"
if errorlevel 1 (
    popd
    exit /b 1
)

ld65 -C ramtest.cfg "%OUT%\ramtest.o" -o "%OUT%\RAMTEST_28C64.bin"
if errorlevel 1 (
    popd
    exit /b 1
)

for %%F in ("%OUT%\RAMTEST_28C64.bin") do set IMAGE_SIZE=%%~zF
if not "%IMAGE_SIZE%"=="8192" (
    echo ERROR: expected an 8192-byte ROM image, got %IMAGE_SIZE% bytes.
    popd
    exit /b 1
)

echo Built "%OUT%\RAMTEST_28C64.bin" [%IMAGE_SIZE% bytes]
echo Program this raw 8 KB image into the system 28C64 EEPROM.
echo This replaces the existing system ROM until it is reprogrammed.
popd
