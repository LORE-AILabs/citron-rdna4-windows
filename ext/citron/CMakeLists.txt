cmake_minimum_required(VERSION 3.18)
project(citron_native LANGUAGES C CXX)

# Honor the running Ruby's configured include paths and cache explicit overrides.
find_path(RUBY_HEADER_DIR ruby.h HINTS "${RUBY_HEADER_HINT}" NO_DEFAULT_PATH REQUIRED)
find_path(RUBY_ARCH_HEADER_DIR ruby/config.h HINTS "${RUBY_ARCH_HEADER_HINT}" NO_DEFAULT_PATH REQUIRED)

get_filename_component(root "${CMAKE_CURRENT_SOURCE_DIR}/../.." ABSOLUTE)
set(llama_src "${root}/deps/llama.cpp")
set(BUILD_SHARED_LIBS OFF)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)
set(GGML_BACKEND_DL OFF)
add_subdirectory("${llama_src}" llama EXCLUDE_FROM_ALL)
find_package(Vulkan REQUIRED)
find_package(OpenMP REQUIRED COMPONENTS C)

add_library(citron_native MODULE bindings.c compute.c weights.c vocab.c
    "${root}/src/compute.c" "${root}/src/compact.c" "${root}/src/weights.c")
set_target_properties(citron_native PROPERTIES LINKER_LANGUAGE CXX)
target_include_directories(citron_native PRIVATE "${root}/src" "${llama_src}/ggml/src"
    "${RUBY_HEADER_DIR}" "${RUBY_ARCH_HEADER_DIR}")
target_link_libraries(citron_native PRIVATE llama ggml Vulkan::Vulkan OpenMP::OpenMP_C)
set_target_properties(citron_native PROPERTIES PREFIX "" SUFFIX ".${RUBY_DLEXT}"
    LIBRARY_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}")
if(WIN32)
    # A Windows DLL cannot leave Ruby symbols undefined the way an ELF
    # extension can; link the running Ruby's import library explicitly.
    execute_process(COMMAND ruby -rrbconfig -e "print RbConfig::CONFIG['libdir']"
        OUTPUT_VARIABLE RUBY_LIBDIR)
    execute_process(COMMAND ruby -rrbconfig -e "print RbConfig::CONFIG['LIBRUBYARG_SHARED']"
        OUTPUT_VARIABLE RUBY_LIBARG)
    string(REGEX REPLACE "^-l" "" RUBY_LIBNAME "${RUBY_LIBARG}")
    find_library(RUBY_IMPORT_LIB NAMES "${RUBY_LIBNAME}" PATHS "${RUBY_LIBDIR}" NO_DEFAULT_PATH REQUIRED)
    target_link_libraries(citron_native PRIVATE "${RUBY_IMPORT_LIB}")
endif()
if(CMAKE_SYSTEM_NAME STREQUAL "Linux")
    target_link_options(citron_native PRIVATE "LINKER:--exclude-libs,ALL")
endif()
