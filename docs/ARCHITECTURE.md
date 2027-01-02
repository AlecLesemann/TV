# SmartTV OS architecture

The contract between the work areas. Change an interface here and in `interfaces/` in the same commit, and keep
changes additive. Status: interfaces are settled; what is implemented and tested is listed in `docs/STATUS.md`.

## 1. Decisions

| Area | Choice | Why, and what was rejected |
|---|---|---|
| Base | Ubuntu 26.04 LTS (kernel 7.0, Mesa 26, systemd 259, Qt 6.10), x86-64 baseline | Current Intel drivers and long support. Not Debian stable (older graphics stack); not Yocto/Buildroot (no Chrome, large maintenance cost). |
| Root filesystem | Read-only EROFS image, two slots (A/B), one writable data partition | A failed update or power cut cannot corrupt the system. |
| Boot | UEFI, systemd-boot, one unified kernel image (UKI) per version, with boot counting | Falls back to the previous version when a new one fails to boot. Legacy BIOS boot is not supported. Images are unsigned, so Secure Boot must be off for now. |
| Updates | `systemd-sysupdate` writes the inactive slot and its UKI | No custom updater. Apps update separately from the OS. |
| Compositor | sway 1.11 (wlroots), driven over its IPC, no visible desktop features | Gives layer-shell overlays above apps, output modes and key bindings. cage cannot do overlays; a custom compositor is not justified. Only `appd` and `settingsd` may talk to sway, so it can be replaced. |
| UI | Qt 6 / QML, compiled C++ hosts | GPU scene graph, built-in key focus, modest memory use. A browser-based shell would cost several hundred MB more. |
| Services | Rust, D-Bus (zbus), run by systemd | Small, crash-isolated, restartable. |
| Web apps | One browser process per app, own profile directory, behind a replaceable *runtime* (section 5) | Ubuntu ships Chromium only as a snap, without Widevine. Unmodified Google Chrome is the runtime, with Firefox as fallback; the shell must work without either. |
| Native apps | Flatpak | Sandboxed and updated independently of the read-only root. |
| Media | mpv (libmpv) with VA-API; PipeWire audio | Broadest format, subtitle and audio-track support. |

### Reference hardware: Dell OptiPlex 3020 tower (Chris's PC)

Main target: 1080p60. Memory, disk and any graphics card are not known, so plan for 4 GB RAM and a hard disk.

| Part | Consequence |
|---|---|
| 4th generation Core (Haswell), possibly a Pentium or Celeron | Build for baseline x86-64. Do not require AVX2. |
| Intel HD, HD 4400 or HD 4600 | OpenGL through Mesa's crocus driver. Vulkan on this chip is incomplete, so nothing may use it: Qt and mpv must select OpenGL. Keep blur and full-screen effects rare; prefer pre-rendered images. |
| Video decoding through the i965 VA-API driver (not iHD) | Hardware: H.264, MPEG-2, VC-1. Not in hardware: HEVC, VP9, AV1. Prefer H.264 streams wherever a service or server offers a choice, YouTube included. *To be confirmed on the PC.* |
| Optional Radeon R5 240 or R7 250 | Mesa's radeonsi; the same rules work. |
| Firmware offers UEFI and Legacy; Secure Boot is off by default | We need Boot List Option = UEFI. |
| No Wi-Fi, Bluetooth, infrared or HDMI-CEC | All need USB adapters. The UI must be complete on wired Ethernet with none of them. |
| SATA only | Test on SATA (AHCI). |

Other x86-64 PCs with UEFI and Intel or AMD graphics should work, but are secondary.

## 2. Processes

```
systemd (system)                          systemd --user, Linux user "tv" (uid 1000)
  tvos-inputd    root   org.tvos.Input1     sway              compositor
  tvos-updated   root   org.tvos.Update1    tvos-appd         org.tvos.Apps1
  tvos-installerd root  org.tvos.Installer1 tvos-settingsd    org.tvos.Settings1, Profiles1, Display1, Storage1, System1,
  tvos-session   PAM login on tty1                             Audio1, Network1, Bluetooth1, Power1
  NetworkManager, bluez, logind, udisks2    tvos-mediad       org.tvos.Media1
                                            tvos-remoted      org.tvos.Remote1 (phones as remotes, TCP port 8790)
                                            tvos-shell        org.tvos.Shell1 (home, overlays)
                                            app-<id>.service  one unit per running app
```

- `org.tvos.*` root services are on the **system** bus. Everything else is on the **session** bus.
- Bus name `org.tvos.X1` is at object path `/org/tvos/X1`, interface `org.tvos.X1`. settingsd owns several names.
- Every process has `Restart=always` (apps: never). A service must tolerate its peers being absent or restarting.
- There is one Linux user. TV profiles are data (section 6), not Linux accounts.

## 3. Source tree and ownership

Each area edits only its own directories. Shared files (marked *) take small, additive commits.

| Area | Owns | Delivers |
|---|---|---|
| UI | `ui/` (QML modules `TV.UI`, `TV.System`), `shell/` | Theme, focus components, home, search, quick settings, overlays, profile picker, on-screen keyboard |
| Apps | `services/appd/`, `apps/catalog/` | Catalogue, install/uninstall/update, browser runtime, web-app key handling |
| Media | `services/mediad/`, `apps/player/`, `apps/media/` | Library, player, photos, USB, Plex/Jellyfin, history |
| Input and settings | `services/inputd/`, `services/remoted/`, `services/settingsd/`, `apps/settings/` | Remotes, gamepads, IR, CEC, all settings pages and their backends |
| Image and QA | `image/`, `installer/`, `services/updated/`, `services/installerd/`, `tests/`, `tools/` | ISO, installer, updates, boot, VM tests, performance |
| Shared * | `interfaces/`, `docs/`, `services/common/`, `services/Cargo.toml`, `CMakeLists.txt`, `image/packages.list` | |

`apps/<name>/` directories for built-in apps are separate executables that link `ui/`. Settings and the player are
not part of the shell process, so they cannot crash it.

## 4. D-Bus conventions

Definitions are in `interfaces/dbus/*.xml` and are authoritative. Structured values are **JSON strings**
(type `s`), described in `interfaces/schema/`; scalars use D-Bus types. Times are Unix seconds and durations are
milliseconds. Errors are `org.tvos.Error.{NotFound,InvalidArgument,NotSupported,Denied,Failed}`.
Unknown JSON fields must be ignored. Long operations return at once and report through signals.

QML uses `TV.System`'s generic `DBusService` type, so no area needs its own C++ bus code.

Search has no central service. Each provider (`Apps1`, `Media1`) has `Search(query, limit) -> json` returning
`schema/search-result.json` items, and the shell merges them.

## 5. Apps

An app is a manifest (`interfaces/schema/app-manifest.json`) in `/usr/share/tvos/apps/<id>/manifest.json`, with its
icon beside it. IDs are lower-case reverse DNS or a plain word, for example `youtube`.

- `kind: native`: `exec` from the image, run with `--options JSON` added. When it is already running, `Launch` brings it
  forward and emits `OptionsReceived`. `kind: web`: `url` in the browser runtime. `kind: flatpak`: `ref`.
- `drm`, `subscription` and `limitations` must be filled in honestly; the UI shows them.
- "Install" for a web app creates its entry and data directory. "Uninstall" deletes both.

Launch: appd starts `app-<id>.service` as a transient user unit, finds the unit owning each new window from the
window's PID, and moves it full-screen to workspace `app:<id>`. The shell is on workspace `home`. Launching a running
app brings it forward. When an app exits, appd returns to `home`; on a non-zero exit it also emits
`StateChanged(id, "crashed", reason)` and the shell shows a message.

Web apps run in bubblewrap with a read-only system, their own data directory, and no D-Bus. Going home freezes them,
except music. Closing goes through `app-stop`, which asks the app itself to quit: killing the sandbox loses recent
sign-ins. At power-off appd holds a logind delay lock until all apps have quit, so always power off through logind. The browser itself is the catalogue entry `chrome` (`kind: runtime`); web apps report `needs: "chrome"`
until it is installed. Remote navigation inside web apps is a browser extension (`services/appd/webnav`), installed by
browser policy: D-pad focus, pointer (Menu), on-screen keyboard, player keys and Back.

Browser runtime: an executable at `/usr/libexec/tvos/runtime-web`, called as
`runtime-web --app-id ID --url URL --data-dir DIR [--user-agent UA]`. It must exec the browser in the foreground. Google
Chrome may not be redistributed in our image, so it is downloaded from Google to `/var/lib/tvos/runtimes/chrome` on the
TV after the user accepts its terms, with signature verification, and updated there. Never disguise the browser to raise DRM quality. Nothing else may refer to a browser.

## 6. Settings, profiles and storage

`interfaces/settings-keys.json` registers every key with type, default and scope. Add a key there before using it.
Keys of scope `profile` resolve to the active profile. `Settings1.Changed` fires for every change, and services react
to it. The settings app only writes settings or calls a typed interface (`Network1`, `Display1`, ...).

| Path | Owner | Contents |
|---|---|---|
| `/var/lib/tvos/settings.json`, `profiles.json` | settingsd | Values, written atomically |
| `/var/lib/tvos/profiles/<profile>/apps/<app>/` | appd | App and browser data |
| `/var/lib/tvos/media.db` | mediad | Library and history |
| `/var/lib/tvos/runtimes/` | appd | Browser |
| `/var/lib/tvos-system/` | root services | Remote mappings, update state |

Alarms, timers and reminders are one list, `tools.rings`, through the `Rings` singleton of `TV.System`. The Tools app writes
it and the shell rings. `family.limits` and `family.used` hold a child's time per day; `shell/qml/FamilyGuard.qml` counts.
`Clock` makes `system.timezone` the local time of every program, so JavaScript dates have the viewer's hours.

`/etc` is read-only at run time. A service that needs persistent configuration must point it into `/var/lib`.

## 7. Input and focus

`inputd` takes exclusive control of remotes, IR receivers and gamepads, and re-emits **canonical keys** from one
virtual device, `TVOS Virtual Remote`. Ordinary keyboards and mice are left alone; air-mouse receivers (letters, pointer and Back/Home in one device)
are taken over except for their pointer. Codes stay below 248 because XKB
cannot represent higher ones.

| Button | evdev code | Qt key | Handled by |
|---|---|---|---|
| Up, Down, Left, Right | `KEY_UP` ... | `Key_Up` ... | focused app |
| OK | `KEY_ENTER` | `Key_Return` | focused app |
| Back | `KEY_BACK` | `Key_Back` | focused app (also accept `Key_Escape`) |
| Menu / hold OK | `KEY_COMPOSE` | `Key_Menu` | focused app |
| Play/Pause, Stop, FF, Rewind, Next, Previous | `KEY_PLAYPAUSE`, `KEY_STOPCD`, `KEY_FASTFORWARD`, `KEY_REWIND`, `KEY_NEXTSONG`, `KEY_PREVIOUSSONG` | `Key_Media*`, `Key_Audio*` | focused app |
| Home (keyboard: Super) / hold Back | `KEY_HOMEPAGE` | none | global: `Apps1.GoHome` |
| Hold Home | `KEY_PROG1` | none | global: `Shell1.ShowOverlay("quick-settings")` |
| Search | `KEY_SEARCH` | none | global: `Shell1.ShowOverlay("search")` |
| Volume, Mute | `KEY_VOLUMEUP` ... | none | global: `Audio1.StepVolume` / `ToggleMute` |
| Power | `KEY_POWER` | none | global: `Shell1.ShowOverlay("power")` |

Global keys are sway bindings that run `tvosctl`, so they work whatever the focused app does. Back must never be
global: an app that cannot go further back should exit.

Keymaps: a manifest's `keymap` names how canonical keys are translated while that app is in front (`native` = none,
`web` = Back becomes Escape, `game` = the app reads gamepads itself and only their Home button is taken). appd calls `Input1.SetKeymap` when the foreground app changes.

Phone remote (`tvos-remoted`): a paired phone opens a page on the TV, whose keys go through `Input1.Press` and whose text
is typed by `wtype`. The port is open only while pairing or while a paired phone may connect, over IPv4, for private
addresses. The page is plain HTTP, as no browser trusts a TV's own certificate, so nothing on the network may be secret:
the code on the screen (80 random bits, one use, five minutes) never leaves the two devices, each command is encrypted,
authenticated and numbered, and `Host` must be an address. That holds against listening, guessing, replaying and
websites. Answers that say something about the TV (apps, lists) are encrypted with keys of their own. It does not hold against someone inside the home network who can alter traffic while the page loads.

Focus rules for all UI: exactly one visibly focused item at all times; focus never lands on a hidden or disabled item;
returning to a screen restores its last focus; everything is reachable with the D-pad, OK and Back; mouse hover moves
focus instead of adding a second highlight.

## 8. UI rules

Lay out in a 1920x1080 logical space; 4K uses output scale 2. Keep content inside a 5% overscan margin. Use only
`Theme` for colours, spacing, type and durations. Body text is at least 24 px. Animate only opacity and transforms.
Budgets on the target: 60 fps in the shell, shell under 250 MB resident, key press to visible focus under 50 ms.

Designs: `Theme` has a table of designs, chosen with `look.design` (and `look.night_design` for the evening); `aurora` is the
original and the default. Further `look.*` keys change single things. Never write a colour that only fits a dark design: use
`Theme`'s names. An app with a look of its own sets `Theme.forced`. Scenes and screensavers are one small shader each in
`ui/tv/shaders`, drawn at low resolution, because some TVs draw with the processor.

`Shell1.ShowOverlay` knows `quick-settings`, `search`, `power`, `profiles`, `screensaver`, `picture-off`, `forecast` and `whats-new`.

Overlays (volume, quick settings, power, toasts) are layer-shell surfaces of `tvos-shell` and appear above apps.

## 9. Disk layout, boot and install

GPT, defined once in `image/repart.d/` and used by both the image build and the installer:

| Partition | Label | Size | Format |
|---|---|---|---|
| ESP | `tvos-esp` | 1 GiB | FAT32: systemd-boot, `EFI/Linux/tvos_<version>.efi` |
| Slot A | `tvos_<version>` | 5 GiB | EROFS root |
| Slot B | `_empty` | 5 GiB | |
| Data | `tvos-data` | rest | ext4, mounted at `/var` |

The kernel command line inside each UKI names its own root by `PARTLABEL`, so a kernel can never start with the wrong
root. Boot goes firmware, systemd-boot (no menu), UKI, `tvos-session.service`, sway, shell. Target: under 15 s from
firmware to a usable home screen on an SSD. The ISO boots the same root with `tvos.installer` on the command line, and
the shell then starts the installer instead of home.

## 10. Build and test

Everything runs from local scripts, with no hosted CI. `tools/tv` is the entry point:

Integration: `main` is what the image is built from. Commit to your own directories, rebase, and push to `main`, or push
a branch and ask the image thread to merge it. `tools/tv build` and `tools/tv test` must pass first. Add run-time packages
to `image/packages.list` under your area's heading and build packages to `image/builder-packages.list`. Files for the
root filesystem go in `image/overlay/`, or are installed by CMake.

| Command | Does |
|---|---|
| `tools/tv builder` | Creates the Ubuntu 26.04 build chroot (once) |
| `tools/tv build` | Compiles all code in the chroot and installs into `out/stage` |
| `tools/tv test` | Unit tests |
| `tools/tv image` | Builds `out/tvos.img` |
| `tools/tv vm-test` | Boots the image in QEMU and drives it with keys |

Requires root on a Debian or Ubuntu host. KVM is used when present and is not required.
