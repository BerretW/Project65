cmake_minimum_required(VERSION 3.22)
project(Project65Studio VERSION 0.1.0 LANGUAGES C CXX)

option(P65_BUILD_GUI "Build the Qt 6 desktop debugger" ON)
option(P65_CPU_ONLY "Build the standalone C++ CPU and its tests only" OFF)
set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)
include(CTest)
add_library(p65cpu STATIC src/w65c02.cpp)
target_include_directories(p65cpu PUBLIC include)
if(BUILD_TESTING)
    add_executable(p65cpu-tests tests/w65c02_test.cpp)
    target_link_libraries(p65cpu-tests PRIVATE p65cpu)
    add_test(NAME cpp-cpu COMMAND p65cpu-tests)
endif()
if(P65_CPU_ONLY)
    return()
endif()

set(P65_DEFAULT_GAL_FILE "${CMAKE_CURRENT_SOURCE_DIR}/../../hardware/GAL/gal.pld")
set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${P65_DEFAULT_GAL_FILE}")
file(READ "${P65_DEFAULT_GAL_FILE}" P65_DEFAULT_GAL_SOURCE)
file(MAKE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/generated/p65")
configure_file(src/gal_default.hpp.in
    "${CMAKE_CURRENT_BINARY_DIR}/generated/p65/gal_default.hpp" @ONLY)

add_library(EmulatorCore STATIC
    src/board.cpp src/gal.cpp src/machine.cpp src/disassembler.cpp
    src/intel_hex.cpp src/prg.cpp src/srecord.cpp src/p65_image.cpp src/fdc.cpp
    ../Studio2/devices/native/src/picovga.cpp
    ../Studio2/devices/native/src/pga_fat_volume.cpp
    ../Studio2/devices/native/src/pga_sd_service.cpp
    ../Studio2/devices/native/third_party/fatfs/ff.c
    ../Studio2/devices/native/third_party/fatfs/ff_oem.c
)
target_include_directories(EmulatorCore
    PUBLIC include ../Studio2/devices/native/include
    PRIVATE src
        ../Studio2/devices/native/src
        ../Studio2/devices/native/third_party/fatfs
        "${CMAKE_CURRENT_BINARY_DIR}/generated/p65"
)
target_link_libraries(EmulatorCore PUBLIC p65cpu)

add_executable(p65studio-cli src/cli.cpp src/cli_session.cpp)
target_link_libraries(p65studio-cli PRIVATE EmulatorCore)

if(P65_BUILD_GUI)
    find_package(Qt6 6.4 REQUIRED COMPONENTS Widgets SerialPort Network)
    qt_standard_project_setup()
    qt_add_executable(p65studio src/desktop.cpp src/uploader.cpp src/uploader.hpp)
    target_link_libraries(p65studio PRIVATE EmulatorCore Qt6::Widgets Qt6::SerialPort Qt6::Network)
endif()

if(BUILD_TESTING)
    add_executable(p65picovga-tests ../Studio2/tests/picovga_atlas_test.cpp)
    target_link_libraries(p65picovga-tests PRIVATE EmulatorCore)
    add_test(NAME picovga-atlas COMMAND p65picovga-tests)
    add_executable(p65board-tests tests/board_test.cpp)
    target_include_directories(p65board-tests PRIVATE
        ../Studio2/devices/native/src
        ../Studio2/devices/native/third_party/fatfs
    )
    target_link_libraries(p65board-tests PRIVATE EmulatorCore)
    add_test(NAME board COMMAND p65board-tests)
    add_executable(p65core-tests tests/machine_test.cpp)
    target_link_libraries(p65core-tests PRIVATE EmulatorCore)
    add_test(NAME machine COMMAND p65core-tests)
    add_executable(p65loader-tests tests/program_loader_test.cpp)
    target_link_libraries(p65loader-tests PRIVATE EmulatorCore)
    add_test(NAME program-loaders COMMAND p65loader-tests)
    add_executable(p65cli-tests tests/cli_test.cpp src/cli_session.cpp)
    target_include_directories(p65cli-tests PRIVATE src)
    target_link_libraries(p65cli-tests PRIVATE EmulatorCore)
    add_test(NAME cli COMMAND p65cli-tests)
    if(P65_BUILD_GUI)
        qt_add_executable(p65desktop-tests src/desktop.cpp src/uploader.cpp src/uploader.hpp)
        target_compile_definitions(p65desktop-tests PRIVATE P65_STUDIO_TEST)
        target_link_libraries(p65desktop-tests PRIVATE EmulatorCore Qt6::Widgets Qt6::SerialPort Qt6::Network)
        add_test(NAME desktop COMMAND p65desktop-tests)
        qt_add_executable(p65uploader-tests tests/uploader_test.cpp src/uploader.cpp src/uploader.hpp)
        target_include_directories(p65uploader-tests PRIVATE src)
        target_link_libraries(p65uploader-tests PRIVATE EmulatorCore Qt6::Widgets Qt6::SerialPort Qt6::Network)
        add_test(NAME uploader COMMAND p65uploader-tests)
        set_tests_properties(desktop PROPERTIES ENVIRONMENT "QT_QPA_PLATFORM=offscreen")
        set_tests_properties(uploader PROPERTIES ENVIRONMENT "QT_QPA_PLATFORM=offscreen")
        if(WIN32)
            set_tests_properties(desktop PROPERTIES ENVIRONMENT_MODIFICATION
                "PATH=path_list_prepend:$<TARGET_FILE_DIR:Qt6::Core>;QT_QPA_PLATFORM_PLUGIN_PATH=set:$<TARGET_FILE_DIR:Qt6::Core>/../plugins/platforms")
            set_tests_properties(uploader PROPERTIES ENVIRONMENT_MODIFICATION
                "PATH=path_list_prepend:$<TARGET_FILE_DIR:Qt6::Core>;QT_QPA_PLATFORM_PLUGIN_PATH=set:$<TARGET_FILE_DIR:Qt6::Core>/../plugins/platforms")
        endif()
    endif()
endif()
