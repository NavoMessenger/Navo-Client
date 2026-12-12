# Inject with CMAKE_PROJECT_ntgcalls_INCLUDE into the existing SDK build.
get_filename_component(NAVO_TEST_DIR "${CMAKE_CURRENT_LIST_FILE}" DIRECTORY)
add_executable(navo_windows_capture_test
  "${NAVO_TEST_DIR}/ntgcalls_windows_capture_test.cpp"
  "${CMAKE_SOURCE_DIR}/ntgcalls/src/devices/desktop_capturer_module.cpp"
  "${CMAKE_SOURCE_DIR}/ntgcalls/src/io/base_io.cpp"
  "${CMAKE_SOURCE_DIR}/ntgcalls/src/io/base_reader.cpp"
  "${CMAKE_SOURCE_DIR}/ntgcalls/src/media/base_sink.cpp"
  "${CMAKE_SOURCE_DIR}/ntgcalls/src/utils/g_lib_loop_manager.cpp")
set_target_properties(navo_windows_capture_test PROPERTIES CXX_STANDARD 20)
target_include_directories(navo_windows_capture_test PRIVATE "${CMAKE_SOURCE_DIR}/ntgcalls/include")
target_link_libraries(navo_windows_capture_test PRIVATE wrtc)
setup_platform_flags(navo_windows_capture_test ON)
foreach(_variant fixed mismatch)
  add_executable(navo_windows_capture_abi_${_variant} "${NAVO_TEST_DIR}/ntgcalls_windows_capture_abi_test.cpp")
  set_target_properties(navo_windows_capture_abi_${_variant} PROPERTIES CXX_STANDARD 20)
  target_link_libraries(navo_windows_capture_abi_${_variant} PRIVATE wrtc)
  setup_platform_flags(navo_windows_capture_abi_${_variant} ON)
endforeach()
target_compile_definitions(navo_windows_capture_abi_mismatch PRIVATE NAVO_EXPECT_ABI_MISMATCH)
