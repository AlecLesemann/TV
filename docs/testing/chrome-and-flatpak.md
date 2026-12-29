# Real Chrome and Flatpak: test results

Run on 2026-12-29 in an Ubuntu 26.04 container (systemd 259, sway headless, software rendering, no GPU) with
Google Chrome 159.0.8154.112 from Google's repository. No account was signed in and nothing ran on the target PC.

## Works

- `chrome-install` against Google's server with the shipped key: signature, package list and package hash all check out.
- Unmodified Chrome runs unpacked in `/var/lib/tvos/runtimes`, full screen, inside appd's bubblewrap sandbox, with its
  own renderer sandbox active.
- Widevine: `com.widevine.alpha` is available for H.264, VP9 and AV1 up to `SW_SECURE_DECODE`. `HW_SECURE_ALL` and HEVC
  are refused. Shaka Player's public Widevine streams played with a licence and no dropped frames.
- The webnav extension loads in genuine Chrome through the browser policy. appd's end-to-end tests were run with genuine
  Chrome instead of the stand-in, in two runs: the early ones at b696261 and the rest at a7a46c3. All passed, except that
  the package-tampering test was left out.
- With the shipped catalogue, by remote keys only: Twitch opens a live channel, plays 1080p, goes full screen, pauses and
  returns to the opened card. Movement works on Netflix (signed out), Spotify and YouTube.
- Search addresses open results for Prime Video, Apple TV, Spotify, Twitch and YouTube. Netflix asks for sign-in first.
- All nine service logos download and draw in Qt.
- appd installs and opens Plex HTPC and Jellyfin Desktop. Plex aborts if the session has no `DISPLAY`.
- YouTube, Netflix, Prime Video, Disney+, Apple TV, Crave, Paramount+, Plex, Spotify and Twitch open signed out.
  Twitch played live 1080p.
- Flathub: install, run, update from an older version, crash report and uninstall. Plex HTPC (X11, so it needs `DISPLAY`
  and has no `app_id`) and Jellyfin Desktop open full screen.

## Behaviour to design around

| Finding | Consequence |
|---|---|
| Menu (`KEY_COMPOSE`) opens Chrome's context menu, which swallows later keys | Prevent `contextmenu` |
| Back arrives as `BrowserBack` and also moves Chrome's own history | The page must not go back twice |
| Media keys always reach the page, and Chrome does not act on them | webnav controls the video |
| A dead page shows "Aw, Snap!" while the unit stays active; OK does not recover it | Heartbeat and reload |
| Stopping the unit of a Flatpak app leaves the app running in its own scope | `flatpak run --die-with-parent` |
| `--start-fullscreen` shows "To exit full screen, press and hold Esc" | `--kiosk` with `--app` does not |
| Flatpak prints no progress without a terminal, so the bar stays at 3% until it finishes | Run it under a pseudo-terminal |
| `chrome.tabs.setZoom` shows a zoom bubble | `--force-device-scale-factor` scales without one |

Memory in PSS, software rendering: Chrome idle about 400 MB, 576p Widevine 580 MB, 4K Widevine 780 MB, Twitch live
900 MB, Jellyfin Desktop 600 MB, Plex HTPC 530 MB.

## OptiPlex 3020 (4th generation Core, Haswell)

- Chrome's Linux requirement is SSE3, so the processor is supported. Chrome 159's GPU block list only excludes Haswell
  on kernels older than 3.19.1.
- H.264 is the only modern streaming format this graphics generation decodes. VP9, AV1 and HEVC use the processor.
- Ubuntu's i965 video driver reportedly makes Chrome fall back to software H.264. `image/i965` builds a copy with two
  small published patches. It compiles and is used only by programs that set `LIBVA_DRIVERS_PATH`. **It has not been run
  on Haswell hardware.** On the PC, play an H.264 video and look for `VaapiVideoDecoder` in `chrome://media-internals`.
- The tower has DisplayPort 1.2 and VGA but no HDMI, so a TV needs a DisplayPort to HDMI adapter.

## Not tested

Signed-in playback on any service; YouTube playback (from this cloud address it showed a robot check or "Video
unavailable", so play a video on the PC early); picture quality
limits; GPU rendering; hardware decoding; HDMI audio. Spotify's Flatpak closed at once here and was not investigated.

Sources: [Chrome requirements](https://support.google.com/chrome/a/answer/7100626),
[i965 patches](https://github.com/adam-waldenberg/i965-chrome-vaapi),
[Haswell on Ubuntu 26.04 with a similar patch](https://github.com/AlexG-78/mbp115-linux/pull/6),
[Dell technical guide](https://www.dell.com/community/assets/community/687062f5-603c-4f5f-ab9d-31aa7cacb376/optiplex_3020techguide-e9e3461d-a612-4837-b3eb-d56969fbecf4-539657547.pdf),
[codec support by generation](https://wiki.archlinux.org/title/Hardware_video_acceleration).
