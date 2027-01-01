# The one-file edition for Windows. Not a part of `flutter build windows`:
# tool/build_portable.py builds it from the finished application.
cmake_minimum_required(VERSION 3.20)
set(CMAKE_MSVC_RUNTIME_LIBRARY "MultiThreaded")
project(skill_timer_portable LANGUAGES CXX RC)

# PAYLOAD is the packed application, VERSION_COMMAS is the version as 1,2,3,0.
add_executable(SkillTimer WIN32
  "main.cpp"
  "portable.rc"
  "../runner/runner.exe.manifest"
)
target_compile_features(SkillTimer PRIVATE cxx_std_17)
target_compile_options(SkillTimer PRIVATE
  $<$<COMPILE_LANGUAGE:CXX>:/W4 /WX /EHsc /utf-8>)
target_compile_definitions(SkillTimer PRIVATE UNICODE _UNICODE NOMINMAX
  "VERSION_COMMAS=${VERSION_COMMAS}" "VERSION_TEXT=\"${VERSION_TEXT}\"")
set_source_files_properties("portable.rc" PROPERTIES
  INCLUDE_DIRECTORIES "${PAYLOAD_DIR}"
  OBJECT_DEPENDS "${PAYLOAD_DIR}/payload.bin")
target_link_libraries(SkillTimer PRIVATE cabinet.lib version.lib)
# The file usually lies in the downloads folder: take system libraries from
# System32 only and never from there.
target_link_options(SkillTimer PRIVATE /DEPENDENTLOADFLAG:0x800)
