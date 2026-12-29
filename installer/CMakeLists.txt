# The installer screen, shown instead of the home screen when booted from the ISO.
qt_policy(SET QTP0001 NEW)
set_source_files_properties(qml/Main.qml PROPERTIES QT_RESOURCE_ALIAS Main.qml)
qt_add_executable(tvos-installer main.cpp)
qt_add_qml_module(tvos-installer URI TV.Installer OUTPUT_DIRECTORY ${CMAKE_BINARY_DIR}/qml/TV/Installer QML_FILES qml/Main.qml)
target_link_libraries(tvos-installer PRIVATE tvos-ui)
install(TARGETS tvos-installer DESTINATION ${TVOS_LIBEXEC})
