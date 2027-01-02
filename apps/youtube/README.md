# YouTube app

Browsing is native (QML, `TV.UI`). The video is YouTube's own embedded player: YouTube's terms allow no other.

| Part | Where |
|---|---|
| Screens | `qml/`; `Main.qml` opens videos and follows the player |
| Data API, sign-in by code, history | `qml/Tube.qml`, `store.h` |
| Google API client, given once over the home network | `setuplink.h`, `player/setup.html` |
| Player page and the link to it | `player/`, `playerlink.h` |
| Remote control inside the page | `services/appd/webnav/own.js` |

The player page runs in the browser runtime as the hidden app `youtube-player`, not in Qt WebEngine. Google refuses
sign-ins in embedded browsers, and without one YouTube Premium does not apply. `youtube-web` is the old web app, for
videos whose owners do not allow embedding.

Rules that shape the design: nothing may cover the video, not even when it is paused. So it stays full screen with YouTube's
own bar, and Down scrolls the screen to our panel below it. YouTube's interface may not be copied; adverts may not be hidden
or skipped for the viewer; the page must send a Referer; no downloads, no background playback.

Limits of the API: 100 searches and 10,000 other units a day for each Google project; no personal recommendations and no
watch history, so "Continue watching" knows only this TV.

Never commit a client ID or secret. Tests: `tests/screens`, `tests/data`, `tests/player`.
