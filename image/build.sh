# Sourced by tools/tv: builds $OUT/tvos.img from the packages, overlay and compiled stage.
# Outputs also feed the ISO and updates: $OUT/tvos_$VERSION.root.erofs and $OUT/tvos_$VERSION.efi.
[ -d "$OUT/stage" ] || die "run 'tools/tv build' first"
BASE=${WORK:?}/base
ROOT=${WORK:?}/rootfs

# 1. Base system, cached until the package list changes.
pkgs=$(grep -v '^#' "$REPO/image/packages.list" | xargs)
want=$(echo "$pkgs" | sha256sum | cut -c1-16)
in_chroot() { # directory, shell code
  unshare -m bash -c '
    set -e; r=$1; mount --bind $r $r
    mount -t proc proc $r/proc; mount --rbind /sys $r/sys; mount --rbind /dev $r/dev
    mount -t tmpfs tmpfs $r/run; mount -t tmpfs tmpfs $r/tmp
    mkdir -p $r/run/systemd/resolve; cp -L /etc/resolv.conf $r/run/systemd/resolve/stub-resolv.conf
    exec chroot $r /bin/sh -ec "$2"' bash "$1" "$2"
}
sorted() { tr ' ' '\n' <<<"$1" | sort -u; }
if [ "$(cat "$BASE.ready" 2>/dev/null)" = "$want" ]; then :
elif [ -e "$BASE.list" ] && [ -z "$(comm -23 <(sorted "$(cat "$BASE.list")") <(sorted "$pkgs"))" ]; then
  # Only additions: extend the cached base. A release build should start from an empty $TVOS_WORK.
  added=$(comm -13 <(sorted "$(cat "$BASE.list")") <(sorted "$pkgs") | xargs)
  echo "adding packages: $added"
  rm -f "$BASE.ready"
  in_chroot "$BASE" "export DEBIAN_FRONTEND=noninteractive; apt-get update -qq; apt-get install -y -qq --no-install-recommends $added; apt-get clean" >/dev/null
  echo "$pkgs" > "$BASE.list"; echo "$want" > "$BASE.ready"
else
  # The kernel meta package would pull in ZFS and all firmware, so take the image it points to.
  kernel=$(curl -fsS "$MIRROR/dists/$SUITE-updates/main/binary-amd64/Packages.xz" | xz -d |
    awk '$1=="Package:"{p=($2=="linux-image-generic")} p&&$1=="Depends:"{print}' | grep -oE 'linux-image-[0-9.-]+-generic' | sort -V | tail -1)
  [ -n "$kernel" ] || die "no kernel package found"
  rm -rf --one-file-system "${WORK:?}/base" "${WORK:?}/base.ready" "${WORK:?}/base.list"
  mmdebstrap --variant=minbase --aptopt='APT::Install-Recommends "false"' \
    --dpkgopt='path-exclude=/usr/share/doc/*' --dpkgopt='path-exclude=/usr/share/man/*' --dpkgopt='path-exclude=/usr/share/info/*' \
    --include="$(echo "${pkgs/linux-kernel/$kernel ${kernel/image/modules}}" | tr ' ' ,)" \
    $SUITE "$BASE" "${SOURCES[@]}"
  echo "$pkgs" > "$BASE.list"; echo "$want" > "$BASE.ready"
fi

# 2. Our files on top.
rm -rf --one-file-system "${WORK:?}/rootfs"
cp -a --reflink=auto "$BASE" "$ROOT"
cp -r --preserve=mode,links "$REPO/image/overlay/." "$ROOT/"
cp -r --preserve=mode,links "$OUT/stage/." "$ROOT/"
if [ ! -e "$ROOT/usr/libexec/tvos/tvos-shell" ]; then
  echo "note: no shell in the stage, using the placeholder"
  install -m755 "$REPO/image/placeholder/tvos-shell" "$ROOT/usr/libexec/tvos/"
  install -Dm644 "$REPO/image/placeholder/shell.qml" "$ROOT/usr/share/tvos/placeholder/shell.qml"
fi
sed -i "s#@UPDATE_URL@#$(cat "${TVOS_UPDATE_URL_FILE:-$REPO/image/update-url}")#" "$ROOT"/usr/lib/sysupdate.d/*.transfer
[ ! -e "$REPO/image/update-key.gpg" ] || install -Dm644 "$REPO/image/update-key.gpg" "$ROOT/usr/lib/systemd/import-pubring.pgp"   # replaces the Ubuntu keys: only ours counts
mkdir -p "$ROOT/usr/share/tvos/repart.d"; cp "$REPO"/image/repart.d/* "$ROOT/usr/share/tvos/repart.d/"
cat > "$ROOT/usr/lib/os-release" <<END
NAME="SmartTV OS"
PRETTY_NAME="SmartTV OS $VERSION"
ID=tvos
ID_LIKE="ubuntu debian"
VERSION_ID=$VERSION
IMAGE_ID=tvos
IMAGE_VERSION=$VERSION
END

# 3. Finish inside the root: users, enabled units, initramfs.
in_root() { in_chroot "$ROOT" "$1"; }
in_root "$(cat "$REPO/image/finish-root")"
KVER=$(ls "$ROOT/usr/lib/modules" | sort -V | tail -1)
mkdir -p "$OUT/boot"
cp "$ROOT/boot/vmlinuz-$KVER" "$OUT/boot/vmlinuz"
# The initramfs only depends on the base packages and dracut settings.
initkey=$(cat "$BASE.ready" $(find "$REPO/image/overlay/usr/lib/dracut" -type f | sort) | sha256sum | cut -c1-16)
if [ "$(cat "$OUT/boot/initrd.key" 2>/dev/null)" != "$initkey" ]; then
  in_root "dracut --force --quiet --kver $KVER /boot/initrd.img"
  cp "$ROOT/boot/initrd.img" "$OUT/boot/initrd"; echo "$initkey" > "$OUT/boot/initrd.key"
fi
cp "$ROOT/var/lib/dpkg/status" "$ROOT/usr/share/tvos/packages.status"

# 4. Pack. Persistent state lives on the data partition, so /var, /boot and homes are packed empty.
in_builder /src/image/pack
echo "built $OUT/tvos.img"
