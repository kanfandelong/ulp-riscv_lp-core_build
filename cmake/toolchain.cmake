# =============================================================================
#  Espressif RISC-V cross toolchain setup for the ULP core.
#
#  This file is *included* from CMakeLists.txt before project(); it is NOT a
#  CMAKE_TOOLCHAIN_FILE.  Keeping it a plain include means a bare
#
#      cmake -S . -B build -G Ninja -DULP_CHIP=esp32s3
#
#  works without extra arguments, while -DULP_TOOLCHAIN_BIN=<dir> still wins.
# =============================================================================

set(CMAKE_SYSTEM_NAME Generic)
set(CMAKE_SYSTEM_PROCESSOR riscv32)
# The target is freestanding: compiler checks must not try to link a program.
set(CMAKE_TRY_COMPILE_TARGET_TYPE STATIC_LIBRARY)

find_program(ULP_PYTHON_EXECUTABLE NAMES python3 python)

if(CMAKE_HOST_WIN32)
  set(_ulp_exe ".exe")
else()
  set(_ulp_exe "")
endif()

# Toolchain generation used by default.  The same GCC works for every SDK
# version in sdk/ (v5.5.6 and v6.1.1), so there is no per-version mapping any
# more; override with -DULP_TOOLCHAIN_BIN or by installing this generation.
set(_ulp_tc_subdir "esp-15.2.0_20251204")

# Search roots, in order.  Every entry is optional - nothing here is required to
# exist, the first one that contains a compiler wins:
#
#   <repo>/.tools          installed by tools/setup_deps.ps1 (recommended)
#   <repo>/riscv32-esp-elf optional project-local link/copy
#   $IDF_TOOLS_PATH        ESP-IDF convention, when the variable is set
#   ~/.espressif           ESP-IDF default location
#
# PATH and -DULP_TOOLCHAIN_BIN are handled as well (see below).
set(_ulp_tc_roots
    "${CMAKE_CURRENT_LIST_DIR}/../.tools/riscv32-esp-elf"
    "${CMAKE_CURRENT_LIST_DIR}/../riscv32-esp-elf"
    "$ENV{IDF_TOOLS_PATH}/tools/riscv32-esp-elf"
    "$ENV{HOME}/.espressif/tools/riscv32-esp-elf"
    "$ENV{USERPROFILE}/.espressif/tools/riscv32-esp-elf")

set(_ulp_tc_candidates "")
if(ULP_TOOLCHAIN_BIN)
  list(APPEND _ulp_tc_candidates "${ULP_TOOLCHAIN_BIN}")
endif()

# 1) the toolchain generation that belongs to the selected SDK version
if(_ulp_tc_subdir)
  foreach(_root IN LISTS _ulp_tc_roots)
    list(APPEND _ulp_tc_candidates "${_root}/${_ulp_tc_subdir}/riscv32-esp-elf/bin")
  endforeach()
endif()

# 2) a compiler that is on PATH
find_program(_ulp_tc_path_gcc NAMES riscv32-esp-elf-gcc)
if(_ulp_tc_path_gcc)
  get_filename_component(_ulp_tc_path_bin "${_ulp_tc_path_gcc}" DIRECTORY)
  list(APPEND _ulp_tc_candidates "${_ulp_tc_path_bin}")
endif()

# 3) any installed generation, newest first
foreach(_root IN LISTS _ulp_tc_roots)
  if(IS_DIRECTORY "${_root}")
    file(GLOB _ulp_tc_versions LIST_DIRECTORIES true "${_root}/*")
    list(SORT _ulp_tc_versions)
    list(REVERSE _ulp_tc_versions)
    foreach(_version IN LISTS _ulp_tc_versions)
      if(IS_DIRECTORY "${_version}/riscv32-esp-elf/bin")
        list(APPEND _ulp_tc_candidates "${_version}/riscv32-esp-elf/bin")
      endif()
    endforeach()
  endif()
endforeach()

list(REMOVE_DUPLICATES _ulp_tc_candidates)

set(_ulp_tc_bin "")
foreach(_candidate IN LISTS _ulp_tc_candidates)
  if(EXISTS "${_candidate}/riscv32-esp-elf-gcc${_ulp_exe}")
    set(_ulp_tc_bin "${_candidate}")
    break()
  endif()
endforeach()

if(NOT _ulp_tc_bin)
  message(FATAL_ERROR
    "riscv32-esp-elf-gcc was not found.\n"
    "Looked in:\n  ${_ulp_tc_candidates}\n"
    "Run tools/setup_deps.ps1 -Install to download it into .tools, put "
    "riscv32-esp-elf-gcc on PATH, or pass "
    "-DULP_TOOLCHAIN_BIN=<dir containing riscv32-esp-elf-gcc>.")
endif()

set(CMAKE_C_COMPILER "${_ulp_tc_bin}/riscv32-esp-elf-gcc${_ulp_exe}")
set(CMAKE_ASM_COMPILER "${CMAKE_C_COMPILER}")
set(ULP_OBJCOPY "${_ulp_tc_bin}/riscv32-esp-elf-objcopy${_ulp_exe}")
set(ULP_READELF "${_ulp_tc_bin}/riscv32-esp-elf-readelf${_ulp_exe}")
set(ULP_SIZE "${_ulp_tc_bin}/riscv32-esp-elf-size${_ulp_exe}")

foreach(_tool OBJCOPY READELF SIZE)
  if(NOT EXISTS "${ULP_${_tool}}")
    message(FATAL_ERROR "required tool not found: ${ULP_${_tool}}")
  endif()
endforeach()

message(STATUS "Toolchain      : ${_ulp_tc_bin}")
