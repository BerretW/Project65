@echo off
setlocal

if not "%~2"=="" (
    echo Usage: build.bat [Qt installation directory]
    exit /b 1
)

set "PATH=%USERPROFILE%\.cargo\bin;%PATH%"
where cmake >nul 2>&1
if errorlevel 1 (
    echo ERROR: CMake was not found on PATH.
    exit /b 1
)
where cargo >nul 2>&1
if errorlevel 1 (
    echo ERROR: Cargo was not found. Install Rust with the MSVC toolchain.
    exit /b 1
)

set "OUTPUT=%~dp0output"
set "BUILD=%OUTPUT%\build"
if not "%~1"=="" (
    if not exist "%~f1\lib\cmake\Qt6\Qt6Config.cmake" (
        echo ERROR: Qt6Config.cmake was not found under "%~f1".
        exit /b 1
    )
    cmake -S "%~dp0." -B "%BUILD%" -DCMAKE_BUILD_TYPE=Release "-DCMAKE_RUNTIME_OUTPUT_DIRECTORY=%OUTPUT%" "-DCMAKE_RUNTIME_OUTPUT_DIRECTORY_RELEASE=%OUTPUT%" "-DQt6_DIR:PATH=%~f1\lib\cmake\Qt6"
) else (
    cmake -S "%~dp0." -B "%BUILD%" -DCMAKE_BUILD_TYPE=Release "-DCMAKE_RUNTIME_OUTPUT_DIRECTORY=%OUTPUT%" "-DCMAKE_RUNTIME_OUTPUT_DIRECTORY_RELEASE=%OUTPUT%"
)
if errorlevel 1 (
    echo ERROR: CMake configuration failed. Check Visual Studio, Rust and Qt 6.
    exit /b 1
)

cmake --build "%BUILD%" --config Release --target p65studio p65studio-cli
if errorlevel 1 (
    echo ERROR: Build failed.
    exit /b 1
)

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
"%WINDEPLOYQT%" --release --no-translations "%OUTPUT%\p65studio.exe"
if errorlevel 1 (
    echo ERROR: Qt deployment failed.
    exit /b 1
)

echo.
echo Build complete: "%OUTPUT%\p65studio.exe"
echo CLI: "%OUTPUT%\p65studio-cli.exe"
exit /b 0
