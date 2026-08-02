cmake_minimum_required(VERSION 3.17)
project(gk3_lzo_bridge LANGUAGES C CXX)

set(GENGINE_ROOT "" CACHE PATH "Path to the G-Engine repository")
if(NOT EXISTS "${GENGINE_ROOT}/Libraries/minilzo/minilzo.c")
    message(FATAL_ERROR "Set GENGINE_ROOT to the gengine-master directory")
endif()

add_executable(gk3_lzo_extract
    lzo_extract.cpp
    "${GENGINE_ROOT}/Libraries/minilzo/minilzo.c"
)
target_include_directories(gk3_lzo_extract PRIVATE
    "${GENGINE_ROOT}/Libraries/minilzo"
)
set_target_properties(gk3_lzo_extract PROPERTIES CXX_STANDARD 17 CXX_STANDARD_REQUIRED ON)