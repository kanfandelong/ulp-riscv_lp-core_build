# =============================================================================
#  Load ESP-IDF's own ULP project logic for the trimmed SDK tree.
#
#  sdk/<version>/ is the `components` folder of ESP-IDF.  IDF's ULP project
#  helper (ulp/cmake/IDFULPProject.cmake) refers to components as
#  ${IDF_PATH}/components/<name>, so that prefix is rewritten to the real SDK
#  location before the file is included.  Everything else - the ULP core source
#  list, the linker script templates, the link options, the mapgen/bin/sym
#  rules - is used exactly as the SDK ships it.
# =============================================================================

set(_ulp_project_source "${ULP_SDK_ROOT}/ulp/cmake/IDFULPProject.cmake")
if(NOT EXISTS "${_ulp_project_source}")
  message(FATAL_ERROR
    "The SDK does not contain ulp/cmake/IDFULPProject.cmake:\n  ${_ulp_project_source}")
endif()

file(READ "${_ulp_project_source}" _ulp_project_content)
string(REPLACE "\${IDF_PATH}/components" "${ULP_SDK_ROOT}" _ulp_project_content "${_ulp_project_content}")

string(FIND "${_ulp_project_content}" "\${IDF_PATH}" _ulp_idf_path_left)
if(NOT _ulp_idf_path_left EQUAL -1)
  message(FATAL_ERROR
    "IDFULPProject.cmake uses \${IDF_PATH} in a way this build does not handle. "
    "Please extend cmake/sdk_ulp_project.cmake.")
endif()

set(_ulp_project_generated "${CMAKE_BINARY_DIR}/generated/IDFULPProject.cmake")
file(WRITE "${_ulp_project_generated}" "${_ulp_project_content}")

include("${_ulp_project_generated}")
