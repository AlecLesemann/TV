file(GLOB _settings_qml RELATIVE ${CMAKE_CURRENT_SOURCE_DIR} CONFIGURE_DEPENDS qml/*.qml qml/pages/*.qml)
find_package(Qt6 REQUIRED COMPONENTS Network)
qt_policy(SET QTP0001 NEW)
foreach(f ${_settings_qml})
    get_filename_component(_name ${f} NAME)
    set_source_files_properties(${f} PROPERTIES QT_RESOURCE_ALIAS ${_name})
endforeach()
set_source_files_properties(qml/App.qml PROPERTIES QT_QML_SINGLETON_TYPE TRUE)

qt_add_executable(tvos-settings main.cpp)
qt_add_qml_module(tvos-settings
    URI TV.SettingsApp
    OUTPUT_DIRECTORY ${CMAKE_BINARY_DIR}/qml/TV/SettingsApp
    SOURCES speedtest.h
    QML_FILES ${_settings_qml}
)
target_link_libraries(tvos-settings PRIVATE tvos-ui Qt6::Network)
install(TARGETS tvos-settings DESTINATION ${TVOS_LIBEXEC})
