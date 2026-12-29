# The player: video, music and photos, on libmpv.
find_package(PkgConfig REQUIRED)
pkg_check_modules(MPV REQUIRED IMPORTED_TARGET mpv)
find_package(Qt6 REQUIRED COMPONENTS OpenGL)
qt_policy(SET QTP0001 NEW)
file(GLOB _player_qml RELATIVE ${CMAKE_CURRENT_SOURCE_DIR} CONFIGURE_DEPENDS qml/*.qml)
foreach(f ${_player_qml})
    get_filename_component(_name ${f} NAME)
    set_source_files_properties(${f} PROPERTIES QT_RESOURCE_ALIAS ${_name})
endforeach()
qt_add_executable(tvos-player main.cpp)
qt_add_qml_module(tvos-player
    URI TV.Player
    OUTPUT_DIRECTORY ${CMAKE_BINARY_DIR}/qml/TV/Player
    SOURCES mpvplayer.cpp mpvplayer.h
    QML_FILES ${_player_qml}
)
target_link_libraries(tvos-player PRIVATE tvos-ui PkgConfig::MPV Qt6::OpenGL)
install(TARGETS tvos-player DESTINATION ${TVOS_LIBEXEC})
install(FILES manifest.json icon.svg DESTINATION ${TVOS_DATA}/apps/player)
