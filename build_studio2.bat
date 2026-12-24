@echo off
setlocal
if not defined VCPKG_ROOT (
    echo VCPKG_ROOT must point to the vcpkg checkout.
    exit /b 1
)
set "OUTPUT=%~dp0output\studio2"
set "BUILD=%OUTPUT%\build"
cmake -S "%~dp0emulators\Studio2" -B "%BUILD%" -G Ninja -DCMAKE_TOOLCHAIN_FILE="%VCPKG_ROOT%\scripts\buildsystems\vcpkg.cmake" "-DVCPKG_MANIFEST_FEATURES=gui;sdl" -DCMAKE_BUILD_TYPE=Release -DSTUDIO2_BUILD_GUI=ON -DBUILD_TESTING=ON %*
if errorlevel 1 exit /b %errorlevel%
cmake --build "%BUILD%" --config Release --parallel
if errorlevel 1 exit /b %errorlevel%
cmake --install "%BUILD%" --config Release --prefix "%OUTPUT%"
if errorlevel 1 exit /b %errorlevel%
echo.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0tools\verify_qt_deployment.ps1" "%OUTPUT%\bin\p65studio2.exe"
if errorlevel 1 (
    echo ERROR: Deployed Studio2 failed the standalone startup check.
    exit /b 1
)
echo Build complete: "%OUTPUT%\bin\p65studio2.exe"
echo CLI: "%BUILD%\p65studio2-cli.exe"
