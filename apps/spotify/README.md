# Spotify app

Browsing is native (QML, `TV.UI`) through Spotify's Web API. The sound comes from Soloist, Spotify's own player without a
screen: https://developer.spotify.com/documentation/soloist. Spotify Premium is needed.

| Part | Where |
|---|---|
| Screens | `qml/`; `Main.qml` opens pages and menus |
| Web API and sign-in (PKCE, no client secret) | `qml/Spot.qml`, `store.h` |
| Keys and sign-in, given over the home network | `setuplink.h`, `setup/setup.html` |
| Installing and running the player | `soloist.h`, `soloist.cpp`, `soloist-install` |
| What is playing | `qml/Player.qml` |

## First start

1. At https://developer.spotify.com/dashboard, press "Create app". Redirect URI: `http://127.0.0.1:47802/callback`.
   API: Web API. Copy the Client ID.
2. At https://developer.spotify.com/dashboard/soloist, make a Soloist key.
3. Open the app on the TV. On a computer in the same network, open the address it shows and paste both keys.
4. Press "Sign in with Spotify" there. At the end the browser shows an address that does not load: copy it into the page.
5. In the Spotify app on a phone or computer in the same network, choose the TV once in the list of devices.

The Soloist key is not the client secret that the dashboard shows next to the Client ID. With the secret, the TV appears in
Spotify's list of devices but never connects; the app then says so and offers to change only that key.

The keys stay on the TV (`spotify-keys.json`, readable by its owner only) and serve every profile. Each profile signs in on
its own. Never commit a key.

## Rules and limits

- Soloist may not be passed on, so it is never in the image or the repo: the TV downloads it from Spotify. A build works for
  90 days, and the app then fetches the next one by itself.
- Spotify ends every sign-in after 6 months; the app then asks again.
- A Client ID of this kind is for its owner and up to 5 other people.
- Songs of playlists that belong to others cannot be listed, only played. There are no recommendations.
- Artwork is shown whole, with small corners and Spotify's name. The app may not look like Spotify's.

`spotify-web` is the website, in the app store. Test: `tests/test_spotify.py`, with stand-ins for Spotify and its player.
