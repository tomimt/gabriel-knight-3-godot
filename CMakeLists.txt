cmake_minimum_required(VERSION 3.17)
project(gk3_port_native_tools LANGUAGES C CXX)

# Optional hint for local development; can be overridden by cache or preset.
if(NOT DEFINED GENGINE_ROOT OR GENGINE_ROOT STREQUAL "")
    set(GENGINE_ROOT "D:/stuff/gengine-master" CACHE PATH "Path to the G-Engine repository")
endif()

add_subdirectory(native)
