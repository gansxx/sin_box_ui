cmake_minimum_required(VERSION 3.14)
project(sin_box_debugger LANGUAGES CXX)

add_executable(debug
  "main.cpp"
  "net_probes.cpp"
  "diagnostics.cpp"
  "http_server.cpp"
  "debugger.rc"
)

target_compile_features(debug PUBLIC cxx_std_17)
target_compile_options(debug PRIVATE /W4 /WX /EHsc /utf-8)
target_compile_definitions(debug PRIVATE
  UNICODE
  _UNICODE
  NOMINMAX
  WIN32_LEAN_AND_MEAN
  _CRT_SECURE_NO_WARNINGS
)
target_link_libraries(debug PRIVATE
  ws2_32
  iphlpapi
  winhttp
  advapi32
  shell32
  shlwapi
)
