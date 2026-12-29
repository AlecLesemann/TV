# Status

Only list something as working here once it has been run.

| Item | State |
|---|---|
| Architecture and interfaces | Settled |
| Input service (inputd) | Tested in a VM on the real kernel with emulated devices: remotes, holds, gamepad, keyboard, 2.4 GHz air mouse, infrared, HDMI-CEC, learning buttons. No real remote has been tried |
| Settings services (settingsd) | Tested with real sway, PipeWire, NetworkManager and a simulated Wi-Fi network. Bluetooth, suspend and power off were tested against stand-ins only; USB drives not at all |
| Settings app | All 15 sections opened and driven with remote keys against the services above; the resolution question with its countdown in a VM |
| Global keys | Tested in a VM from an emulated remote through the kernel and sway to tvosctl: Home, quick settings, search, power, volume, mute |
| Factory reset, polkit rules, systemd units of these services | Written, not run |
| Everything else | Not built yet |
