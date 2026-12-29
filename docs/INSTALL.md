# Install SmartTV OS on a Dell OptiPlex 3020

**Installing erases everything on the disk you choose.** Copy anything you want to keep first.

## What you need

- A USB stick of 4 GB or more. It will be erased.
- The OptiPlex, connected to the TV. The 3020 tower has DisplayPort and VGA but no HDMI, so you need a
  **DisplayPort to HDMI adapter**. DisplayPort also carries the sound; VGA does not.
- A network cable. The 3020 has no built-in Wi-Fi or Bluetooth. Both work through USB adapters, if Linux supports them.
- A USB keyboard for steps 2 and 3. Afterwards a USB remote is enough. An infrared remote needs a USB receiver.

## 1. Write the USB stick

On Windows, Mac or Linux, open [balenaEtcher](https://etcher.balena.io), choose `SmartTV-OS-0.1.0.iso`, choose the USB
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

## 3. Install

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
