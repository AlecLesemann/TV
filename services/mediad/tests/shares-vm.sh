#!/bin/sh
# Runs shares.py in a small VM: Ubuntu's kernel over a read-only view of this system. Run as root in an Ubuntu container
# with qemu-system-x86 busybox-static cpio kmod zstd samba smbclient cifs-utils nfs-common nfs-kernel-server ffmpeg
# python3-dbus. $1: directory with an unpacked linux-image and linux-modules package.
set -e
K=$(realpath "$1"); T=$(realpath "$(dirname "$0")"); W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
V=$(ls "$K/usr/lib/modules"); mkdir -p "$W/bin" "$W/m" "$W/lib/modules"
cp /bin/busybox "$W/bin/"
i=0; for m in 9pnet_virtio 9p overlay; do modprobe -d "$K/usr" -S "$V" --show-depends $m; done | awk '/^insmod/ && !s[$2]++ {print $2}' | while read -r f; do
  i=$((i + 1)); zstd -qdc "$f" > "$W/m/$(printf %02d $i).ko"; done
cat > "$W/init" <<X
#!/bin/busybox sh
/bin/busybox mkdir -p /proc /sys /dev /l /u /r; /bin/busybox --install -s /bin; export PATH=/bin
mount -t proc p /proc; mount -t sysfs s /sys; mount -t devtmpfs d /dev
for m in /m/*; do insmod \$m; done
mount -t 9p -o ro,trans=virtio,version=9p2000.L,msize=262144,cache=loose host /l || poweroff -f
mount -t tmpfs t /u; mkdir -p /u/u /u/w; mount -t overlay -o lowerdir=/l,upperdir=/u/u,workdir=/u/w o /r
for d in proc sys dev; do mount --move /\$d /r/\$d; done
mount -t tmpfs t /r/run; mount -t tmpfs t /r/tmp; mkdir -p /r/dev/pts /r/lib/modules; mount -t devpts x /r/dev/pts; ip link set lo up
rm -f /r/usr/lib/modules/$V; ln -s $K/usr/lib/modules/$V /r/usr/lib/modules/$V
exec switch_root /r /usr/bin/env PATH=/usr/sbin:/usr/bin:/sbin:/bin LANG=C.UTF-8 PYTHON_COLORS=0 TVOS_BIN=${TVOS_BIN:-/work/target/release} sh -c 'modprobe cifs; modprobe nfsv4; modprobe nfsd; python3 $T/shares.py; echo o > /proc/sysrq-trigger; sleep 9'
X
chmod +x "$W/init"; (cd "$W" && find . | cpio -o -H newc --quiet) > "$W.img"
[ -w /dev/kvm ] && A="-accel kvm -cpu host" || A="-accel tcg,thread=multi -cpu Nehalem"
timeout 900 qemu-system-x86_64 $A -m 2048 -smp 4 -display none -vga none -nic none -serial stdio -monitor none -no-reboot \
  -kernel "$K"/boot/vmlinuz-* -initrd "$W.img" -append "console=ttyS0 quiet panic=-1" \
  -fsdev local,id=h,path=/,security_model=none,readonly=on,multidevs=remap -device virtio-9p-pci,fsdev=h,mount_tag=host | tee "$W.log"
grep -q "RESULT pass" "$W.log"; r=$?; rm -f "$W.img" "$W.log"; exit $r
