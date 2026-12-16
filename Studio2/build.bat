@echo off
setlocal
if not defined VCPKG_ROOT (
    echo VCPKG_ROOT must point to the vcpkg checkout.
    exit /b 1
)
cmake -S "%~dp0" -B "%~dp0..\build-studio2" -G Ninja -DCMAKE_TOOLCHAIN_FILE="%VCPKG_ROOT%\scripts\buildsystems\vcpkg.cmake" "-DVCPKG_MANIFEST_FEATURES=gui;sdl" -DCMAKE_BUILD_TYPE=Release -DSTUDIO2_BUILD_GUI=ON -DBUILD_TESTING=ON
if errorlevel 1 exit /b %errorlevel%
cmake --build "%~dp0..\build-studio2" --config Release --parallel
exit /b %errorlevel%
