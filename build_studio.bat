@echo off
setlocal

if not "%~2"=="" (
    echo Usage: build_studio.bat [Qt installation directory]
    exit /b 1
)

where cmake >nul 2>&1
if errorlevel 1 (
    echo ERROR: CMake was not found on PATH.
    exit /b 1
)
set "SOURCE=%~dp0emulators\studio"
set "OUTPUT=%~dp0output\studio"
set "BUILD=%OUTPUT%\build"
if not "%~1"=="" (
    if not exist "%~f1\lib\cmake\Qt6\Qt6Config.cmake" (
        echo ERROR: Qt6Config.cmake was not found under "%~f1".
        exit /b 1
    )
    cmake -S "%SOURCE%" -B "%BUILD%" -DCMAKE_BUILD_TYPE=Release "-DCMAKE_RUNTIME_OUTPUT_DIRECTORY_RELEASE=%BUILD%\bin" -DCMAKE_VS_GLOBALS=VcpkgEnabled=false "-DQt6_DIR:PATH=%~f1\lib\cmake\Qt6"
) else (
    cmake -S "%SOURCE%" -B "%BUILD%" -DCMAKE_BUILD_TYPE=Release "-DCMAKE_RUNTIME_OUTPUT_DIRECTORY_RELEASE=%BUILD%\bin" -DCMAKE_VS_GLOBALS=VcpkgEnabled=false
)
if errorlevel 1 (
    echo ERROR: CMake configuration failed. Check Visual Studio and Qt 6.
    exit /b 1
)

cmake --build "%BUILD%" --config Release --target p65studio p65studio-cli
if errorlevel 1 (
    echo ERROR: Build failed.
    exit /b 1
)
copy /y "%BUILD%\bin\p65studio.exe" "%OUTPUT%\p65studio.exe" >nul
if errorlevel 1 exit /b 1
copy /y "%BUILD%\bin\p65studio-cli.exe" "%OUTPUT%\p65studio-cli.exe" >nul
if errorlevel 1 exit /b 1

set "QT6_CMAKE_DIR="
for /f "tokens=1,* delims==" %%A in ('findstr /b /c:"Qt6_DIR:" "%BUILD%\CMakeCache.txt"') do set "QT6_CMAKE_DIR=%%B"
if not defined QT6_CMAKE_DIR (
    echo ERROR: Could not find the Qt installation in CMakeCache.txt.
    exit /b 1
)
for %%I in ("%QT6_CMAKE_DIR%\..\..\..\bin\windeployqt.exe") do set "WINDEPLOYQT=%%~fI"
if not exist "%WINDEPLOYQT%" (
    echo ERROR: windeployqt.exe was not found at "%WINDEPLOYQT%".
    exit /b 1
)
"%WINDEPLOYQT%" --release --compiler-runtime --force --no-translations "%OUTPUT%\p65studio.exe"
if errorlevel 1 (
    echo ERROR: Qt deployment failed.
    exit /b 1
)

for /f "delims=" %%I in ('powershell -NoProfile -Command "Get-ChildItem -LiteralPath 'C:\Program Files\Microsoft Visual Studio' -Directory -Recurse -Filter 'Microsoft.VC*.CRT' -ErrorAction SilentlyContinue | Where-Object { $_.FullName -match '\\x64\\' } | Sort-Object FullName -Descending | Select-Object -First 1 -ExpandProperty FullName"') do set "VC_REDIST=%%I"
if defined VC_REDIST (
    copy /y "%VC_REDIST%\msvcp140*.dll" "%OUTPUT%\" >nul
    copy /y "%VC_REDIST%\vcruntime140*.dll" "%OUTPUT%\" >nul
)

powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0tools\verify_qt_deployment.ps1" "%OUTPUT%\p65studio.exe"
if errorlevel 1 (
    echo ERROR: Deployed Studio failed the standalone startup check.
    exit /b 1
)

echo.
echo Build complete: "%OUTPUT%\p65studio.exe"
echo CLI: "%OUTPUT%\p65studio-cli.exe"
exit /b 0
