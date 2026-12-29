# Status

Only list something as working here once it has been run.

| Item | State |
|---|---|
| Architecture and interfaces | Settled |
| Input service (inputd) | Tested in a VM on the real kernel with emulated devices: remotes, holds, gamepad, keyboard, 2.4 GHz air mouse, infrared, HDMI-CEC, learning buttons. No real remote has been tried |
| Settings services (settingsd) | Tested with real sway, PipeWire, NetworkManager and a simulated Wi-Fi network. Bluetooth, suspend and power off were tested against stand-ins only; USB drives not at all |
| Settings app | All 15 sections opened and driven with remote keys against the services above. Resolution dialog not tested |
| Global keys, factory reset | Written, not run |
| Everything else | Not built yet |

## Apps (services/appd, apps/catalog)

Run with `services/appd/tests/` (setup.sh, then e2e.py) in an Ubuntu 26.04 container with real systemd, sway and the real
settings service, using Chrome for Testing 159. No GPU, sound, AppArmor or real remote there.

| Item | State |
|---|---|
| Launch, bring forward, home, close, return to the opening app, appd restart | Tested |
| Freeze web video apps in the background; music keeps running | Tested (unit state; no sound device) |
| Recovery: app crash, browser crash, dead page, app that never opens | Tested |
| Sandbox: files, D-Bus, capabilities; the browser's own sandbox inside it | Tested. AppArmor profile only parsed, not enforced |
| Chrome download, signature checks, tampering | Tested against a local repository, and once against Google's by the Chrome test |
| Flatpak install, run, close, uninstall | Tested with a small local app; Jellyfin and Plex installed and opened through appd (Chrome test) |
| Remote navigation: focus, scrolling, frames, pointer, keyboard, lists, player, Back, offline page | Tested on test pages, and signed out on Twitch, Spotify, YouTube and Netflix |
| Profiles: separate data, allowed apps, apps close on switching | Tested |
| H.264 preference on PCs without VP9 decoding | YouTube is told so, but no YouTube video could be played from the cloud; not tried on the OptiPlex |
| Logos downloaded from the services | Tested, all of them (Chrome test) |
| Automatic updates | Code only |
| Any streaming service signed in | Not tested |

## Media (services/mediad, apps/player, apps/media)

Run with `services/mediad/tests/integration.py`, `apps/player/tests/test_player.py` and `apps/media/tests/test_media.py`
(sway, grim, wtype, ffmpeg, minidlna needed) against generated files. No GPU, sound device or real server there.

| Item | State |
|---|---|
| Library scan, search, history and resume (also after a crash), profiles, damaged database | Tested |
| Player: controls, seeking, subtitles, audio tracks, next episode, music, photos, damaged file | Tested with remote keys |
| H.264, HEVC 10-bit, VP9, AV1, MPEG-2, MPEG-4, E-AC-3 | Play in software. Smoothness on the OptiPlex not measured |
| Library app: home, shows, albums, large folders, adding Jellyfin with a code | Tested with remote keys |
| USB drives: plug in, unplug, eject | Tested against a stand-in for udisks2, no real drive |
| Jellyfin and Plex | Tested against small stand-in servers only |
| DLNA | Tested with a real minidlna |
| SMB and NFS folders | Mount helper's checks tested; nothing has been mounted |
| Hardware decoding, sound output, finding servers on the network | Not tested |
