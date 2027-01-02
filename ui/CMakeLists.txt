# TV.System (D-Bus, settings, clock) and TV.UI (theme and controls), linked by the shell and every built-in app:
#   target_link_libraries(my-app PRIVATE tvos-ui)
find_package(Qt6 6.8 REQUIRED COMPONENTS Core Gui Qml Quick DBus Svg ShaderTools)
qt_policy(SET QTP0001 NEW)

file(GLOB _dbus_xml CONFIGURE_DEPENDS ${CMAKE_SOURCE_DIR}/interfaces/dbus/*.xml)

# Source properties must be set before the modules that use them.
file(GLOB _ui_qml RELATIVE ${CMAKE_CURRENT_SOURCE_DIR} CONFIGURE_DEPENDS tv/*.qml)
file(GLOB _ui_fonts RELATIVE ${CMAKE_CURRENT_SOURCE_DIR} tv/fonts/*.ttf tv/fonts/*.otf)
foreach(f ${_ui_qml} ${_ui_fonts} tv/icons.js tv/focus.js system/Clock.qml system/Settings.qml system/Rings.qml)
    string(REGEX REPLACE "^(tv|system)/" "" _alias ${f})
    set_source_files_properties(${f} PROPERTIES QT_RESOURCE_ALIAS ${_alias})
endforeach()
set_source_files_properties(system/Clock.qml system/Settings.qml system/Rings.qml tv/Theme.qml tv/Pointer.qml PROPERTIES QT_QML_SINGLETON_TYPE TRUE)

qt_add_library(tvos-system STATIC)
qt_add_qml_module(tvos-system
    URI TV.System
    OUTPUT_DIRECTORY ${CMAKE_BINARY_DIR}/qml/TV/System
    SOURCES system/dbusservice.cpp system/dbusservice.h system/settingsdefaults.h
        system/keyedmodel.cpp system/keyedmodel.h
        system/timezones.h system/soundcheck.h system/keysound.h system/soundplayer.h
    QML_FILES system/Clock.qml system/Settings.qml system/Rings.qml
)
qt_add_resources(tvos-system tvos_dbus PREFIX /tvos/dbus BASE ${CMAKE_SOURCE_DIR}/interfaces/dbus FILES ${_dbus_xml})
qt_add_resources(tvos-system tvos_keys PREFIX /tvos BASE ${CMAKE_SOURCE_DIR}/interfaces
    FILES ${CMAKE_SOURCE_DIR}/interfaces/settings-keys.json)
target_include_directories(tvos-system PUBLIC system)
target_link_libraries(tvos-system PUBLIC Qt6::Core Qt6::Gui Qt6::Qml Qt6::Quick Qt6::DBus Qt6::Svg)

qt_add_library(tvos-tvui STATIC)
qt_add_qml_module(tvos-tvui
    URI TV.UI
    OUTPUT_DIRECTORY ${CMAKE_BINARY_DIR}/qml/TV/UI
    DEPENDENCIES QtQuick TV.System
    QML_FILES ${_ui_qml} tv/icons.js tv/focus.js
    RESOURCES ${_ui_fonts}
)
file(GLOB _shaders RELATIVE ${CMAKE_CURRENT_SOURCE_DIR}/tv CONFIGURE_DEPENDS tv/shaders/*.frag)
list(TRANSFORM _shaders PREPEND tv/ OUTPUT_VARIABLE _shader_files)
qt_add_shaders(tvos-tvui tvui_shaders PREFIX /qt/qml/TV/UI BASE tv FILES ${_shader_files})
target_link_libraries(tvos-tvui PUBLIC tvos-system)

# tv::run() needs both plugins, so it is its own library.
qt_add_library(tvos-ui STATIC system/tvapp.cpp system/TvApp.h)
target_link_libraries(tvos-ui PUBLIC tvos-system tvos-tvui tvos-systemplugin tvos-tvuiplugin)
