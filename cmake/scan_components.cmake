# =============================================================================
#  Collect the component data of the trimmed SDK.
#
#  Every directory below sdk/<version>/ that contains a CMakeLists.txt is an
#  ESP-IDF component.  Instead of maintaining include lists by hand, the
#  component files are evaluated here and the data they publish is recorded:
#
#    idf_component_register(INCLUDE_DIRS ... PRIV_INCLUDE_DIRS ...)
#    target_include_directories(${COMPONENT_LIB} ...)
#    add_subdirectory(...)              -> sub directories of the component
#    REQUIRES / PRIV_REQUIRES           -> dependency graph
#
#  Everything that would create or configure real build targets is stubbed out,
#  so this runs in script mode and cannot affect the real build.
#
#  Script mode:
#    cmake -DSDK_ROOT=... -DCHIP=... -DCONFIG_CMAKE=... -DOUT=... \
#          -P cmake/scan_components.cmake
# =============================================================================
cmake_minimum_required(VERSION 3.22)

foreach(_required SDK_ROOT CHIP CONFIG_CMAKE OUT)
  if(NOT ${_required})
    message(FATAL_ERROR "scan_components: -D${_required}=... is required")
  endif()
endforeach()

# CONFIG_* variables, exactly as IDF's component files expect them
include("${CONFIG_CMAKE}")

set(ULP_TARGET "${CHIP}")
set(ULP_TARGET_ARCH "riscv")

# -----------------------------------------------------------------------------
# ESP-IDF build system API used by the component files
# -----------------------------------------------------------------------------
function(idf_build_get_property var property)
  if(property STREQUAL "IDF_TARGET")
    set(${var} "${ULP_TARGET}" PARENT_SCOPE)
  elseif(property STREQUAL "IDF_TARGET_ARCH")
    set(${var} "${ULP_TARGET_ARCH}" PARENT_SCOPE)
  elseif(property STREQUAL "BUILD_COMPONENTS")
    set(${var} "${ULP_COMPONENT_NAMES}" PARENT_SCOPE)
  else()
    set(${var} "" PARENT_SCOPE)
  endif()
endfunction()

function(idf_build_set_property)
endfunction()

function(idf_component_get_property var component property)
  set(${var} "" PARENT_SCOPE)
endfunction()

function(idf_component_optional_requires)
endfunction()

function(add_prefix var prefix)
  set(_prefixed "")
  foreach(_item IN LISTS ARGN)
    if(_item MATCHES "^[/A-Za-z]:")
      list(APPEND _prefixed "${_item}")
    else()
      list(APPEND _prefixed "${prefix}${_item}")
    endif()
  endforeach()
  set(${var} "${_prefixed}" PARENT_SCOPE)
endfunction()

function(check_register_rw_half_word)
endfunction()

function(add_copy_command)
endfunction()

function(ulp_embed_binary)
endfunction()

# Target/project manipulation is irrelevant while only collecting data.
function(target_sources)
endfunction()
function(target_link_libraries)
endfunction()
function(target_link_options)
endfunction()
function(target_compile_options)
endfunction()
function(target_compile_definitions)
endfunction()
function(target_linker_script)
endfunction()
function(set_source_files_properties)
endfunction()
function(set_property)
endfunction()
function(get_property)
endfunction()
function(add_compile_options)
endfunction()
function(add_link_options)
endfunction()
function(add_custom_command)
endfunction()
function(add_custom_target)
endfunction()
function(add_dependencies)
endfunction()
function(add_executable)
endfunction()

# Include directories can be published either through idf_component_register()
# or through target_include_directories() in one of the component's sub
# directories, so both are recorded.
function(target_include_directories target)
  if(NOT target STREQUAL "${ULP_SCAN_LIB}")
    return()
  endif()
  set(_dirs "")
  foreach(_arg IN LISTS ARGN)
    if(_arg MATCHES "^(PUBLIC|PRIVATE|INTERFACE)$")
      continue()
    endif()
    if(_arg MATCHES "^(SYSTEM|AFTER|BEFORE)$")
      continue()
    endif()
    if(_arg MATCHES "\\$<")
      continue()  # generator expression, cannot be resolved here
    endif()
    if(_arg STREQUAL "")
      continue()
    endif()
    get_filename_component(_absolute "${_arg}" ABSOLUTE BASE_DIR "${CMAKE_CURRENT_LIST_DIR}")
    list(APPEND _dirs "${_absolute}")
  endforeach()
  if(_dirs)
    set(ULP_SCAN_INCLUDES "${ULP_SCAN_INCLUDES};${_dirs}" PARENT_SCOPE)
  endif()
endfunction()

# Sub directories belong to the component: evaluate their CMakeLists.txt in the
# same scope so their registrations add to the same component.
function(add_subdirectory dir)
  if(IS_ABSOLUTE "${dir}")
    set(_absolute "${dir}")
  else()
    get_filename_component(_absolute "${dir}" ABSOLUTE BASE_DIR "${CMAKE_CURRENT_LIST_DIR}")
  endif()
  if(NOT EXISTS "${_absolute}/CMakeLists.txt")
    return()
  endif()
  set(ULP_SCAN_INCLUDES "${ULP_SCAN_INCLUDES}")
  set(ULP_SCAN_REQUIRES "${ULP_SCAN_REQUIRES}")
  include("${_absolute}/CMakeLists.txt")
  set(ULP_SCAN_INCLUDES "${ULP_SCAN_INCLUDES}" PARENT_SCOPE)
  set(ULP_SCAN_REQUIRES "${ULP_SCAN_REQUIRES}" PARENT_SCOPE)
endfunction()

function(idf_component_register)
  cmake_parse_arguments(REG "" ""
    "SRCS;SRC_DIRS;INCLUDE_DIRS;PRIV_INCLUDE_DIRS;REQUIRES;PRIV_REQUIRES;LDFRAGMENTS;EMBED_FILES"
    ${ARGN})
  set(_includes "")
  foreach(_dir IN LISTS REG_INCLUDE_DIRS REG_PRIV_INCLUDE_DIRS)
    get_filename_component(_absolute "${_dir}" ABSOLUTE BASE_DIR "${ULP_SCAN_DIR}")
    list(APPEND _includes "${_absolute}")
  endforeach()
  set(ULP_SCAN_INCLUDES "${ULP_SCAN_INCLUDES};${_includes}" PARENT_SCOPE)
  set(ULP_SCAN_REQUIRES
      "${ULP_SCAN_REQUIRES};${REG_REQUIRES};${REG_PRIV_REQUIRES}" PARENT_SCOPE)
endfunction()

# -----------------------------------------------------------------------------
# Evaluate one component in an isolated scope
# -----------------------------------------------------------------------------
function(_ulp_scan_component dir name)
  set(ULP_SCAN_DIR "${dir}")
  set(ULP_SCAN_LIB "idf_comp_${name}")
  set(COMPONENT_LIB "${ULP_SCAN_LIB}")
  set(ULP_SCAN_INCLUDES "")
  set(ULP_SCAN_REQUIRES "")
  # a few components probe their own directory through these variables
  set(CMAKE_CURRENT_SOURCE_DIR "${dir}")
  set(CMAKE_CURRENT_BINARY_DIR "${dir}")
  include("${dir}/CMakeLists.txt")
  set(ULP_SCAN_INCLUDES "${ULP_SCAN_INCLUDES}" PARENT_SCOPE)
  set(ULP_SCAN_REQUIRES "${ULP_SCAN_REQUIRES}" PARENT_SCOPE)
endfunction()

# -----------------------------------------------------------------------------
# Discover the component set first: conditional code inside the component
# files may ask for the list of components that are part of the build.
# -----------------------------------------------------------------------------
file(GLOB _ulp_component_dirs LIST_DIRECTORIES true "${SDK_ROOT}/*")
set(ULP_COMPONENT_NAMES "")
foreach(_dir IN LISTS _ulp_component_dirs)
  if(EXISTS "${_dir}/CMakeLists.txt")
    get_filename_component(_name "${_dir}" NAME)
    list(APPEND ULP_COMPONENT_NAMES "${_name}")
  endif()
endforeach()
list(SORT ULP_COMPONENT_NAMES)
list(REMOVE_DUPLICATES ULP_COMPONENT_NAMES)

# -----------------------------------------------------------------------------
# Scan every component
# -----------------------------------------------------------------------------
foreach(_name IN LISTS ULP_COMPONENT_NAMES)
  set(ULP_SCAN_INCLUDES "")
  set(ULP_SCAN_REQUIRES "")
  _ulp_scan_component("${SDK_ROOT}/${_name}" "${_name}")
  set("ULP_COMP_${_name}_INCLUDES" "${ULP_SCAN_INCLUDES}")
  set("ULP_COMP_${_name}_REQUIRES" "${ULP_SCAN_REQUIRES}")
endforeach()

# -----------------------------------------------------------------------------
# Order the components: the ULP component first, then its requirements,
# then everything else that is part of the trimmed tree.
# -----------------------------------------------------------------------------
set(_ordered "")
set(_queue "ulp")
while(_queue)
  list(POP_FRONT _queue _current)
  if(_current IN_LIST _ordered)
    continue()
  endif()
  if(NOT DEFINED ULP_COMP_${_current}_INCLUDES)
    continue()  # component was trimmed away, nothing to contribute
  endif()
  list(APPEND _ordered "${_current}")
  foreach(_requirement IN LISTS ULP_COMP_${_current}_REQUIRES)
    if(NOT _requirement IN_LIST _ordered)
      list(APPEND _queue "${_requirement}")
    endif()
  endforeach()
endwhile()

foreach(_name IN LISTS ULP_COMPONENT_NAMES)
  if(NOT _name IN_LIST _ordered)
    list(APPEND _ordered "${_name}")
  endif()
endforeach()

# -----------------------------------------------------------------------------
# Flatten the include directories, keeping the order each component declared
# (a component may rely on it, e.g. for include_next) and dropping entries
# that do not exist in the trimmed tree.
# -----------------------------------------------------------------------------
set(COMPONENT_INCLUDES "")
set(_missing "")
foreach(_name IN LISTS _ordered)
  foreach(_include IN LISTS ULP_COMP_${_name}_INCLUDES)
    if(_include STREQUAL "")
      continue()
    endif()
    if(_include IN_LIST COMPONENT_INCLUDES)
      continue()
    endif()
    if(IS_DIRECTORY "${_include}")
      list(APPEND COMPONENT_INCLUDES "${_include}")
    else()
      list(APPEND _missing "${_name}:${_include}")
    endif()
  endforeach()
endforeach()

list(LENGTH COMPONENT_INCLUDES _include_count)
list(LENGTH _ordered _component_count)
message(STATUS "Components     : ${_component_count} (${_ordered})")
message(STATUS "Includes       : ${_include_count} directories")
if(_missing)
  list(LENGTH _missing _missing_count)
  message(STATUS "Skipped        : ${_missing_count} declared include directories do not exist in the trimmed tree")
endif()

# -----------------------------------------------------------------------------
# Hand the result to the main build
# -----------------------------------------------------------------------------
set(_content "# Auto-generated by cmake/scan_components.cmake - DO NOT EDIT\n")
string(APPEND _content "set(ULP_COMPONENT_ORDER \"${_ordered}\")\n")
string(APPEND _content "set(COMPONENT_INCLUDES \"${COMPONENT_INCLUDES}\")\n")
file(WRITE "${OUT}" "${_content}")
