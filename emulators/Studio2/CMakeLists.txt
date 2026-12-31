cmake_minimum_required(VERSION 3.22)
project(Project65Studio2 VERSION 0.1.0 LANGUAGES C CXX)

include(CTest)

option(STUDIO2_BUILD_GUI "Build the Qt desktop application" ON)
option(STUDIO2_BUILD_CLI "Build the headless CLI" ON)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

find_package(SDL3 CONFIG QUIET)

if(WIN32)
    add_library(studio2_native_led_example SHARED
        sdk/examples/native_led/native_led.cpp)
    target_include_directories(studio2_native_led_example PRIVATE sdk/include)
endif()

find_package(nlohmann_json CONFIG REQUIRED)
find_package(Lua 5.4 REQUIRED)

if(WIN32)
    find_file(STUDIO2_LUA_DLL
        NAMES lua.dll
        HINTS
            "$ENV{VCPKG_ROOT}/installed/x64-windows/bin"
            "C:/vcpkg/installed/x64-windows/bin"
    )
    if(STUDIO2_LUA_DLL)
        configure_file("${STUDIO2_LUA_DLL}" "${CMAKE_CURRENT_BINARY_DIR}/lua.dll" COPYONLY)
    endif()
endif()

add_library(studio2_core STATIC
    core/src/system_bus.cpp
    core/src/profile_loader.cpp
    core/src/address_decoder.cpp
    core/src/signal_net.cpp
    core/src/device_registry.cpp
    core/src/scheduler.cpp
    core/src/interrupt_router.cpp
    core/src/buffer.cpp
    core/src/dma.cpp
    core/src/snapshot.cpp
    core/src/storage.cpp
    core/src/serial.cpp
    runtime/device_package.cpp
    runtime/test_bench.cpp
    runtime/native_plugin.cpp
    host/input/input_manager.cpp
    host/graphics/framebuffer.cpp
    host/audio/audio_mixer.cpp
    core/src/analyzers.cpp
    core/src/machine_designer.cpp
    runtime/device_manager.cpp
    runtime/lua/lua_runtime.cpp
    cpu/w65c02/src/w65c02.cpp
)

target_include_directories(studio2_core
    PUBLIC
        core/include
        cpu/w65c02/include
        runtime/lua
        runtime
        sdk/include
        host
)

target_link_libraries(studio2_core PUBLIC nlohmann_json::nlohmann_json)
target_include_directories(studio2_core PRIVATE ${LUA_INCLUDE_DIR})
target_link_libraries(studio2_core PRIVATE ${LUA_LIBRARIES})

set(STUDIO2_DEFAULT_GAL_FILE "${CMAKE_CURRENT_SOURCE_DIR}/../../hardware/GAL/gal.pld")
set(STUDIO2_FIRMWARE_OUTPUT "${CMAKE_CURRENT_SOURCE_DIR}/../../output/firmware")
file(READ "${STUDIO2_DEFAULT_GAL_FILE}" STUDIO2_DEFAULT_GAL_SOURCE)
set(P65_DEFAULT_GAL_SOURCE "${STUDIO2_DEFAULT_GAL_SOURCE}")
configure_file(
    devices/native/src/gal_default.hpp.in
    "${CMAKE_CURRENT_BINARY_DIR}/generated/p65/gal_default.hpp"
    @ONLY
)

add_library(studio2_project65_devices STATIC
    devices/native/third_party/fatfs/ff.c
    devices/native/third_party/fatfs/ff_oem.c
    devices/native/src/board.cpp
    devices/native/src/picovga.cpp
    devices/native/src/disassembler.cpp
    devices/native/src/gal.cpp
    devices/native/src/intel_hex.cpp
    devices/native/src/machine.cpp
    devices/native/src/pga_fat_volume.cpp
    devices/native/src/pga_sd_service.cpp
    devices/native/src/prg.cpp
    devices/native/src/srecord.cpp
    devices/native/src/w65c02.cpp
)
target_include_directories(studio2_project65_devices
    PUBLIC
        devices/native/include
    PRIVATE
        devices/native/src
        devices/native/third_party/fatfs
        "${CMAKE_CURRENT_BINARY_DIR}/generated/p65"
)

if(SDL3_FOUND)
    add_library(studio2_sdl3_host STATIC host/sdl/sdl3_host.cpp)
    target_include_directories(studio2_sdl3_host PUBLIC host)
    target_link_libraries(studio2_sdl3_host PUBLIC studio2_core SDL3::SDL3)
endif()
if(BUILD_TESTING)
    add_executable(studio2_serial_terminal_model_tests tests/serial_terminal_model_test.cpp)
    add_test(NAME studio2-serial-terminal-model COMMAND studio2_serial_terminal_model_tests)
    add_executable(studio2_cpu_tests tests/cpu_test.cpp)
    target_link_libraries(studio2_cpu_tests PRIVATE studio2_core)
    add_test(NAME studio2-cpu COMMAND studio2_cpu_tests)
    add_executable(studio2_core_tests tests/core_test.cpp)
    target_link_libraries(studio2_core_tests PRIVATE studio2_core)
    add_test(NAME studio2-core COMMAND studio2_core_tests "${CMAKE_CURRENT_SOURCE_DIR}")
    add_executable(studio2_lua_tests tests/lua_test.cpp)
    target_link_libraries(studio2_lua_tests PRIVATE studio2_core)
    add_test(NAME studio2-lua COMMAND studio2_lua_tests)
    if(WIN32 AND DEFINED VCPKG_INSTALLED_DIR)
        set_tests_properties(studio2-lua PROPERTIES
            ENVIRONMENT_MODIFICATION "PATH=path_list_prepend:${VCPKG_INSTALLED_DIR}/bin")
    endif()
    add_executable(studio2_devices_tests tests/devices_test.cpp)
    target_link_libraries(studio2_devices_tests PRIVATE
        studio2_core
        studio2_project65_devices
    )
    add_test(NAME studio2-devices COMMAND studio2_devices_tests
        "${STUDIO2_FIRMWARE_OUTPUT}/APPARTUS_OS.bin"
        "${STUDIO2_FIRMWARE_OUTPUT}/MIN_ROM.bin")
    set_tests_properties(studio2-devices PROPERTIES
        WORKING_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}")
    add_executable(studio2_picovga_tests tests/picovga_atlas_test.cpp)
    target_link_libraries(studio2_picovga_tests PRIVATE studio2_project65_devices)
    add_test(NAME studio2-picovga-atlas COMMAND studio2_picovga_tests)
    add_executable(studio2_sd_service_tests tests/sd_service_test.cpp)
    target_include_directories(studio2_sd_service_tests PRIVATE devices/native/src)
    target_link_libraries(studio2_sd_service_tests PRIVATE studio2_project65_devices)
    add_test(NAME studio2-sd-service COMMAND studio2_sd_service_tests)
    add_executable(studio2_firmware_sd_tests tests/firmware_sd_test.cpp)
    target_include_directories(studio2_firmware_sd_tests PRIVATE
        devices/native/src devices/native/third_party/fatfs)
    target_link_libraries(studio2_firmware_sd_tests PRIVATE studio2_project65_devices)
    if(STUDIO2_BUILD_CLI)
        find_package(Python3 COMPONENTS Interpreter QUIET)
        if(Python3_Interpreter_FOUND)
            add_test(NAME studio2-machine-cli
                COMMAND "${Python3_EXECUTABLE}"
                    "${CMAKE_CURRENT_SOURCE_DIR}/tests/test_machine_cli.py"
                    "$<TARGET_FILE:p65studio2-cli>"
                    "${CMAKE_CURRENT_SOURCE_DIR}/boards/BigBoard-V11-2-1/machine.json")
        else()
            message(STATUS "Python3 not found; studio2-machine-cli test is unavailable")
        endif()
    endif()
    if(WIN32 AND DEFINED VCPKG_INSTALLED_DIR)
        set_tests_properties(studio2-devices PROPERTIES
            ENVIRONMENT_MODIFICATION "PATH=path_list_prepend:${VCPKG_INSTALLED_DIR}/bin")
    endif()
    if(TARGET studio2_native_led_example)
        add_executable(studio2_plugin_tests tests/native_plugin_test.cpp)
        target_link_libraries(studio2_plugin_tests PRIVATE studio2_core)
        add_test(NAME studio2-plugin COMMAND studio2_plugin_tests
            "$<TARGET_FILE:studio2_native_led_example>")
    endif()
    if(TARGET studio2_sdl3_host)
        add_executable(studio2_sdl_tests tests/sdl_test.cpp)
        target_link_libraries(studio2_sdl_tests PRIVATE studio2_sdl3_host)
        add_test(NAME studio2-sdl COMMAND studio2_sdl_tests)
    endif()
endif()

if(STUDIO2_BUILD_CLI)
    add_executable(p65studio2-cli cli/src/main.cpp)
    target_link_libraries(p65studio2-cli PRIVATE studio2_core studio2_project65_devices)
endif()

if(STUDIO2_BUILD_GUI)
    find_package(Qt6 6.4 REQUIRED COMPONENTS Widgets SerialPort Network)
    if(Qt6_FOUND)
        qt_standard_project_setup()
        qt_add_executable(p65studio2 desktop/main.cpp desktop/uploader.cpp desktop/uploader.hpp)
        target_link_libraries(p65studio2 PRIVATE
            studio2_core
            studio2_project65_devices
            Qt6::Widgets
            Qt6::SerialPort
            Qt6::Network
        )
        target_compile_definitions(p65studio2 PRIVATE
            STUDIO2_SOURCE_DIR="${CMAKE_CURRENT_SOURCE_DIR}"
            STUDIO2_FIRMWARE_OUTPUT="${STUDIO2_FIRMWARE_OUTPUT}"
        )
        install(TARGETS p65studio2 RUNTIME DESTINATION bin)
        qt_generate_deploy_app_script(
            TARGET p65studio2
            OUTPUT_SCRIPT studio2_deploy_script
            NO_UNSUPPORTED_PLATFORM_ERROR
        )
        install(SCRIPT "${studio2_deploy_script}")
        if(WIN32 AND DEFINED VCPKG_INSTALLED_DIR)
            install(CODE "
                file(GET_RUNTIME_DEPENDENCIES
                    RESOLVED_DEPENDENCIES_VAR studio2_runtime_dependencies
                    UNRESOLVED_DEPENDENCIES_VAR studio2_unresolved_dependencies
                    EXECUTABLES \"$<TARGET_FILE:p65studio2>\"
                    PRE_EXCLUDE_REGEXES \"^api-ms-\" \"^ext-ms-\"
                    POST_EXCLUDE_REGEXES \".*[Ww][Ii][Nn][Dd][Oo][Ww][Ss].*\"
                )
                foreach(studio2_dependency IN LISTS studio2_runtime_dependencies)
                    file(INSTALL
                        DESTINATION \"\${CMAKE_INSTALL_PREFIX}/bin\"
                        TYPE SHARED_LIBRARY
                        FILES \"\${studio2_dependency}\"
                    )
                endforeach()
            ")
        endif()
        install(DIRECTORY boards/
            DESTINATION share/project65studio2/boards
        )
        install(DIRECTORY runtime/lua/
            DESTINATION share/project65studio2/runtime/lua
        )
        qt_add_executable(studio2_qt_smoke tests/qt_smoke.cpp)
        target_link_libraries(studio2_qt_smoke PRIVATE Qt6::Widgets)
        if(BUILD_TESTING)
            qt_add_executable(studio2_uploader_tests
                tests/uploader_test.cpp desktop/uploader.cpp desktop/uploader.hpp)
            target_include_directories(studio2_uploader_tests PRIVATE desktop)
            target_link_libraries(studio2_uploader_tests PRIVATE
                studio2_project65_devices Qt6::Widgets Qt6::SerialPort Qt6::Network)
            add_test(NAME studio2-uploader COMMAND studio2_uploader_tests)
            set_tests_properties(studio2-uploader PROPERTIES
                ENVIRONMENT "QT_QPA_PLATFORM=offscreen")
            qt_add_executable(studio2_terminal_tests
                tests/terminal_test.cpp desktop/uploader.cpp desktop/uploader.hpp)
            target_link_libraries(studio2_terminal_tests PRIVATE
                studio2_core studio2_project65_devices
                Qt6::Widgets Qt6::SerialPort Qt6::Network)
            target_compile_definitions(studio2_terminal_tests PRIVATE
                STUDIO2_SOURCE_DIR="${CMAKE_CURRENT_SOURCE_DIR}"
                STUDIO2_FIRMWARE_OUTPUT="${STUDIO2_FIRMWARE_OUTPUT}")
            add_test(NAME studio2-terminal COMMAND studio2_terminal_tests)
            set_tests_properties(studio2-terminal PROPERTIES
                ENVIRONMENT "QT_QPA_PLATFORM=offscreen")
            if(EXISTS "${STUDIO2_FIRMWARE_OUTPUT}/APPARTUS_OS.bin")
                add_test(NAME studio2-uploader-firmware COMMAND studio2_uploader_tests
                    "${STUDIO2_FIRMWARE_OUTPUT}/APPARTUS_OS.bin")
                set_tests_properties(studio2-uploader-firmware PROPERTIES
                    ENVIRONMENT "QT_QPA_PLATFORM=offscreen")
            endif()
        endif()
    else()
        message(STATUS "Qt 6 Widgets, SerialPort and Network are required for Studio2 desktop")
    endif()
endif()
