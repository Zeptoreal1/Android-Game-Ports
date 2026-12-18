cmake_minimum_required(VERSION 3.21)
set(CMAKE_CXX_STANDARD 23)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_VISIBILITY_PRESET hidden)

project(Axiom VERSION 0.1.0)

file(GLOB_RECURSE AXIOM_SOURCES CONFIGURE_DEPENDS src/*.cpp)
add_library(${PROJECT_NAME} SHARED ${AXIOM_SOURCES})

if (NOT DEFINED ENV{GEODE_SDK})
    message(FATAL_ERROR "Unable to find Geode SDK! Please define GEODE_SDK environment variable to point to Geode")
else()
    message(STATUS "Found Geode: $ENV{GEODE_SDK}")
endif()

add_subdirectory($ENV{GEODE_SDK} ${CMAKE_CURRENT_BINARY_DIR}/geode)

if (ANDROID)
    # No -march above armv8-a: the mod must also load on older ARM64 phones.
    # NEON is baseline on arm64, so no extra flag is needed for it.
    target_compile_options(${PROJECT_NAME} PRIVATE -O2 -fno-strict-aliasing)
    target_link_libraries(${PROJECT_NAME} android dl)
endif()

setup_geode_mod(${PROJECT_NAME})
