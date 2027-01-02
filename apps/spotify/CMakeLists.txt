# Spotify: a native client for the Web API, and Spotify's own headless player (Soloist) for the sound. See README.md.
qt_policy(SET QTP0001 NEW)
find_package(Qt6 6.10 REQUIRED COMPONENTS Network WebSockets)
file(GLOB _spotify_qml RELATIVE ${CMAKE_CURRENT_SOURCE_DIR} CONFIGURE_DEPENDS qml/*.qml)
foreach(f ${_spotify_qml})
    get_filename_component(_name ${f} NAME)
    set_source_files_properties(${f} PROPERTIES QT_RESOURCE_ALIAS ${_name})
endforeach()
set_source_files_properties(qml/Spot.qml qml/Player.qml PROPERTIES QT_QML_SINGLETON_TYPE TRUE)
qt_add_executable(tvos-spotify main.cpp)
qt_add_qml_module(tvos-spotify
    URI TV.Spotify
    OUTPUT_DIRECTORY ${CMAKE_BINARY_DIR}/qml/TV/Spotify
    SOURCES store.h setuplink.h soloist.h soloist.cpp ../youtube/httpserver.h ../youtube/httpserver.cpp
    QML_FILES ${_spotify_qml}
    RESOURCES setup/setup.html
)
target_include_directories(tvos-spotify PRIVATE . ../youtube)
target_link_libraries(tvos-spotify PRIVATE tvos-ui Qt6::Network Qt6::WebSockets)
install(TARGETS tvos-spotify DESTINATION ${TVOS_LIBEXEC})
install(PROGRAMS soloist-install DESTINATION ${TVOS_LIBEXEC})
install(FILES manifest.json icon.svg banner.svg DESTINATION ${TVOS_DATA}/apps/spotify)
