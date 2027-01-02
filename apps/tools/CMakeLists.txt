# Small things in one app: clocks, lists, calculators, radio, news and games of chance.
qt_policy(SET QTP0001 NEW)
file(GLOB _tools_qml RELATIVE ${CMAKE_CURRENT_SOURCE_DIR} CONFIGURE_DEPENDS qml/*.qml)
# The list page and its lines are those of Settings.
list(APPEND _tools_qml ../settings/qml/SettingsPage.qml ../settings/qml/Line.qml ../settings/qml/Heading.qml ../settings/qml/Towns.qml)
foreach(f ${_tools_qml} qml/logic.js)
    get_filename_component(_name ${f} NAME)
    set_source_files_properties(${f} PROPERTIES QT_RESOURCE_ALIAS ${_name})
endforeach()
set_source_files_properties(qml/App.qml PROPERTIES QT_QML_SINGLETON_TYPE TRUE)
qt_add_executable(tvos-tools main.cpp)
qt_add_qml_module(tvos-tools
    URI TV.Tools
    OUTPUT_DIRECTORY ${CMAKE_BINARY_DIR}/qml/TV/Tools
    QML_FILES ${_tools_qml} qml/logic.js
)
target_link_libraries(tvos-tools PRIVATE tvos-ui)
install(TARGETS tvos-tools DESTINATION ${TVOS_LIBEXEC})
install(FILES manifest.json icon.svg banner.svg DESTINATION ${TVOS_DATA}/apps/tools)
