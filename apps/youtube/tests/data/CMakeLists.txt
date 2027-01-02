# The sign-in, data and history of the YouTube app against a stand-in for Google that runs inside the test.
set_source_files_properties(../../qml/Tube.qml PROPERTIES QT_QML_SINGLETON_TYPE TRUE QT_RESOURCE_ALIAS Tube.qml)
set_source_files_properties(../../player/setup.html PROPERTIES QT_RESOURCE_ALIAS player/setup.html)
qt_add_executable(tst_youtube_data main.cpp)
qt_add_qml_module(tst_youtube_data
    URI TV.YouTube
    OUTPUT_DIRECTORY ${CMAKE_CURRENT_BINARY_DIR}/qml/TV/YouTube
    SOURCES fakeserver.h ../../store.h ../../setuplink.h ../../httpserver.h ../../httpserver.cpp
    QML_FILES ../../qml/Tube.qml
    RESOURCES ../../player/setup.html
)
target_include_directories(tst_youtube_data PRIVATE ../..)
target_link_libraries(tst_youtube_data PRIVATE tvos-ui Qt6::Network Qt6::QuickTest)
add_test(NAME youtube-data COMMAND tst_youtube_data -input ${CMAKE_CURRENT_SOURCE_DIR})
