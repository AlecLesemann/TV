# Plex: a TV app for a Plex Media Server. tvos-mediad talks to the server, and the lists come from the media library app.
qt_policy(SET QTP0001 NEW)
file(GLOB _plex_qml RELATIVE ${CMAKE_CURRENT_SOURCE_DIR} CONFIGURE_DEPENDS qml/*.qml)
foreach(f Library MediaCard GridPage ShowPage AlbumPage)
    list(APPEND _plex_qml ../media/qml/${f}.qml)
endforeach()
foreach(f ${_plex_qml})
    get_filename_component(_name ${f} NAME)
    set_source_files_properties(${f} PROPERTIES QT_RESOURCE_ALIAS ${_name})
endforeach()
set_source_files_properties(../media/qml/Library.qml PROPERTIES QT_QML_SINGLETON_TYPE TRUE)
qt_add_executable(tvos-plex main.cpp)
qt_add_qml_module(tvos-plex
    URI TV.Plex
    OUTPUT_DIRECTORY ${CMAKE_BINARY_DIR}/qml/TV/Plex
    QML_FILES ${_plex_qml}
)
target_link_libraries(tvos-plex PRIVATE tvos-ui)
install(TARGETS tvos-plex DESTINATION ${TVOS_LIBEXEC})
install(FILES manifest.json icon.svg banner.svg DESTINATION ${TVOS_DATA}/apps/plex)
