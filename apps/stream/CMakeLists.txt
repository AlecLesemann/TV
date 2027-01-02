# Netflix, Prime Video, Apple TV and Disney+: one program, started with the service's name. See README.md.
qt_policy(SET QTP0001 NEW)
file(GLOB _stream_qml RELATIVE ${CMAKE_CURRENT_SOURCE_DIR} CONFIGURE_DEPENDS qml/*.qml)
foreach(f ${_stream_qml})
    get_filename_component(_name ${f} NAME)
    set_source_files_properties(${f} PROPERTIES QT_RESOURCE_ALIAS ${_name})
endforeach()
set_source_files_properties(qml/Titles.qml PROPERTIES QT_QML_SINGLETON_TYPE TRUE)
set_source_files_properties(qml/services.js PROPERTIES QT_RESOURCE_ALIAS services.js)
qt_add_executable(tvos-stream main.cpp)
qt_add_qml_module(tvos-stream
    URI TV.Stream
    OUTPUT_DIRECTORY ${CMAKE_BINARY_DIR}/qml/TV/Stream
    SOURCES store.h
    QML_FILES ${_stream_qml} qml/services.js
)
target_link_libraries(tvos-stream PRIVATE tvos-ui)
install(TARGETS tvos-stream DESTINATION ${TVOS_LIBEXEC})
