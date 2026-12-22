@echo off
setlocal
if not defined VCPKG_ROOT (
    echo VCPKG_ROOT must point to the vcpkg checkout.
    exit /b 1
)
cmake -S "%~dp0." -B "%~dp0..\build-studio2" -G Ninja -DCMAKE_TOOLCHAIN_FILE="%VCPKG_ROOT%\scripts\buildsystems\vcpkg.cmake" "-DVCPKG_MANIFEST_FEATURES=gui;sdl" -DCMAKE_BUILD_TYPE=Release -DSTUDIO2_BUILD_GUI=ON -DBUILD_TESTING=ON
if errorlevel 1 exit /b %errorlevel%
cmake --build "%~dp0..\build-studio2" --config Release --parallel
if errorlevel 1 exit /b %errorlevel%
set "WINDEPLOYQT=%VCPKG_ROOT%\installed\x64-windows\tools\Qt6\bin\windeployqt.exe"
if exist "%WINDEPLOYQT%" (
    "%WINDEPLOYQT%" --release --compiler-runtime --no-translations "%~dp0..\build-studio2\p65studio2.exe"
)
copy /y "%VCPKG_ROOT%\installed\x64-windows\bin\*.dll" "%~dp0..\build-studio2\" >nul
exit /b %errorlevel%
