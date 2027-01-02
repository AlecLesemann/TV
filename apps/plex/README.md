# Plex app

A TV app for a Plex Media Server of your own. `plex-htpc` in the app store is Plex's own app for computers.

| Part | Where |
|---|---|
| Screens | `qml/` |
| Lists of items, seasons and albums | `../media/qml` (`Library`, `MediaCard`, `GridPage`, `ShowPage`, `AlbumPage`), compiled into this app too |
| Talking to the server and to plex.tv | `services/mediad/src/remote/plex.rs`; methods `Rows`, `Details`, `SetWatched`, `SearchSource` in `interfaces/dbus/org.tvos.Media1.xml` |
| Playing, "Skip intro", "Next episode" | `apps/player` |

The server is the same source that Library shows: connecting or signing out in one does so in the other. The account belongs to
the profile that connected it. Other profiles see the libraries with positions of their own, and without "Continue watching".

"Skip intro" shows only where the server has found the intro, which Plex does for Plex Pass accounts.

Test: `tests/test_plex.py`, with a stand-in for plex.tv and the server. API: https://developer.plex.tv/pms/.
