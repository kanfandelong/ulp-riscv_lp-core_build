# =============================================================================
#  ULP RISC-V / LP core firmware - CMake + Ninja
#
#  All SDK knowledge is taken from the trimmed SDK tree, nothing is duplicated
#  in this project:
#
#    component include dirs / requirements
#        <- idf_component_register() / target_include_directories() in
#           sdk/<version>/*/CMakeLists.txt (cmake/scan_components.cmake)
#    ULP core sources, linker scripts, link options, mapgen rules
#        <- sdk/<version>/ulp/cmake/IDFULPProject.cmake
#           (cmake/sdk_ulp_project.cmake)
#    CONFIG_* symbols
#        <- sdkconfig.defaults + chip overrides
#           (cmake/gen_sdkconfig.cmake)
#
#  Quick start:
#      cmake -S . -B build -G Ninja -DULP_CHIP=esp32s3 -DULP_SDK_VERSION=v6.1.1
#      cmake --build build
#
#  or simply:  build.bat   (cmd)  /  .\build.ps1   (PowerShell)
# =============================================================================

cmake_minimum_required(VERSION 3.22)

# -----------------------------------------------------------------------------
# Configuration knobs
# -----------------------------------------------------------------------------
set(ULP_CHIP "esp32s3" CACHE STRING
    "Target chip, e.g. esp32s3, esp32s2, esp32p4 (must exist below sdk/<version>/soc/)")
set(ULP_SDK_VERSION "V6" CACHE STRING
    "SDK version: a major version such as V6 / V5 (newest matching tree below sdk/) or an exact directory such as v6.1.1")
set(ULP_APP_NAME "ulp-riscv" CACHE STRING
    "Base name of the generated elf/bin/map/sym/header/linker-script")
set(ULP_HW_VERSION "" CACHE STRING
    "ESP32-P4 chip revision (1 or 3); ignored for the other chips")
set(ULP_ULP_TYPE "" CACHE STRING
    "ULP flavour: riscv or lp_core (empty: derived from the chip)")
set(ULP_TOOLCHAIN_BIN "" CACHE PATH
    "Directory containing riscv32-esp-elf-gcc (empty: auto detect)")
set(ULP_SDKCONFIG_FILE "" CACHE FILEPATH
    "sdkconfig to inherit, e.g. the main ESP-IDF project's. Empty: ./sdkconfig or ./sdkconfig.h.defaults")
set(ULP_APP_SOURCE_DIR "${CMAKE_CURRENT_LIST_DIR}/src" CACHE PATH
    "Directory holding the ULP application sources (default: <project>/src)")
# an empty value (e.g. -DULP_APP_SOURCE_DIR= from a wrapper) means "use the default"
if(NOT ULP_APP_SOURCE_DIR)
  set(ULP_APP_SOURCE_DIR "${CMAKE_CURRENT_LIST_DIR}/src")
endif()
set(ULP_VAR_PREFIX "ulp_" CACHE STRING
    "Symbol prefix written into the generated export header")
set(ULP_EXTRA_COMPILE_FLAGS "" CACHE STRING
    "Additional compiler flags appended to the ULP build")
set(ULP_EXTRA_LINK_FLAGS "" CACHE STRING
    "Additional linker flags appended to the ULP build")
option(ULP_COPY_COMPILE_COMMANDS
    "Also write compile_commands.json into the project root" ON)

if(NOT DEFINED CMAKE_EXPORT_COMPILE_COMMANDS)
  set(CMAKE_EXPORT_COMPILE_COMMANDS ON)
endif()

if(NOT ULP_APP_NAME)
  message(FATAL_ERROR "ULP_APP_NAME must not be empty")
endif()

# The cross toolchain has to be known before project().
include("${CMAKE_CURRENT_LIST_DIR}/cmake/toolchain.cmake")

project(${ULP_APP_NAME} LANGUAGES C ASM)

# Relay multi-line output of the helper scripts through message(STATUS).
function(_ulp_print_status text)
  if(NOT text)
    return()
  endif()
  string(REPLACE ";" "\\;" text "${text}")
  string(REPLACE "\n" ";" lines "${text}")
  foreach(line IN LISTS lines)
    if(line)
      # the helper scripts emit their own message(STATUS) prefix already
      # (CMake regular expressions do not support {n,m} quantifiers)
      string(REGEX REPLACE "^-+ ?" "" line "${line}")
      message(STATUS "${line}")
    endif()
  endforeach()
endfunction()

if(NOT ULP_PYTHON_EXECUTABLE)
  message(FATAL_ERROR
    "No Python 3 interpreter found (needed by esp32ulp_mapgen.py). "
    "Install Python 3 or pass -DULP_PYTHON_EXECUTABLE=<path>.")
endif()

string(TOUPPER "${ULP_CHIP}" ULP_CHIP_UPPER)

# -----------------------------------------------------------------------------
# Resolve the SDK tree: a concrete directory name ("v6.1.1") or a major version
# ("V6", "V5"), in which case the newest matching tree below sdk/ is used.
# -----------------------------------------------------------------------------
set(ULP_SDK_ROOT "${PROJECT_SOURCE_DIR}/sdk/${ULP_SDK_VERSION}")
if(IS_DIRECTORY "${ULP_SDK_ROOT}")
  get_filename_component(ULP_SDK_DIR_NAME "${ULP_SDK_ROOT}" NAME)
else()
  string(REGEX REPLACE "^[vV]" "" _ulp_sdk_major "${ULP_SDK_VERSION}")
  if(NOT _ulp_sdk_major MATCHES "^[0-9]+$")
    message(FATAL_ERROR
      "ULP_SDK_VERSION '${ULP_SDK_VERSION}' is neither a directory below sdk/ "
      "nor a major version such as V6")
  endif()

  file(GLOB _ulp_sdk_dirs LIST_DIRECTORIES true
       "${PROJECT_SOURCE_DIR}/sdk/v${_ulp_sdk_major}.*")
  set(_ulp_sdk_best "")
  set(_ulp_sdk_best_key -1)
  foreach(_dir IN LISTS _ulp_sdk_dirs)
    get_filename_component(_dir_name "${_dir}" NAME)
    # only "v<major>.<minor>.<patch>" trees are candidates
    if(_dir_name MATCHES "^v${_ulp_sdk_major}\\.([0-9]+)\\.([0-9]+)$")
      math(EXPR _key "${_ulp_sdk_major} * 100000 + ${CMAKE_MATCH_1} * 1000 + ${CMAKE_MATCH_2}")
      if(_key GREATER _ulp_sdk_best_key)
        set(_ulp_sdk_best_key ${_key})
        set(_ulp_sdk_best "${_dir}")
      endif()
    endif()
  endforeach()

  if(NOT _ulp_sdk_best)
    file(GLOB _ulp_sdk_available LIST_DIRECTORIES true "${PROJECT_SOURCE_DIR}/sdk/*")
    set(_ulp_sdk_available_names "")
    foreach(_dir IN LISTS _ulp_sdk_available)
      get_filename_component(_dir_name "${_dir}" NAME)
      list(APPEND _ulp_sdk_available_names "${_dir_name}")
    endforeach()
    message(FATAL_ERROR
      "no SDK tree matches '${ULP_SDK_VERSION}'; available: ${_ulp_sdk_available_names}")
  endif()

  set(ULP_SDK_ROOT "${_ulp_sdk_best}")
  get_filename_component(ULP_SDK_DIR_NAME "${ULP_SDK_ROOT}" NAME)
  message(STATUS "SDK resolution : ${ULP_SDK_VERSION} -> ${ULP_SDK_DIR_NAME}")
endif()

# -----------------------------------------------------------------------------
# ULP flavour (determines which part of the SDK is used)
# -----------------------------------------------------------------------------
set(_ulp_riscv_chips esp32s2 esp32s3)
set(_ulp_lp_core_chips esp32c6 esp32h2 esp32p4 esp32c5 esp32c61 esp32s31)

if(ULP_ULP_TYPE)
  set(_ulp_type "${ULP_ULP_TYPE}")
elseif(ULP_CHIP IN_LIST _ulp_riscv_chips)
  set(_ulp_type "riscv")
elseif(ULP_CHIP IN_LIST _ulp_lp_core_chips)
  set(_ulp_type "lp_core")
else()
  message(WARNING "Unknown ULP type for chip '${ULP_CHIP}', assuming riscv")
  set(_ulp_type "riscv")
endif()

if(NOT _ulp_type MATCHES "^(riscv|lp_core)$")
  message(FATAL_ERROR "ULP_ULP_TYPE must be 'riscv' or 'lp_core', got '${_ulp_type}'")
endif()

message(STATUS "Target         : ${ULP_CHIP} (${_ulp_type}), SDK ${ULP_SDK_DIR_NAME}")

# -----------------------------------------------------------------------------
# CONFIG_* symbols -> <build>/sdkconfig.h + <build>/sdkconfig.cmake
# -----------------------------------------------------------------------------
set(SDKCONFIG_HEADER "${CMAKE_BINARY_DIR}/sdkconfig.h")
set(SDKCONFIG_CMAKE "${CMAKE_BINARY_DIR}/sdkconfig.cmake")

set(_ulp_cfg_args
  "${CMAKE_COMMAND}"
  "-DPROJECT_ROOT=${PROJECT_SOURCE_DIR}"
  "-DCHIP=${ULP_CHIP}"
  "-DULP_TYPE=${_ulp_type}"
  "-DHW_VERSION=${ULP_HW_VERSION}"
  "-DSDK_VERSION=${ULP_SDK_DIR_NAME}"
  "-DOUT_DIR=${CMAKE_BINARY_DIR}")
if(ULP_SDKCONFIG_FILE)
  list(APPEND _ulp_cfg_args "-DSDKCONFIG_FILE=${ULP_SDKCONFIG_FILE}")
endif()
list(APPEND _ulp_cfg_args -P "${PROJECT_SOURCE_DIR}/cmake/gen_sdkconfig.cmake")

execute_process(
  COMMAND ${_ulp_cfg_args}
  RESULT_VARIABLE _ulp_cfg_result
  OUTPUT_VARIABLE _ulp_cfg_output
  ERROR_VARIABLE _ulp_cfg_error)

_ulp_print_status("${_ulp_cfg_output}")
if(NOT _ulp_cfg_result EQUAL 0)
  message(FATAL_ERROR "sdkconfig generation failed:\n${_ulp_cfg_output}\n${_ulp_cfg_error}")
endif()

include("${SDKCONFIG_CMAKE}")

# -----------------------------------------------------------------------------
# Component graph of the trimmed SDK -> COMPONENT_INCLUDES
# -----------------------------------------------------------------------------
set(ULP_COMPONENT_CMAKE "${CMAKE_BINARY_DIR}/generated/components.cmake")

execute_process(
  COMMAND "${CMAKE_COMMAND}"
          "-DSDK_ROOT=${ULP_SDK_ROOT}"
          "-DCHIP=${ULP_CHIP}"
          "-DCONFIG_CMAKE=${SDKCONFIG_CMAKE}"
          "-DOUT=${ULP_COMPONENT_CMAKE}"
          -P "${PROJECT_SOURCE_DIR}/cmake/scan_components.cmake"
  RESULT_VARIABLE _ulp_comp_result
  OUTPUT_VARIABLE _ulp_comp_output
  ERROR_VARIABLE _ulp_comp_error)

_ulp_print_status("${_ulp_comp_output}")
if(NOT _ulp_comp_result EQUAL 0)
  message(FATAL_ERROR "component scan failed:\n${_ulp_comp_output}\n${_ulp_comp_error}")
endif()

include("${ULP_COMPONENT_CMAKE}")

# Project owned include directories, in addition to the ones from the components.
# The build directory holds sdkconfig.h; older IDF releases do not add it to the
# include path themselves.
foreach(_ulp_extra_include IN ITEMS
    "${CMAKE_BINARY_DIR}"
    "${PROJECT_SOURCE_DIR}/include"
    "${ULP_APP_SOURCE_DIR}")
  if(IS_DIRECTORY "${_ulp_extra_include}" AND NOT _ulp_extra_include IN_LIST COMPONENT_INCLUDES)
    list(APPEND COMPONENT_INCLUDES "${_ulp_extra_include}")
  endif()
endforeach()

# -----------------------------------------------------------------------------
# Application sources (everything below ULP_APP_SOURCE_DIR, no list to maintain)
# -----------------------------------------------------------------------------
file(GLOB_RECURSE ULP_APP_SOURCES CONFIGURE_DEPENDS
     "${ULP_APP_SOURCE_DIR}/*.c"
     "${ULP_APP_SOURCE_DIR}/*.S"
     "${ULP_APP_SOURCE_DIR}/*.s")
list(LENGTH ULP_APP_SOURCES _ulp_app_source_count)
if(_ulp_app_source_count EQUAL 0)
  message(WARNING "No .c/.S/.s source file found below ${ULP_APP_SOURCE_DIR}")
endif()

# -----------------------------------------------------------------------------
# Architecture flags of the ULP core, as configured by the SDK itself
# -----------------------------------------------------------------------------
if(_ulp_type STREQUAL "riscv")
  set(_ulp_sdk_toolchain "${ULP_SDK_ROOT}/ulp/cmake/toolchain-ulp-riscv.cmake")
  set(_ulp_march "rv32imc_zicsr_zifencei")
else()
  set(_ulp_sdk_toolchain "${ULP_SDK_ROOT}/ulp/cmake/toolchain-lp-core-riscv.cmake")
  set(_ulp_march "rv32imac_zicsr_zifencei_zaamo_zalrsc")
endif()
if(EXISTS "${_ulp_sdk_toolchain}")
  file(STRINGS "${_ulp_sdk_toolchain}" _ulp_toolchain_lines REGEX "CMAKE_C_FLAGS")
  string(REGEX MATCH "-march=[A-Za-z0-9_]+" _ulp_march_option "${_ulp_toolchain_lines}")
  if(_ulp_march_option)
    string(REPLACE "-march=" "" _ulp_march "${_ulp_march_option}")
  endif()
endif()

# -----------------------------------------------------------------------------
# Firmware target
# -----------------------------------------------------------------------------
set(PYTHON "${ULP_PYTHON_EXECUTABLE}")
set(COMPONENT_DIR "${PROJECT_SOURCE_DIR}")
set(IDF_TARGET "${ULP_CHIP}")
set(CMAKE_EXECUTABLE_SUFFIX ".elf")

include("${PROJECT_SOURCE_DIR}/cmake/sdk_ulp_project.cmake")

add_executable(${ULP_APP_NAME} ${ULP_APP_SOURCES})

target_compile_options(${ULP_APP_NAME} PRIVATE
  -march=${_ulp_march}
  -mdiv
  -Os
  -fdata-sections
  -ffunction-sections
  -nostdlib
  -std=gnu11
  ${ULP_EXTRA_COMPILE_FLAGS})

target_link_options(${ULP_APP_NAME} PRIVATE
  -march=${_ulp_march}
  "-Wl,--undefined=reset_vector"
  "-Wl,-e,reset_vector"
  ${ULP_EXTRA_LINK_FLAGS})

# Adds the ULP core sources, pre-processes the linker script and applies the
# link options the SDK considers mandatory for this ULP flavour.
ulp_apply_default_options(${ULP_APP_NAME})
ulp_apply_default_sources(${ULP_APP_NAME})

# .bin / .sym / exported .h + .ld, again exactly as the SDK defines them.
ulp_add_build_binary_targets(${ULP_APP_NAME} PREFIX "${ULP_VAR_PREFIX}")

set(_ulp_elf "${CMAKE_BINARY_DIR}/${ULP_APP_NAME}.elf")
set(_ulp_map "${CMAKE_BINARY_DIR}/${ULP_APP_NAME}.map")
set(_ulp_bin "${CMAKE_BINARY_DIR}/${ULP_APP_NAME}.bin")
set(_ulp_sym "${CMAKE_BINARY_DIR}/${ULP_APP_NAME}.sym")
set(_ulp_export_h "${CMAKE_BINARY_DIR}/${ULP_APP_NAME}.h")
set(_ulp_export_ld "${CMAKE_BINARY_DIR}/${ULP_APP_NAME}.ld")

# -----------------------------------------------------------------------------
# RAM usage report, always the last step of a build
# -----------------------------------------------------------------------------
set(_ulp_ram_stamp "${CMAKE_BINARY_DIR}/ram_usage.stamp")
add_custom_command(
  OUTPUT "${_ulp_ram_stamp}"
  COMMAND "${CMAKE_COMMAND}"
          "-DBIN=${_ulp_bin}"
          "-DCONFIG_HEADER=${SDKCONFIG_HEADER}"
          -P "${PROJECT_SOURCE_DIR}/cmake/ram_usage.cmake"
  COMMAND "${CMAKE_COMMAND}" -E touch "${_ulp_ram_stamp}"
  DEPENDS "${_ulp_bin}" "${_ulp_export_h}" "${_ulp_export_ld}"
  COMMENT "Checking RAM usage"
  VERBATIM)

add_custom_target(ulp_artifacts ALL
  DEPENDS "${_ulp_sym}" "${_ulp_bin}" "${_ulp_export_h}" "${_ulp_export_ld}"
          "${_ulp_ram_stamp}")

set_property(TARGET ${ULP_APP_NAME} APPEND PROPERTY ADDITIONAL_CLEAN_FILES
             "${_ulp_map}" "${_ulp_ram_stamp}")

if(ULP_COPY_COMPILE_COMMANDS AND CMAKE_EXPORT_COMPILE_COMMANDS)
  add_custom_command(TARGET ${ULP_APP_NAME} POST_BUILD
    COMMAND "${CMAKE_COMMAND}" -E copy_if_different
            "${CMAKE_BINARY_DIR}/compile_commands.json"
            "${PROJECT_SOURCE_DIR}/compile_commands.json"
    COMMENT "Updating compile_commands.json"
    VERBATIM)
endif()

# -----------------------------------------------------------------------------
# Re-run the configure step whenever an input of the generated data changes
# -----------------------------------------------------------------------------
set(_ulp_configure_inputs
    "${PROJECT_SOURCE_DIR}/CMakeLists.txt"
    "${PROJECT_SOURCE_DIR}/cmake/toolchain.cmake"
    "${PROJECT_SOURCE_DIR}/cmake/gen_sdkconfig.cmake"
    "${PROJECT_SOURCE_DIR}/cmake/scan_components.cmake"
    "${PROJECT_SOURCE_DIR}/cmake/sdk_ulp_project.cmake"
    "${PROJECT_SOURCE_DIR}/sdkconfig.defaults"
    "${PROJECT_SOURCE_DIR}/sdkconfig.defaults.${ULP_CHIP_UPPER}"
    "${PROJECT_SOURCE_DIR}/sdkconfig"
    "${PROJECT_SOURCE_DIR}/sdkconfig.h.defaults"
    "${ULP_SDKCONFIG_FILE}")
list(REMOVE_DUPLICATES _ulp_configure_inputs)
set(_ulp_configure_inputs_files "")
foreach(_input IN LISTS _ulp_configure_inputs)
  if(EXISTS "${_input}" AND NOT IS_DIRECTORY "${_input}")
    list(APPEND _ulp_configure_inputs_files "${_input}")
  endif()
endforeach()
if(_ulp_configure_inputs_files)
  set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS
               ${_ulp_configure_inputs_files})
endif()
# component CMakeLists.txt files are configuration input as well; only the glob
# is used, so that adding or removing a component re-runs the configure step.
file(GLOB_RECURSE _ulp_sdk_cmake_files CONFIGURE_DEPENDS
     "${ULP_SDK_ROOT}/*/CMakeLists.txt")

# -----------------------------------------------------------------------------
# Configure summary
# -----------------------------------------------------------------------------
message(STATUS "------------------------------------------------------------")
message(STATUS "ULP app        : ${ULP_APP_NAME} (${_ulp_type}), ${_ulp_app_source_count} source file(s)")
message(STATUS "Arch flags     : -march=${_ulp_march}")
message(STATUS "Build dir      : ${CMAKE_BINARY_DIR}")
message(STATUS "Artifacts      : ${ULP_APP_NAME}.elf/.bin/.map/.sym/.h/.ld")
message(STATUS "------------------------------------------------------------")
