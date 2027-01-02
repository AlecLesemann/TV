# Install SmartTV OS on a Dell OptiPlex 3020

**Installing erases everything on the disk you choose.** Copy anything you want to keep first.

## What you need

- A USB stick of 4 GB or more. It will be erased.
- The OptiPlex, connected to the TV. The 3020 tower has DisplayPort and VGA but no HDMI, so you need a
  **DisplayPort to HDMI adapter**. DisplayPort also carries the sound; VGA does not.
- A network cable. The 3020 has no built-in Wi-Fi or Bluetooth. Both work through USB adapters, if Linux supports them.
- A USB keyboard for steps 2 and 3. Afterwards a USB remote is enough. An infrared remote needs a USB receiver.

## 1. Write the USB stick

On Windows, Mac or Linux, open [balenaEtcher](https://etcher.balena.io), choose the `SmartTV-OS-….iso` file (from
[Releases](https://github.com/AlecLesemann/TV/releases/latest)), choose the USB
stick, and start. In Rufus, choose "DD image" when it asks. Copying the file onto the stick does not work.

## 2. Set up the OptiPlex

1. Turn it on and press **F2** repeatedly until System Setup opens.
2. Under General, Boot Sequence, set **Boot List Option** to **UEFI**.
3. Under Secure Boot, make sure Secure Boot is **Disabled**.
4. Under SATA Operation, choose **AHCI**.
5. Optional: under Power Management, set AC Recovery to **Last Power State**.
6. Choose Apply, then Exit.

If Windows is on the disk and you want to keep using it, stop here: changing these settings can keep it from starting, and
installing removes it.

## 3. Try it, update or install

The USB stick offers up to three things:

- **Try without installing** runs the TV from the stick and changes nothing on the PC. It forgets everything when turned off.
- **Update**, when the PC already has an older SmartTV OS. Apps, sign-ins and settings stay. If the new version does not
  start, the TV returns to the old one by itself.
- **Erase and install**, described here:

1. Plug in the USB stick, turn the PC on and press **F12** repeatedly. Choose the USB stick under UEFI Boot.
2. When "Install SmartTV OS" appears, press Enter or OK.
3. Choose the disk, then **Erase and install**. It takes a few minutes.
4. Remove the stick and choose **Restart**.

The TV then starts its own setup: network, time zone, picture, sound and your name. To use Netflix and the other
streaming apps, accept the download of Google Chrome when it asks.

## If something goes wrong

| Problem | Try |
|---|---|
| The stick is not in the F12 list | Write it again with balenaEtcher, and check that Boot List Option is UEFI |
| "No bootable device" after installing | F2, General, Boot Sequence: check that UEFI is chosen and "SmartTV OS" is ticked |
| Black screen | Use DisplayPort instead of VGA, and try another adapter |
| No sound | Settings, Sound: choose the DisplayPort or HDMI output |
| A system update fails to start | Wait. After three tries it returns to the previous version by itself |

Streaming services limit picture quality in browsers on Linux: expect SD to 1080p depending on the service, not 4K.

# Run SmartTV OS in VirtualBox on Windows

1. Install [VirtualBox](https://www.virtualbox.org/wiki/Downloads).
2. Put `Install-TV.cmd` and the ISO (whole, or all of its parts) in one folder, run the script and choose 1. It makes the TV,
   or updates it and keeps its data. Choose 2 to get the ISO for a USB stick.

The TV gets its own address on the home network, and a second adapter goes through the PC in case Wi-Fi refuses that.

| Problem | Try |
|---|---|
| Videos stop at the first frame, or there is no sound | With the TV off: Settings, Audio, Audio Controller: **ICH AC97** |
| Blank screen after the start | With the TV off: Settings, Display: turn **3D Acceleration** off |
| Everything is slow, and VirtualBox shows a turtle | Windows' own hypervisor is in the way. `bcdedit /set hypervisorlaunchtype off` in an administrator terminal and a restart turn it off. WSL, Docker and some Windows protections then stop working, until you set it to `auto` and restart |

# Run SmartTV OS in a virtual machine on Ubuntu

For Ubuntu 22.04 or newer on a 64-bit Intel or AMD PC, with 12 GB of free disk space and 8 GB of memory.

1. Put `install-smarttv.sh` (in [vm/](../vm/install-smarttv.sh)) and the installer in your Downloads folder. The installer can be
   `SmartTV-OS-0.1.1.iso` or its 3 parts. Without it, the script downloads it.
2. Open a terminal and run `bash ~/Downloads/install-smarttv.sh`. It asks for your password to install QEMU.

It makes the virtual TV, starts it, and adds **SmartTV OS** to your apps. The TV's disk is a file in
`~/.local/share/smarttv-os`; your real disks are not opened. Running the script again keeps the TV,
and a newer script also brings it to that script's version without losing settings.

- Keys: arrows, Enter and Esc. Ctrl+Alt+F leaves full screen, and Ctrl+Alt+G gives the mouse back.
- Turn the TV off with its own power menu, not by closing the window. Don't use sleep: the picture may not come back.
- Black or broken picture: right-click SmartTV OS in your apps and choose **Start without the graphics chip**.
- `bash install-smarttv.sh --reset` makes a new TV, and `--remove` deletes it.
- Video is decoded by the processor, so the virtual TV is slower than the same PC running SmartTV OS directly.

## Open the TV by itself on one screen

`vm/windows/SmartTV.cmd` (keep `SmartTV.ps1` next to it) sets this up for the TV in VirtualBox. Choose 1: it copies the TV to a
backup, gives it more processors and memory and the PC's graphics card, asks for the screen and the remote, and starts
the TV with Windows. Start it again to choose another screen or remote, or to turn the start with Windows off.

# Publish an update for TVs

TVs look for updates in the newest published release on GitHub, and take only files signed with the key whose public half
is `image/update-key.gpg`.

1. Raise `image/version` and push. GitHub builds and signs that version (`.github/workflows/release.yml`), and adds it to
   the Releases page as a draft.
2. Open the draft and press "Publish release". TVs find it from then on, in Settings or by themselves.

The repository secret `TVOS_UPDATE_SECRET` holds the key: an exported OpenPGP private key, or 32 random bytes in base64. Keep a copy
somewhere safe. Without it, TVs need one installation from a disc image with a new key.
