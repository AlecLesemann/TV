# The media library: browsing, and connecting drives, shares and media servers.
qt_policy(SET QTP0001 NEW)
file(GLOB _media_qml RELATIVE ${CMAKE_CURRENT_SOURCE_DIR} CONFIGURE_DEPENDS qml/*.qml)
foreach(f ${_media_qml})
    get_filename_component(_name ${f} NAME)
    set_source_files_properties(${f} PROPERTIES QT_RESOURCE_ALIAS ${_name})
endforeach()
set_source_files_properties(qml/Library.qml PROPERTIES QT_QML_SINGLETON_TYPE TRUE)
qt_add_executable(tvos-media main.cpp)
qt_add_qml_module(tvos-media
    URI TV.Media
    OUTPUT_DIRECTORY ${CMAKE_BINARY_DIR}/qml/TV/Media
    QML_FILES ${_media_qml}
)
target_link_libraries(tvos-media PRIVATE tvos-ui)
install(TARGETS tvos-media DESTINATION ${TVOS_LIBEXEC})
install(FILES manifest.json icon.svg banner.svg DESTINATION ${TVOS_DATA}/apps/media)
