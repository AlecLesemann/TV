# UI library

`target_link_libraries(my-app PRIVATE tvos-ui)`, then in `main.cpp`: `return tv::run(argc, argv, "TV.MyApp", "Main", {.appId = "tvos-myapp"});`
where `Main.qml` is a `TvWindow`. Lay out in 1920x1080; the window scales itself. `--windowed` helps on a desktop.

- `import TV.System`: `DBusService` (any org.tvos interface, see `system/dbusservice.h`), `Settings.values["key"]` and
  `Settings.set(key, value)`, `Clock`.
- `import TV.UI`: `Theme`, `TvText`, `Icon` ([Phosphor](https://phosphoricons.com) names), `Focusable` (base of anything
  selectable), `TvButton`, `SettingRow` (link, toggle, slider, info), `Card`, `AppTile`, `ContentRow`, `TvList`, `PageStack`, `Dialog`
  (`ask` and `choose`), `TextEntry`, `PinEntry`, `Keyboard`, `Backdrop`, `Avatar`, `ProgressLine`, `Spinner`, `EmptyState`.
  Each file starts with how to use it.

Keys arrive as `Key_Return` (OK), `Key_Back` (Back or Escape) and `Key_Menu`. Leave Back unhandled only if the app should do
nothing; on the first page `PageStack.exitRequested` is the place to call `Qt.quit()`.

For speed on the OptiPlex 3020: no blur, no `layer` on anything that changes every frame, no `MultiEffect`, images decoded at
the size shown (`RoundedImage` and `Card` do this), and animate only `opacity`, `scale` and `Translate`.

Shell tests: `shell/tests/`, run against `mock_services.py` in a headless sway.
