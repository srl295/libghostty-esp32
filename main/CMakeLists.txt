idf_component_register(REQUIRES esp_driver_gpio esp_driver_spi esp_rom esp_timer freertos log)

find_program(ZIG_BIN zig REQUIRED)

set(ZIG_APP_OBJ ${CMAKE_CURRENT_BINARY_DIR}/app.o)
set(ZIG_SOURCES
    ${CMAKE_SOURCE_DIR}/build.zig
    ${CMAKE_SOURCE_DIR}/build.zig.zon
    ${CMAKE_SOURCE_DIR}/src/main.zig
    ${CMAKE_SOURCE_DIR}/src/epaper.zig
    ${CMAKE_SOURCE_DIR}/src/font8x8.zig
    ${CMAKE_SOURCE_DIR}/src/ghostty_vt.zig
    ${CMAKE_SOURCE_DIR}/src/idf.zig
)

add_custom_command(
    OUTPUT ${ZIG_APP_OBJ}
    COMMAND ${CMAKE_COMMAND} -E env
        ZIG_GLOBAL_CACHE_DIR=${CMAKE_BINARY_DIR}/zig-cache
        ${ZIG_BIN} build
        --build-file ${CMAKE_SOURCE_DIR}/build.zig
        -Doptimize=ReleaseSafe
        -Dtarget=xtensa-freestanding-none
        -Dcpu=esp32s3
        --prefix ${CMAKE_CURRENT_BINARY_DIR}
        --cache-dir ${CMAKE_BINARY_DIR}/zig-cache
    DEPENDS ${ZIG_SOURCES}
    WORKING_DIRECTORY ${CMAKE_SOURCE_DIR}
    COMMENT "Compiling Zig app for xtensa-esp32s3"
    VERBATIM
)

add_custom_target(zig_app DEPENDS ${ZIG_APP_OBJ})
add_dependencies(${COMPONENT_LIB} zig_app)
target_link_libraries(${COMPONENT_LIB} INTERFACE ${ZIG_APP_OBJ})
