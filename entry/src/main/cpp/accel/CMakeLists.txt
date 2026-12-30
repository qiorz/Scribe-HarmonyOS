cmake_minimum_required(VERSION 3.16)
project(scribe_accel LANGUAGES CXX)

add_library(scribe_accel STATIC test.cpp)
set_target_properties(scribe_accel PROPERTIES POSITION_INDEPENDENT_CODE ON)
target_compile_features(scribe_accel PUBLIC cxx_std_17)
target_include_directories(scribe_accel PUBLIC "${CMAKE_CURRENT_SOURCE_DIR}/..")
# Optional NNRT libraries are resolved at runtime: missing support must not block app startup.
target_link_libraries(scribe_accel PRIVATE dl)
