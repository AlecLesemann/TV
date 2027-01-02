cmake_minimum_required(VERSION 3.28)
project(tvos VERSION 0.1.0 LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
find_package(Qt6 6.10 REQUIRED COMPONENTS Core Gui Qml Quick DBus ShaderTools QuickTest)
qt_standard_project_setup(REQUIRES 6.10)
include(GNUInstallDirs)
include(CTest)

# Executables install to TVOS_LIBEXEC, apart from data in /usr/share/tvos.
set(TVOS_LIBEXEC libexec/tvos)
set(TVOS_DATA share/tvos)

# Each area adds a CMakeLists.txt in its own directory; ui must come first.
foreach(dir ui shell apps/settings apps/player apps/media apps/youtube apps/spotify apps/stream apps/plex apps/tools installer)
  if(EXISTS ${CMAKE_CURRENT_SOURCE_DIR}/${dir}/CMakeLists.txt)
    add_subdirectory(${dir})
  endif()
endforeach()
if(EXISTS ${CMAKE_CURRENT_SOURCE_DIR}/apps/catalog)
  install(DIRECTORY apps/catalog/ DESTINATION ${TVOS_DATA}/apps)
endif()
