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
