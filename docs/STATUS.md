# Status

Only list something as working here once it has been run.

| Item | State |
|---|---|
| Architecture and interfaces | Settled |
| Input service (inputd) | Tested in a VM on the real kernel with emulated devices: remotes, holds, gamepad, keyboard, 2.4 GHz air mouse, infrared, HDMI-CEC, learning buttons. No real remote has been tried |
| Settings services (settingsd) | Tested with real sway, PipeWire, NetworkManager and a simulated Wi-Fi network, and in the complete image. Bluetooth only against a stand-in |
| Settings app | All 15 sections opened and driven with remote keys against the services above; the resolution question with its countdown in a VM |
| Global keys | Tested in a VM from an emulated remote through the kernel and sway to tvosctl: Home, quick settings, search, power, volume, mute |
| Phone remote (remoted) | Tested with the real service, settings app and sway, and Chromium as the phone: scanning the code off the screen, wrong code, keys, holding, typing with corrections, restart, switching off, removing. In the complete image in a VM: pairing, Home, Search and typing; the service runs inside its limits. No real phone has been tried, and Safari not at all |
| Phone: open apps, YouTube links, photos, lists | Same test as above, with a picture of 1920x1080 sent and shown as the background. No real phone |
| Loudest volume, quiet hours | Tested with real PipeWire |
| Settings on a USB drive | Settings app against a stand-in, and mediad against a stand-in udisks2 with a real folder. No real drive |
| Speed test | Tested against a local server only |
| Permissions (polkit), USB drive plug and eject, restart, power off, factory reset | Tested in the complete image in a VM |
| Sleep and wake | Tested in the complete image with suspend-to-idle, twice in a row: picture, keys and network return. The VM's firmware cannot wake from deep sleep, which the OptiPlex will use, and waking with a remote is not tested |
| Sleep when the video ends | Tested with the real settings service and the player. Works in the YouTube app (not tested there) and the library's player; other apps do not report the end of a video |
| Automatic updates (`updates.automatic`) | Tested against a stand-in updater, and with the real one in the image |

## Image, installer and updates (image, installer, services/installerd, services/updated)

Run with `tools/tv vm-test system|install|release|update DIR|fallback` in QEMU without KVM or a GPU, 2026-12-29.

| Item | State |
|---|---|
| Complete image: start, no failed services, wired network, app launch, Home and volume from an emulated USB remote | Tested |
| Recovery after killing an app, the shell, sway, settingsd, appd or mediad | Tested |
| Memory at the home screen | About 550 MB in total |
| Installing to an empty SATA disk (AHCI, UEFI), then starting from it | Tested, with the debug ISO and with the release ISO |
| Update: find, verify the signature, download, restart into it, keep user data, mark as good | Tested with a local server, 0.1.0 to 0.1.1; it installs by itself, and starts at the next restart. In one of the runs the emulator itself stopped at the restart; the same step passed in the run before |
| Update that cannot start: the working version returns by itself | Tested with a kernel that finds no system |
| Chrome in the image: installed from Google on first use, YouTube and Netflix open under AppArmor, Home freezes them | Tested by the Chrome test on commits d3a6758 and 921fab8 (the 0.1.0 build), not signed in |
| Start time and response on a PC | Not measured. Under emulation a key press took 0.8 s (median), which says nothing about a PC |
| OptiPlex 3020 or any other real PC, graphics driver, hardware video decoding, sound output, real USB stick | Not tested. The drivers are in the image |
| Virtual machine on Ubuntu (`vm/install-smarttv.sh`) | Tested on Ubuntu 24.04 with emulation and OpenGL in software: setup, damaged download, second run, permission, fallback without OpenGL, removal. Not tested with KVM, a real graphics chip, sound or other Ubuntu versions |
| Update from the USB stick or disc, 0.2.0 to 0.2.1, data kept | Tested in QEMU with a disk connected after the start |
| Try without installing | Tested in QEMU: the home screen and the YouTube app open |
| VirtualBox on Windows (`vm/Install-TV.cmd`) | The script's steps were checked against stand-ins, and its VirtualBox commands with VirtualBox 7.0 on Linux. Connecting the disk to a running machine and the bridged network not tested |
| Installing over Windows or an earlier installation | Not tested |
| Updates from the internet | GitHub builds, signs and drafts them (`.github/workflows/release.yml`); a TV in VirtualBox went from 0.2.0 to 0.2.2 with it |
| All apps together (Netflix, Prime Video, Apple TV, Disney+, Plex, Spotify) in one image | Tested in QEMU without internet: each opens, Netflix's web half opens and Back returns, remove and add again works, an old sign-in moves. None has met its real service yet |
| Web apps know the TV's time zone | Tested in QEMU. Whether it ends YouTube's stop after a minute (error 5) is for a real TV to show |
| Graphics card in VirtualBox, and the screen's size (`vm-graphics`) | Screen size works. With VirtualBox 7.2's 3D on, 0.2.2 shows a blank picture, so 3D must stay off; later versions ignore it |
| Sound in VirtualBox | Needs the AC97 card, which the scripts set. With Intel HD Audio, VirtualBox 7.2 gives no sound and videos stop at the first frame |
| `vm/windows/SmartTV.ps1`: screen, remote, start with Windows | Used on Windows 11 with VirtualBox 7.2: backup, power, screen, mouse. The remote, the keyboard focus and a fresh start are not confirmed yet |

## Apps (services/appd, apps/catalog)

Run with `services/appd/tests/` (setup.sh, then e2e.py) in an Ubuntu 26.04 container with real systemd, sway and the real
settings service, using Chrome for Testing 159. No GPU, sound, AppArmor or real remote there.

| Item | State |
|---|---|
| Launch, bring forward, home, close, return to the opening app, appd restart | Tested |
| Freeze web video apps in the background; music keeps running | Tested (unit state; no sound device) |
| Recovery: app crash, browser crash, dead page, app that never opens | Tested |
| Sandbox: files, D-Bus, capabilities; the browser's own sandbox inside it | Tested. With AppArmor active in the complete image (VM, d3a6758), real Chrome opens YouTube and Netflix with no denials |
| Apps quit properly when closed, also from the background, so a cookie set seconds before is kept | Tested, with real Chrome too. Power-off: cookies kept in the container and, with these files added by hand, in the image, where emulation was so slow that both apps hit the 10 second limit. Flatpak apps' settings and real sign-ins not checked |
| Remote navigation updates with the TV in existing browser profiles | Tested by hand once |
| Sandbox: files, D-Bus, capabilities; the browser's own sandbox inside it | Tested. Under AppArmor in the image too (see below) |
| Chrome download, signature checks, tampering | Tested against a local repository, and once against Google's by the Chrome test |
| Flatpak install, run, close, uninstall | Tested with a small local app, and Plex installed and opened from Flathub by the Chrome test |
| Remote navigation: focus, scrolling, frames, pointer, keyboard, lists, player, Back, offline page | Tested on test pages. On YouTube (signed out) and Twitch only partly, by the Chrome test; other services only up to sign-in |
| Profiles: separate data, allowed apps, apps close on switching | Tested |
| H.264 preference on PCs without VP9 decoding | Tested in the browser, not with YouTube or on the OptiPlex |
| Logos downloaded from the services | Mechanism tested; addresses not run through appd |
| Automatic updates | Code only |
| Any streaming service signed in | Not tested |

## Spotify app (apps/spotify)

Spotify and its player are stand-ins: their sites could not be reached.

| Part | State |
|---|---|
| Keys, sign-in, download of the player, pairing, home, search, library, album, playlist, artist, playing, queue, background, renewal after 90 days, sign-in ended by Spotify | Tested with `apps/spotify/tests/test_spotify.py` |
| A real sign-in, the real player and its sound | Not tested |
## Netflix, Prime Video, Apple TV and Disney+ (apps/stream)

Native browsing with titles from TVmaze (and TMDB with the viewer's key); playing in the service's web player. Run with the tests in
`apps/stream/tests`, against stand-ins only. Not tested: TVmaze, TMDB and the four sites themselves, a subscription, and removing and
adding a native app again (new in appd) on a real image. Sign-ins made in the earlier website apps move to the `-web` apps when appd starts.

## Plex app (apps/plex)

No real Plex server was available: plex.tv and the server are stand-ins that follow Plex's published API.

| Part | State |
|---|---|
| First screen without a server, code sign-in, home, libraries, sorting, films, cast, series, search, marking as watched, server lost and back, "Skip intro", "Next episode" | Tested with `apps/plex/tests/test_plex.py`, with the real media service and player |
| A real Plex server, playing from it, converting, several servers | Not tested |

## YouTube app (apps/youtube)

Run with the tests in `apps/youtube/tests`. YouTube and Google are stand-ins everywhere: their sites could not be reached.

| Item | State |
|---|---|
| Screens: setup, sign-in, home, subscriptions, library, channel, search, account | Driven with remote keys against a stand-in API |
| Sign-in, token refresh, quota and network errors, history | Tested against a stand-in |
| Player page: keys, seeking, pointer, errors, signing in, recovery | Tested in Chromium with a stand-in for YouTube's player |
| The app, appd and real Chrome together | Not tested |
| Real YouTube playback, a real Google sign-in, Premium without adverts, hardware decoding | Not tested |

## Tools app (apps/tools)

Run with `apps/tools/tests/logic.mjs` (sums, node) and `apps/tools/tests/run.py` (every tool with remote keys, real settingsd and remoted).

| Item | State |
|---|---|
| All 23 tools | Opened and used with keys |
| Rates (frankfurter.dev), stations (radio-browser.info), Wiktionary, news feeds | Against stand-ins that answer as their documentation says; the real sites could not be reached |
| In the complete image in a VM | Opens; a timer rings with sound over the home screen and stops with OK. A screenshot lands in Photos |
| Radio and sleep sounds | The players start with the right sound; ffplay played a local stream and the filters make sound. Not heard on a TV |

## Home screen and shared interface (shell, ui)

Run with `shell/tests/test_shell.py` (real keys in headless sway, stand-in services) and `shell/tests/perf.py`.

| Item | State |
|---|---|
| Home rows, app launch, install, reorder, search, quick settings, profiles and PIN, power menu, screensaver, shell restart | Tested with stand-in services |
| Designs, home layouts, backgrounds, screensavers | Every one drawn and walked through with keys. In software on one core of the build machine the heaviest screensaver (fire) needs about 95% of a core, most 55 to 80%, the home screen 0% |
| Picture of the day | Against a stand-in; Wikipedia could not be reached |
| Forecast, greeting, note, countdown, second clock, "Surprise me", night light, dimmer, picture off, screenshots, "What's new" | Tested with stand-in services |
| A child's TV time and bedtime | Time's up, the PIN and 30 more minutes tested; the counting minute by minute and bedtime not run through a whole evening |
| Alarms, timers and reminders over other apps | Tested with stand-in services; the sound itself has not been heard |
| Weather on the screensaver | Tested against a stand-in; Open-Meteo could not be reached from the build machine |
| First-start setup: Wi-Fi, wired, offline, apps, browser terms | Tested with stand-in services. The test sound's playback has not been heard |
| Shell with the real settings and media services | Tried by hand once; the app service was a stand-in |
| Service logos on tiles | Seen with the real files |
| Response | Software rendering only: usually 15 to 70 ms from the key reaching the shell to the next frame, but a key pressed during an animation can wait 100 to 300 ms first. Not measured on a GPU or the OptiPlex |
| Shell inside the complete image | Setup, home, apps, search, quick settings, power menu, settings and library opened in a VM with the real services. Service logos show there when their files are copied in; the VM could not reach the services' sites to download them |
| Memory | About 250 MB at start and up to 320 MB after menus were opened, with software rendering, whose compiler alone is about 60 MB. Not measured on a GPU |
| Installer screens | Driven with keys against a stand-in service, and used for a real installation to a SATA disk in a VM. Failure screen not seen |
| Voice search | Not built |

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
| SMB and NFS folders: password, guest, listing, server lost and back | Tested in a VM with real Samba and NFS servers on Ubuntu's kernel (`services/mediad/tests/shares-vm.sh`). No real NAS or Windows PC |
| Hardware decoding, sound output, finding servers on the network | Not tested |
