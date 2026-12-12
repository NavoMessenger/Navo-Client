# Reject accidental rebuilds with the Windows ANGLE multi-engine regression.
# Keep the pin until a replacement passes the concurrent-window native probe.
function(navo_verify_flutter_toolchain)
  include("${FLUTTER_MANAGED_DIR}/ephemeral/generated_config.cmake")
  file(READ "${CMAKE_CURRENT_SOURCE_DIR}/flutter_sdk.version" required_version)
  string(STRIP "${required_version}" required_version)
  set(metadata_path "${FLUTTER_ROOT}/bin/cache/flutter.version.json")
  if(NOT EXISTS "${metadata_path}")
    message(FATAL_ERROR "Flutter SDK metadata missing: ${metadata_path}")
  endif()
  file(READ "${metadata_path}" metadata)
  string(REGEX MATCH "\"frameworkVersion\"[ \t\r\n]*:[ \t\r\n]*\"([^\"]+)\"" version_match "${metadata}")
  set(actual_version "${CMAKE_MATCH_1}")
  if(NOT actual_version STREQUAL required_version)
    message(FATAL_ERROR
      "Navo Windows requires Flutter ${required_version}; found ${actual_version}. "
      "Flutter 3.50 has an ANGLE multi-engine crash (flutter/flutter#197347). "
      "Build via scripts/flutter-windows.ps1 build windows --release or dart run setup.dart windows.")
  endif()
  message(STATUS "Navo Windows Flutter toolchain: ${actual_version}")
endfunction()

navo_verify_flutter_toolchain()
