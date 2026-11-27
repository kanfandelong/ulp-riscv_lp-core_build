# =============================================================================
#  Generate sdkconfig.h and sdkconfig.cmake for the selected target.
#
#  Script mode:
#    cmake -DPROJECT_ROOT=... -DCHIP=... -DULP_TYPE=riscv|lp_core \
#          -DHW_VERSION=... -DSDK_VERSION=... -DOUT_DIR=... \
#          [-DSDKCONFIG_FILE=<path>] \
#          -P cmake/gen_sdkconfig.cmake
#
#  Merge order (later wins):
#    1. built-in baseline below
#    2. sdkconfig.defaults
#    3. sdkconfig.defaults.<CHIP>
#    4. SDKCONFIG_FILE if given, otherwise sdkconfig or sdkconfig.h.defaults
#       in the project directory (only one of them may exist)
#    5. target overrides derived from the selected chip
# =============================================================================
cmake_minimum_required(VERSION 3.22)

foreach(_required PROJECT_ROOT CHIP OUT_DIR)
  if(NOT ${_required})
    message(FATAL_ERROR "gen_sdkconfig: -D${_required}=... is required")
  endif()
endforeach()

string(TOUPPER "${CHIP}" _chip_upper)

set(_cfg_keys "")

macro(_cfg_put key value)
  if(NOT DEFINED CFG_${key})
    list(APPEND _cfg_keys "${key}")
  endif()
  set("CFG_${key}" "${value}")
endmacro()

# set a value only when the configuration files did not define it
macro(_cfg_default key value)
  if(NOT DEFINED CFG_${key})
    _cfg_put("${key}" "${value}")
  endif()
endmacro()

macro(_cfg_parse_defines path)
  if(EXISTS "${path}" AND NOT IS_DIRECTORY "${path}")
    file(STRINGS "${path}" _cfg_lines)
    foreach(_cfg_line IN LISTS _cfg_lines)
      string(STRIP "${_cfg_line}" _cfg_line)
      if(_cfg_line MATCHES "^#" OR _cfg_line STREQUAL "")
        continue()
      endif()
      if(_cfg_line MATCHES "^CONFIG_([A-Za-z0-9_]+)=(.*)$")
        _cfg_put("${CMAKE_MATCH_1}" "${CMAKE_MATCH_2}")
      endif()
    endforeach()
  endif()
endmacro()

macro(_cfg_parse_header path)
  if(EXISTS "${path}" AND NOT IS_DIRECTORY "${path}")
    file(STRINGS "${path}" _cfg_lines)
    foreach(_cfg_line IN LISTS _cfg_lines)
      string(STRIP "${_cfg_line}" _cfg_line)
      if(_cfg_line MATCHES "^#define[ \t]+CONFIG_([A-Za-z0-9_]+)[ \t]+(.+)$")
        _cfg_put("${CMAKE_MATCH_1}" "${CMAKE_MATCH_2}")
      endif()
    endforeach()
  endif()
endmacro()

# --- 1. baseline --------------------------------------------------------------
# Values the ULP core always needs, independent of the project configuration.
foreach(_entry IN ITEMS
    "ULP_COPROC_ENABLED=1"
    "ULP_COPROC_RESERVE_MEM=6144"
    "ULP_SHARED_MEM=0x10"
    "ULP_NORESET_UNDER_DEBUG=1"
    "ULP_RISCV_UART_BAUDRATE=115200"
    "ULP_RISCV_I2C_RW_TIMEOUT=500"
    # UART used by the LP core console (Kconfig default; used in code, not only
    # inside #if, so it must always be defined)
    "ESP_CONSOLE_UART_NUM=0"
    "SOC_LP_TIMER_SUPPORTED=1"
    "SOC_LP_AON_SUPPORTED=1"
    "SOC_LP_PERIPHERALS_SUPPORTED=1"
    "SOC_LP_I2C_SUPPORTED=1"
    "SOC_ULP_LP_UART_SUPPORTED=1"
    "LOG_VERSION_1=1"
    "LOG_VERSION=1"
    "LOG_DEFAULT_LEVEL_ERROR=1"
    "LOG_DEFAULT_LEVEL=1"
    "LOG_MAXIMUM_EQUALS_DEFAULT=1"
    "LOG_MAXIMUM_LEVEL=1"
    "LOG_DYNAMIC_LEVEL_CONTROL=1"
    "LOG_TAG_LEVEL_IMPL_CACHE_AND_LINKED_LIST=1"
    "LOG_TAG_LEVEL_CACHE_BINARY_MIN_HEAP=1"
    "LOG_TAG_LEVEL_IMPL_CACHE_SIZE=31"
    "LOG_TIMESTAMP_SOURCE_RTOS=1"
    "LOG_MODE_TEXT_EN=1"
    "LOG_MODE_TEXT=1"
    "LOG_IN_IRAM=1")
  string(REPLACE "=" ";" _entry_list "${_entry}")
  list(GET _entry_list 0 _entry_key)
  list(GET _entry_list 1 _entry_value)
  _cfg_put("${_entry_key}" "${_entry_value}")
endforeach()

# --- 2..4 project configuration ----------------------------------------------
_cfg_parse_defines("${PROJECT_ROOT}/sdkconfig.defaults")
_cfg_parse_defines("${PROJECT_ROOT}/sdkconfig.defaults.${_chip_upper}")

# --- 4. explicit sdkconfig (typically the main ESP-IDF project's) ------------
# This is the recommended way to configure the ULP build: it guarantees that
# CONFIG_ULP_COPROC_RESERVE_MEM / CONFIG_ULP_SHARED_MEM and all SoC capability
# symbols match the application that loads the ULP image.
if(SDKCONFIG_FILE)
  if(NOT EXISTS "${SDKCONFIG_FILE}" OR IS_DIRECTORY "${SDKCONFIG_FILE}")
    message(FATAL_ERROR "sdkconfig file not found: ${SDKCONFIG_FILE}")
  endif()
  if(SDKCONFIG_FILE MATCHES "sdkconfig\\.h$")
    _cfg_parse_header("${SDKCONFIG_FILE}")
  else()
    _cfg_parse_defines("${SDKCONFIG_FILE}")
  endif()
  message(STATUS "  sdkconfig source: ${SDKCONFIG_FILE}")
else()
  set(_plain_sdkconfig "${PROJECT_ROOT}/sdkconfig")
  set(_header_defaults "${PROJECT_ROOT}/sdkconfig.h.defaults")
  # a directory of the same name is not a configuration file
  if(IS_DIRECTORY "${_plain_sdkconfig}")
    set(_plain_sdkconfig "")
  endif()
  if(IS_DIRECTORY "${_header_defaults}")
    set(_header_defaults "")
  endif()
  if(EXISTS "${_plain_sdkconfig}" AND EXISTS "${_header_defaults}")
    message(FATAL_ERROR
      "Both 'sdkconfig' and 'sdkconfig.h.defaults' exist, please keep only one.")
  endif()
  if(EXISTS "${_plain_sdkconfig}")
    _cfg_parse_defines("${_plain_sdkconfig}")
    message(STATUS "  sdkconfig source: ${_plain_sdkconfig}")
  elseif(EXISTS "${_header_defaults}")
    _cfg_parse_header("${_header_defaults}")
    message(STATUS "  sdkconfig source: ${_header_defaults}")
  endif()
endif()

# --- 5. target consistency checks --------------------------------------------
# A configuration file that was generated for another chip would silently
# produce a broken image, so reject it.
if(DEFINED CFG_IDF_TARGET)
  string(REPLACE "\"" "" _cfg_file_target "${CFG_IDF_TARGET}")
  string(TOUPPER "${_cfg_file_target}" _cfg_file_target)
  if(NOT _cfg_file_target STREQUAL "${_chip_upper}")
    message(FATAL_ERROR
      "the sdkconfig was generated for ${_cfg_file_target} but the build target "
      "is ${_chip_upper}; pass -DULP_CHIP=${_cfg_file_target} or use a matching sdkconfig")
  endif()
endif()

# A ULP type explicitly selected by the inherited sdkconfig must match this
# build.  Only the inherited file is inspected: sdkconfig.defaults belongs to
# this project and is overridden by the target below.
set(_cfg_file_ulp_type "")
if(SDKCONFIG_FILE)
  file(STRINGS "${SDKCONFIG_FILE}" _cfg_ulp_lines
       REGEX "CONFIG_ULP_COPROC_TYPE_(RISCV|LP_CORE)")
  foreach(_cfg_ulp_line IN LISTS _cfg_ulp_lines)
    string(REGEX REPLACE
           ".*CONFIG_ULP_COPROC_TYPE_(RISCV|LP_CORE).*" "\\1" _cfg_ulp_name "${_cfg_ulp_line}")
    string(TOUPPER "${_cfg_ulp_name}" _cfg_ulp_name)
    # ignore disabled entries (=n / 0)
    if(NOT _cfg_ulp_line MATCHES "=[ \t]*n[ \t]*$|=[ \t]*0[ \t]*$")
      if(_cfg_ulp_name STREQUAL "RISCV")
        set(_cfg_file_ulp_type "riscv")
      elseif(_cfg_ulp_name STREQUAL "LP_CORE")
        set(_cfg_file_ulp_type "lp_core")
      endif()
    endif()
  endforeach()
endif()
if(_cfg_file_ulp_type AND NOT _cfg_file_ulp_type STREQUAL ULP_TYPE)
  message(FATAL_ERROR
    "the inherited sdkconfig selects the '${_cfg_file_ulp_type}' ULP type but this "
    "build targets '${ULP_TYPE}' (chip ${CHIP}); check CONFIG_ULP_COPROC_TYPE_* there")
endif()

# --- 6. target overrides ------------------------------------------------------
_cfg_put("IDF_TARGET" "\"${_chip_upper}\"")
_cfg_put("IDF_TARGET_${_chip_upper}" "y")
_cfg_put("IDF_TARGET_ARCH_RISCV" "y")

if(ULP_TYPE STREQUAL "lp_core")
  _cfg_put("ULP_COPROC_TYPE_LP_CORE" "y")
  _cfg_put("ULP_COPROC_TYPE_RISCV" "n")
else()
  _cfg_put("ULP_COPROC_TYPE_RISCV" "y")
  _cfg_put("ULP_COPROC_TYPE_LP_CORE" "n")
endif()

# Only used when the sdkconfig does not define them (standalone builds).
if(CHIP STREQUAL "esp32p4")
  if(HW_VERSION STREQUAL "1")
    _cfg_default("ESP32P4_SELECTS_REV_LESS_V3" "1")
    _cfg_default("ESP_REV_MIN_FULL" "100")
  else()
    _cfg_default("ESP32P4_SELECTS_REV_LESS_V3" "0")
    _cfg_default("ESP_REV_MIN_FULL" "300")
  endif()
endif()

if(ULP_TYPE STREQUAL "lp_core"
   AND EXISTS "${PROJECT_ROOT}/sdk/${SDK_VERSION}/esp_rom/${CHIP}/ld/${CHIP}lp.rom.ld")
  _cfg_default("ESP_ROM_HAS_LP_ROM" "y")
endif()

# --- 7. CONFIG_* used by the linker scripts -----------------------------------
# ld.common and the ULP linker script templates are preprocessed with the same
# sdkconfig.h, so every CONFIG_* they mention must exist.  Options that are not
# configured are 0/n in Kconfig, which is what they get here.
if(_ulp_type STREQUAL "lp_core")
  set(_cfg_ld_template "${PROJECT_ROOT}/sdk/${SDK_VERSION}/ulp/ld/lp_core_riscv.ld")
else()
  set(_cfg_ld_template "${PROJECT_ROOT}/sdk/${SDK_VERSION}/ulp/ld/ulp_riscv.ld")
endif()
foreach(_cfg_ld_file IN ITEMS
    "${PROJECT_ROOT}/sdk/${SDK_VERSION}/esp_system/ld/ld.common"
    "${_cfg_ld_template}")
  if(EXISTS "${_cfg_ld_file}")
    file(STRINGS "${_cfg_ld_file}" _cfg_ld_lines)
    foreach(_cfg_ld_line IN LISTS _cfg_ld_lines)
      if(_cfg_ld_line MATCHES "CONFIG_([A-Z0-9_]+)")
        _cfg_default("${CMAKE_MATCH_1}" "0")
      endif()
    endforeach()
  endif()
endforeach()

# --- 7. SoC capabilities ------------------------------------------------------
# ESP-IDF turns components/soc/<chip>/include/soc/soc_caps.h into CONFIG_SOC_*
# through Kconfig.  This build evaluates no Kconfig, so the capabilities are
# converted directly - several SDK sources and linker scripts test them with
# "#if CONFIG_SOC_..." (e.g. ld.common gates RESERVE_RTC_MEM on
# CONFIG_SOC_RTC_MEM_SUPPORTED, which the LP core linker script needs).
set(_cfg_soc_caps "${PROJECT_ROOT}/sdk/${SDK_VERSION}/soc/${CHIP}/include/soc/soc_caps.h")
if(EXISTS "${_cfg_soc_caps}")
  file(STRINGS "${_cfg_soc_caps}" _cfg_soc_lines)
  foreach(_cfg_soc_line IN LISTS _cfg_soc_lines)
    if(_cfg_soc_line MATCHES "^[ \t]*#[ \t]*define[ \t]+SOC_([A-Za-z0-9_]+)[ \t]+(.+)$")
      set(_cfg_soc_name "${CMAKE_MATCH_1}")
      set(_cfg_soc_value "${CMAKE_MATCH_2}")
      string(REGEX REPLACE "//.*$" "" _cfg_soc_value "${_cfg_soc_value}")
      string(REGEX REPLACE "/\\*.*$" "" _cfg_soc_value "${_cfg_soc_value}")
      string(REGEX REPLACE "[() \t]" "" _cfg_soc_value "${_cfg_soc_value}")
      string(REGEX REPLACE "[uUlL]+$" "" _cfg_soc_value "${_cfg_soc_value}")
      # only plain numeric capabilities; masks/expressions are not Kconfig symbols
      if(_cfg_soc_value MATCHES "^(0x[0-9a-fA-F]+|[0-9]+)$"
         AND NOT _cfg_soc_value MATCHES "^0+$")
        _cfg_put("SOC_${_cfg_soc_name}" "${_cfg_soc_value}")
      endif()
    endif()
  endforeach()
endif()

# --- output ------------------------------------------------------------------
list(SORT _cfg_keys)

set(_header "// Auto-generated sdkconfig.h - DO NOT EDIT\n\n")
foreach(_key IN LISTS _cfg_keys)
  set(_value "${CFG_${_key}}")
  if(_value STREQUAL "n")
    continue()
  elseif(_value STREQUAL "y")
    set(_value "1")
  endif()
  string(APPEND _header "#define CONFIG_${_key} ${_value}\n")
endforeach()

set(_cmake "# Auto-generated sdkconfig.cmake - DO NOT EDIT\n")
foreach(_key IN LISTS _cfg_keys)
  set(_value "${CFG_${_key}}")
  if(_value STREQUAL "n")
    set(_value "")
  endif()
  if(_value MATCHES "^\"")
    # already quoted (string option such as CONFIG_IDF_TARGET)
    string(APPEND _cmake "set(CONFIG_${_key} ${_value})\n")
  else()
    string(APPEND _cmake "set(CONFIG_${_key} \"${_value}\")\n")
  endif()
endforeach()

foreach(_output IN ITEMS "${OUT_DIR}/sdkconfig.h" "${OUT_DIR}/sdkconfig.cmake")
  if(_output MATCHES "sdkconfig\\.h$")
    set(_content "${_header}")
  else()
    set(_content "${_cmake}")
  endif()
  set(_old "")
  if(EXISTS "${_output}")
    file(READ "${_output}" _old)
  endif()
  if(NOT _old STREQUAL "${_content}")
    file(WRITE "${_output}" "${_content}")
    message(STATUS "  updated ${_output}")
  endif()
endforeach()

list(LENGTH _cfg_keys _cfg_count)
message(STATUS
  "sdkconfig       : target ${CHIP} (${ULP_TYPE}), ${_cfg_count} CONFIG symbols")
