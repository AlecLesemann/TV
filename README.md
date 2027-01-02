# SmartTV OS

A TV operating system for ordinary PCs. It starts straight into a TV interface that you use with a remote. It runs from
its own disk on a PC next to your TV, or in VirtualBox on Windows.

- **Made for a remote:** home screen, search, settings, music and a library for your own videos and photos. USB remotes,
  air mice, gamepads, keyboards, infrared and HDMI-CEC are supported.
- **YouTube as a TV app:** your subscriptions, library, channels and search, with a player made for a remote.
- **Spotify:** your library, search and what is playing, with Spotify's own player. It needs Spotify Premium and two free keys
  of your own.
- **Netflix, Prime Video, Apple TV and Disney+:** browse and search with the remote. The titles themselves play in each
  service's own web player, and each needs its own subscription.
- **Plex:** the films, series and music on your own Plex server.
- **Other services** such as Twitch and Crave open as their websites in Google Chrome, steered by the remote.
- **Updates itself** from this page's releases, and goes back to the previous version if the new one does not start.

It is young software: see [what has been tested](docs/STATUS.md).

## Get it

You need a 64-bit Intel or AMD PC with UEFI. Download from [Releases](https://github.com/AlecLesemann/TV/releases/latest).

| Where | How |
|---|---|
| A PC next to your TV | Write the ISO to a USB stick and start the PC from it. You can try it without installing. [Guide](docs/INSTALL.md) |
| VirtualBox on Windows | Run the setup script. [Guide](docs/INSTALL.md#run-smarttv-os-in-virtualbox-on-windows) |
| A virtual machine on Ubuntu | Run the setup script. [Guide](docs/INSTALL.md#run-smarttv-os-in-a-virtual-machine-on-ubuntu) |

**Installing on a PC erases the disk you choose.**

## YouTube needs one setup step

The YouTube app uses Google's official interface, and for that every owner makes their own free access key in Google Cloud.
The app shows the steps and a page on your network where you paste the key from your phone or PC. The key stays on your TV.

## Limits

- Streaming services limit the picture quality in browsers on Linux. Don't expect 4K from them.
- In VirtualBox the processor draws and decodes everything, so video is heavier there than on a real PC.

## Build it, or make your own version

[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) explains the parts. On Ubuntu, as root: `tools/tv all`.

TVs only accept updates signed with the key they were built with. If you publish your own version, change
`image/update-url` and `image/update-key.gpg` first: see [Publish an update](docs/INSTALL.md#publish-an-update-for-tvs).

SmartTV OS is not connected to or approved by YouTube, Google, Netflix or any other service. Their names and logos belong
to them. The Manrope and Phosphor fonts come with their own licenses in [ui/tv/fonts](ui/tv/fonts).
