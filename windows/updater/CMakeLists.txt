cmake_minimum_required(VERSION 3.14)
project(sin_box_updater LANGUAGES CXX)

add_executable(sin_box_updater WIN32
  "main.cpp"
  "updater.rc"
)

target_compile_features(sin_box_updater PUBLIC cxx_std_17)
target_compile_options(sin_box_updater PRIVATE /W4 /WX /EHsc /utf-8)
target_compile_definitions(sin_box_updater PRIVATE UNICODE _UNICODE NOMINMAX WIN32_LEAN_AND_MEAN)
target_link_libraries(sin_box_updater PRIVATE
  winhttp
  ws2_32
  bcrypt
  comctl32
  shell32
  shlwapi
  version
)
