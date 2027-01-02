file(GLOB _shell_qml RELATIVE ${CMAKE_CURRENT_SOURCE_DIR} CONFIGURE_DEPENDS qml/*.qml)
qt_policy(SET QTP0001 NEW)
foreach(f ${_shell_qml})
    get_filename_component(_name ${f} NAME)
    set_source_files_properties(${f} PROPERTIES QT_RESOURCE_ALIAS ${_name})
endforeach()
set_source_files_properties(qml/Tv.qml qml/Weather.qml PROPERTIES QT_QML_SINGLETON_TYPE TRUE)

qt_add_executable(tvos-shell main.cpp)
qt_add_qml_module(tvos-shell
    URI TV.Shell
    OUTPUT_DIRECTORY ${CMAKE_BINARY_DIR}/qml/TV/Shell
    SOURCES shellservice.cpp shellservice.h
    QML_FILES ${_shell_qml}
)
target_link_libraries(tvos-shell PRIVATE tvos-ui)
install(TARGETS tvos-shell DESTINATION ${TVOS_LIBEXEC})
