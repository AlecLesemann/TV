# YouTube: browsing in QML from YouTube's Data API. The video itself is YouTube's own embedded player, in the page player/
# that the browser runtime shows (see README.md).
find_package(Qt6 REQUIRED COMPONENTS Network)
qt_policy(SET QTP0001 NEW)
file(GLOB _youtube_qml RELATIVE ${CMAKE_CURRENT_SOURCE_DIR} CONFIGURE_DEPENDS qml/*.qml)
foreach(f ${_youtube_qml})
    get_filename_component(_name ${f} NAME)
    set_source_files_properties(${f} PROPERTIES QT_RESOURCE_ALIAS ${_name})
endforeach()
set_source_files_properties(qml/Tube.qml qml/Look.qml PROPERTIES QT_QML_SINGLETON_TYPE TRUE)
qt_add_executable(tvos-youtube main.cpp)
qt_add_qml_module(tvos-youtube
    URI TV.YouTube
    OUTPUT_DIRECTORY ${CMAKE_BINARY_DIR}/qml/TV/YouTube
    SOURCES store.h httpserver.h httpserver.cpp playerlink.h setuplink.h
    QML_FILES ${_youtube_qml}
    RESOURCES player/player.html player/player.js player/setup.html fonts/Roboto-Regular.ttf fonts/Roboto-Medium.ttf fonts/Roboto-Bold.ttf
)
target_link_libraries(tvos-youtube PRIVATE tvos-ui Qt6::Network)
install(TARGETS tvos-youtube DESTINATION ${TVOS_LIBEXEC})
install(FILES manifest.json icon.svg banner.svg DESTINATION ${TVOS_DATA}/apps/youtube)
add_subdirectory(tests/data)
