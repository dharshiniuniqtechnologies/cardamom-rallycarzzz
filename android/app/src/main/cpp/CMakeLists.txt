cmake_minimum_required(VERSION 3.4.1)
project(opencv_engine)

# ── OpenCV SDK path ─────────────────────────────────────────────────────────
# CMakeLists.txt lives at  android/app/src/main/cpp/
# OpenCV SDK is at         android/OpenCV-android-sdk/
set(OpenCV_DIR "${CMAKE_SOURCE_DIR}/../../../../OpenCV-android-sdk/sdk/native/jni")
find_package(OpenCV REQUIRED core imgproc photo imgcodecs)
# ── Shared library ───────────────────────────────────────────────────────────
add_library(
    opencv_engine
    SHARED
    opencv_engine.cpp
)

# Export all symbols so Dart FFI can look them up
target_compile_options(opencv_engine PRIVATE -fvisibility=default)

target_include_directories(opencv_engine PRIVATE
    ${OpenCV_INCLUDE_DIRS}
)

target_link_libraries(
    opencv_engine
    ${OpenCV_LIBS}
    android
    log
)
