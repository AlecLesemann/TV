# Netflix, Prime Video, Apple TV and Disney+

One program, `tvos-stream SERVICE`, for four apps. Browsing, search and the page of a title are native; the title itself plays in
the service's own web player, the hidden web app `<service>-web` (`companion` in the manifest), because none of the services
offers anything else for Linux. What differs between them is in `qml/services.js`.

## Where the titles come from

No service publishes its catalogue, so nothing here comes from the services.

- **Series:** [TVmaze](https://www.tvmaze.com/api), free and without a key, CC BY-SA (credited under More). There is no list by service, so
  the app reads the streaming schedule of the last 14 days and looks up a list of well-known series by name; what TVmaze does not
  place on the service is dropped. Kept in `<state>/stream/shared-series.json`, shared by the four apps, at most 400 per service.
  TVmaze allows 20 requests in 10 seconds; the app stays below that, so the first start fills up over about a minute.
- **Films:** [TMDB](https://developer.themoviedb.org), only with the viewer's own free key (32 characters, typed under Films). Never put a key in this repository.

## Opening a title

TVmaze often knows the title's address at the service. Netflix titles then start at once (`/watch/ID`); the others open on their
page, where the remote begins at the play button. Without an address the service's search opens with the title. Disney+ has no
search address, so the app says what to type.

The viewer's own list, profiles and place in a series exist only on the service's pages: More > Open … own pages.

## Limits

- Each service needs its own subscription. DRM is never touched.
- Picture on Linux: Netflix up to 1080p, Prime Video in standard definition, Disney+ about 480p by reports. Apple names only Chrome OS and
  Android for its web player, and bought or rented films do not play there.
- **Never tried against the real sites, TVmaze or TMDB**: all are blocked where this was built. Answers were modelled on TVmaze's documentation
  and on real entries read through a search service. The remote on the services' own pages is the least certain part: it goes by
  the words on buttons (`playWords` in `services/appd/webnav/rules.js`), and Menu gives a pointer.

Tests, against stand-ins: `tests/test_screens.py` (in the builder) and `tests/play_button.mjs` (the remote on a title page).
