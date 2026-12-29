cmake_minimum_required(VERSION 3.22)
project(webp_jni C)
include(FetchContent)
foreach(o ANIM_UTILS CWEBP DWEBP GIF2WEBP IMG2WEBP VWEBP WEBPINFO WEBPMUX EXTRAS)
  set(WEBP_BUILD_${o} OFF CACHE BOOL "" FORCE)
endforeach()
set(WEBP_BUILD_LIBWEBPMUX ON CACHE BOOL "" FORCE)
set(BUILD_SHARED_LIBS OFF CACHE BOOL "" FORCE)
FetchContent_Declare(webp
  GIT_REPOSITORY https://chromium.googlesource.com/webm/libwebp
  GIT_TAG 4fa21912338357f89e4fd51cf2368325b59e9bd9)  # v1.6.0
FetchContent_Declare(opus
  GIT_REPOSITORY https://github.com/xiph/opus
  GIT_TAG 22244de5a79bd1d6d623c32e72bf1954b56235be)  # v1.6.1
FetchContent_MakeAvailable(webp opus)
add_library(webp_jni SHARED webp_jni.c opus_jni.c)
target_include_directories(webp_jni PRIVATE ${webp_SOURCE_DIR}/src)
# 16 KB: lo exigen los celulares nuevos
target_link_options(webp_jni PRIVATE -Wl,-z,max-page-size=16384)
target_link_libraries(webp_jni libwebpmux webp opus jnigraphics)
