# =============================================================================
# Print the RAM usage of the generated ULP image.
#
# Invoked as a build step:
#   cmake -DBIN=<app.bin> -DCONFIG_HEADER=<sdkconfig.h> -P ram_usage.cmake
# =============================================================================

if(NOT EXISTS "${BIN}")
  message(WARNING "ram_usage: ${BIN} does not exist, skipping")
  return()
endif()

file(SIZE "${BIN}" _used)

set(_reserve 0)
if(EXISTS "${CONFIG_HEADER}")
  file(STRINGS "${CONFIG_HEADER}" _reserve_line
       REGEX "^#define[ \t]+CONFIG_ULP_COPROC_RESERVE_MEM[ \t]+[0-9]+")
  if(_reserve_line)
    string(REGEX REPLACE ".*[ \t]([0-9]+)[ \t]*$" "\\1" _reserve "${_reserve_line}")
  endif()
endif()

if(_reserve EQUAL 0)
  message(WARNING "ram_usage: CONFIG_ULP_COPROC_RESERVE_MEM not found in ${CONFIG_HEADER}")
  return()
endif()

# percentage with one decimal, computed with integers
math(EXPR _p10 "((${_used} * 1000) + (${_reserve} / 2)) / ${_reserve}")
math(EXPR _p_int "${_p10} / 10")
math(EXPR _p_dec "${_p10} % 10")

# progress bar of 20 characters
math(EXPR _filled "(${_used} * 20) / ${_reserve}")
if(_filled GREATER 20)
  set(_filled 20)
endif()

set(_bar "")
set(_i 0)
while(_i LESS _filled)
  string(APPEND _bar "=")
  math(EXPR _i "${_i} + 1")
endwhile()
while(_i LESS 20)
  string(APPEND _bar " ")
  math(EXPR _i "${_i} + 1")
endwhile()

message("RAM:   [${_bar}]  ${_p_int}.${_p_dec}% (used ${_used} bytes from ${_reserve} bytes)")
