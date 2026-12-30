cmake_minimum_required(VERSION 3.16)
project(scribe_media LANGUAGES CXX)

set(ffroot "${CMAKE_CURRENT_SOURCE_DIR}/ffmpeg")
if(NOT EXISTS "${ffroot}/lib/libavformat.a")
    message(FATAL_ERROR "Build FFmpeg with MSYS2 bash scripts/media/build.sh first")
endif()

add_library(scribe_media STATIC audio.cpp cache.cpp)
set_target_properties(scribe_media PROPERTIES POSITION_INDEPENDENT_CODE ON)
target_compile_features(scribe_media PUBLIC cxx_std_17)
target_include_directories(scribe_media PUBLIC "${CMAKE_CURRENT_SOURCE_DIR}/.." PRIVATE "${ffroot}/include")
target_link_libraries(scribe_media PUBLIC
    "${ffroot}/lib/libavformat.a"
    "${ffroot}/lib/libavcodec.a"
    "${ffroot}/lib/libswresample.a"
    "${ffroot}/lib/libavutil.a"
    z m)
