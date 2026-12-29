#!/bin/bash
# Sets up SmartTV OS in a virtual machine on Ubuntu 22.04 or newer and adds it to the app menu.
#   bash install-smarttv.sh             set up, then start the TV. Safe to run again: an existing TV is kept
#   bash install-smarttv.sh --reset     delete the virtual TV with its settings and sign-ins, and make a new one
#   bash install-smarttv.sh --remove    delete everything this script made (the installed Ubuntu packages stay)
# The TV's disk is an ordinary file in ~/.local/share/smarttv-os. No real disk is ever opened.
set -euo pipefail

VERSION=0.1.0
ISO=SmartTV-OS-$VERSION.iso
SHA256=76068d66bf3f306aa87557fd18bd340f3eae9d7cb79ccf50bd484daa54cc00ef
URL=https://github.com/AlecLesemann/TV/releases/download/v$VERSION/$ISO
DATA=${XDG_DATA_HOME:-$HOME/.local/share}
DIR=$DATA/smarttv-os
MENU=$DATA/applications/smarttv-os.desktop
CMD=$HOME/.local/bin/smarttv
export PATH=$PATH:/usr/sbin:/sbin

say() { printf '\n\033[1m%s\033[0m\n' "$*"; }
die() { printf '\n\033[1;31mStopped:\033[0m %s\n' "$*" >&2; exit 1; }
running() { [ -e "$DIR/lock" ] && ! flock -n "$DIR/lock" true; }
confirm() { local a; read -r -p "$1 Type yes to continue: " a </dev/tty || a=; [ "$a" = yes ] || die "nothing was deleted."; }

main() {
  local mode=${1:-}
  case $mode in ''|--reset|--remove) ;; *) die "unknown option $mode. Use --reset, --remove or nothing." ;; esac
  [ "$(id -u)" != 0 ] || die "run this without sudo. It asks for your password when it needs it."
  [ "$(uname -m)" = x86_64 ] || die "this PC's processor is $(uname -m), and the TV system needs a 64-bit Intel or AMD one."
  command -v apt-get >/dev/null || die "this script is for Ubuntu."
  ! running || die "the TV is running. Turn it off with its power menu first."
  if [ "$mode" = --remove ]; then
    confirm "This deletes the virtual TV with its settings and sign-ins."
    rm -rf "${DIR:?}"; rm -f "$MENU" "$CMD"; say "Removed."; exit
  fi
  if [ "$mode" = --reset ] && [ -e "$DIR/disk.img" ]; then
    confirm "This deletes the virtual TV with its settings and sign-ins, and makes a new one."
    rm -f "$DIR/disk.img" "$DIR/firmware.fd"
  fi
  mkdir -p "$DIR"
  packages
  kvm
  if [ -f "$DIR/disk.img" ]; then say "The virtual TV already exists, so it is kept."; else get_iso; make_disk; fi
  launcher
  say "Done. Starting the TV."
  echo "Next time, open SmartTV OS from your apps, or run: $CMD"
  echo "Use the arrow keys, Enter and Esc. Ctrl+Alt+F leaves full screen. Turn the TV off with its own power menu."
  exec "$CMD"
}

packages() {
  local p missing=()
  for p in qemu-system-x86 qemu-system-gui qemu-system-modules-opengl libegl1 libgl1 libgles2 libgl1-mesa-dri ovmf xorriso mtools dosfstools fdisk e2fsprogs curl; do
    dpkg-query -W -f='${Status}' $p 2>/dev/null | grep -q 'ok installed' || missing+=("$p")
  done
  [ ${#missing[@]} -gt 0 ] || return 0
  say "Installing what the virtual machine needs: ${missing[*]}"
  sudo apt-get update || echo "The package lists could not be refreshed. Trying with the existing ones."
  sudo apt-get install -y "${missing[@]}" || die "Ubuntu could not install the packages. Its message is above."
}

kvm() {
  if [ ! -e /dev/kvm ]; then
    sudo modprobe kvm_intel 2>/dev/null || sudo modprobe kvm_amd 2>/dev/null || true
  fi
  [ -e /dev/kvm ] || die "this PC's virtualization is off. Restart, open the BIOS setup (often F2 or Del), turn on Virtualization (Intel VT-x or AMD-V), and run this again. If this Ubuntu is itself a virtual machine, turn on nested virtualization for it."
  [ -w /dev/kvm ] || id -nG "$USER" | grep -qw kvm || { say "Allowing your user to run virtual machines"; sudo usermod -aG kvm "$USER"; }
}

good() { [ "$(sha256sum < "$1" | cut -d' ' -f1)" = $SHA256 ]; }

# Sets FROM to the ISO: next to where you are, in Downloads (whole or in 3 parts), or downloaded.
get_iso() {
  [ "$(df --output=avail -B1G "$DIR" | tail -1)" -ge 12 ] || die "there is not enough free space. The TV needs 12 GB to start with, and more as it fills up."
  local d dl; dl=$(xdg-user-dir DOWNLOAD 2>/dev/null || echo "$HOME/Downloads")
  for d in "$PWD" "$dl" "$DIR"; do
    if [ -f "$d/$ISO" ]; then
      say "Checking $d/$ISO"
      if good "$d/$ISO"; then FROM=$d/$ISO; return; fi
      echo "It is incomplete or damaged, so it is not used."
    fi
    if [ -f "$d/$ISO.part1" ] && [ -f "$d/$ISO.part2" ] && [ -f "$d/$ISO.part3" ]; then
      say "Joining the 3 parts in $d"
      cat "$d/$ISO".part[123] > "$DIR/$ISO"
      if good "$DIR/$ISO"; then FROM=$DIR/$ISO; return; fi
      rm -f "$DIR/$ISO"; echo "One of the parts is incomplete or damaged, so they are not used."
    fi
  done
  say "Downloading the TV system (1.4 GB)"
  curl -fL --retry 3 -C - -o "$DIR/$ISO.download" "$URL" ||
    die "the TV system could not be downloaded. Check the internet connection. You can also put $ISO.part1, .part2 and .part3 from the project into $dl and run this again."
  good "$DIR/$ISO.download" || { rm -f "$DIR/$ISO.download"; die "the download is damaged. Run this again to repeat it."; }
  mv "$DIR/$ISO.download" "$DIR/$ISO"; FROM=$DIR/$ISO
}

# The same partitions as the TV's own installer makes (image/repart.d), written into a file.
make_disk() {
  say "Making the virtual TV"
  local t=$DIR/new m=1048576 slot=tvos_$VERSION
  rm -rf "${t:?}"; mkdir -p "$t"
  xorriso -osirrox on -indev "$FROM" -extract /tvos "$t/tvos" >"$t/log" 2>&1 || { cat "$t/log"; die "the TV system could not be unpacked."; }
  chmod -R u+w "$t/tvos"
  truncate -s 40G "$t/disk.img"
  sfdisk -q "$t/disk.img" >/dev/null <<E
label: gpt
start=1MiB, size=1GiB, type=C12A7328-F81F-11D2-BA4B-00A0C93EC93B, name=tvos-esp
size=5GiB, type=4F68BCE3-E8CD-4DB1-96E7-FBCAF984B709, name=$slot
size=5GiB, type=4F68BCE3-E8CD-4DB1-96E7-FBCAF984B709, name=_empty
type=0FC63DAF-8483-4772-8E79-3D69D8477DE4, name=tvos-data
E
  truncate -s 1G "$t/esp.img"
  mkfs.vfat -F 32 -n TVOS-ESP "$t/esp.img" >/dev/null
  mcopy -s -i "$t/esp.img" "$t"/tvos/esp/* ::/
  dd if="$t/esp.img" of="$t/disk.img" bs=1M seek=1 conv=notrunc,sparse status=none
  dd if="$t/tvos/root.erofs" of="$t/disk.img" bs=1M seek=1025 conv=notrunc status=none
  local start=$(((1025 + 5120 * 2) * m))
  mke2fs -q -F -t ext4 -L tvos-data -E offset=$start "$t/disk.img" $(((40 * 1024 * m - start - m) / 1024))k
  cp /usr/share/OVMF/OVMF_VARS_4M.fd "$DIR/firmware.fd"
  mv "$t/disk.img" "$DIR/disk.img"          # last, so that an interrupted run starts over
  rm -rf "${t:?}"; rm -f "$DIR/$ISO"
}

launcher() {
  mkdir -p "$(dirname "$CMD")" "$(dirname "$MENU")"
  cat > "$DIR/start" <<'E'
#!/bin/bash
# Starts the virtual TV. --no-gpu does not use the graphics chip, for when the picture is black or broken.
cd "$(dirname "$(readlink -f "$0")")" || exit
log=$PWD/log
fail() {
  echo "SmartTV OS: $1" >&2
  [ ! -t 2 ] && command -v zenity >/dev/null && zenity --error --title "SmartTV OS" --text "$1" 2>/dev/null
  exit 1
}
if [ ! -w /dev/kvm ]; then
  [ -e /dev/kvm ] || fail "Virtualization is off in this PC's BIOS setup."
  # The kvm group only counts after signing in again; sg applies it now.
  [ -z "$TV_SG" ] && getent group kvm | grep -qw "$USER" && TV_SG=1 exec sg kvm -c "$(printf '%q ' "$PWD/start" "$@")"
  fail "Your user may not run virtual machines yet. Restart the PC and try again."
fi
exec 9>lock; flock -n 9 || fail "The TV is already running."
mem=4096; [ "$(awk '/MemTotal/{print int($2 / 1024)}' /proc/meminfo)" -ge 7000 ] || mem=2560
cpus=$(nproc); [ "$cpus" -le 4 ] || cpus=4
sound=none; [ -S "${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/pulse/native" ] && sound=pa
tv() { # display device, display
  qemu-system-x86_64 -name "SmartTV OS" -machine q35 ${TV_ACCEL:--accel kvm -cpu host} -m $mem -smp $cpus \
    -vga none -device "$1,xres=1920,yres=1080" -display "$2" \
    -drive if=pflash,format=raw,readonly=on,file=/usr/share/OVMF/OVMF_CODE_4M.fd -drive if=pflash,format=raw,file=firmware.fd \
    -drive if=none,id=d0,file=disk.img,format=raw,discard=unmap -device virtio-blk-pci,drive=d0,bootindex=1 \
    -device qemu-xhci -device usb-kbd -nic user,model=virtio-net-pci \
    -audiodev $sound,id=a -device intel-hda -device hda-duplex,audiodev=a $TV_ARGS 9>&- 2>"$log"
}
if [ "$1" != --no-gpu ]; then
  began=$SECONDS
  (tv virtio-vga-gl gtk,gl=on,full-screen=on) 2>/dev/null && exit
  # Some graphics drivers can't do this. A failure after the start has another reason.
  [ $((SECONDS - began)) -lt 15 ] || fail "The TV stopped unexpectedly. $(tail -n 3 "$log")"
  echo "The graphics chip can't be used, so the picture will be slower. Reason: $(tail -n 1 "$log")" >&2
fi
(tv virtio-vga gtk,full-screen=on) 2>/dev/null || fail "The TV could not start. $(tail -n 3 "$log")"
E
  chmod +x "$DIR/start"
  ln -sfn "$DIR/start" "$CMD"
  cat > "$MENU" <<E
[Desktop Entry]
Type=Application
Name=SmartTV OS
Comment=The TV in a virtual machine
Exec="$DIR/start"
Icon=video-display
Categories=AudioVideo;Video;
Actions=nogpu;

[Desktop Action nogpu]
Name=Start without the graphics chip
Exec="$DIR/start" --no-gpu
E
}

main "$@"
