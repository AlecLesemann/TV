#!/bin/bash
# Makes a signed apt repository like Google's from a local Chromium folder, to test chrome-install without a network.
# usage: make-chrome-repo.sh CHROMIUM_DIR OUT_DIR VERSION
set -euo pipefail
src=$1 out=$2 ver=$3
export GNUPGHOME=$out/gnupg
mkdir -p "$out/repo/pool" "$out/repo/dists/stable/main/binary-amd64" "$GNUPGHOME" "$out/pkg/DEBIAN" "$out/pkg/opt/google"; chmod 700 "$GNUPGHOME"
[ -f "$out/key.gpg" ] || { gpg --batch --quiet --passphrase '' --quick-gen-key test@example.invalid rsa2048 sign never; gpg --export > "$out/key.gpg"; }
rm -rf "$out/pkg/opt/google/chrome"; cp -rL "$src" "$out/pkg/opt/google/chrome"
printf 'Package: google-chrome-stable\nVersion: %s\nArchitecture: amd64\nMaintainer: test\nDescription: test\n' "$ver" > "$out/pkg/DEBIAN/control"
deb=pool/chrome_$ver.deb
dpkg-deb -Znone --build "$out/pkg" "$out/repo/$deb" >/dev/null
cd "$out/repo"
{ cat ../pkg/DEBIAN/control; echo "Filename: $deb"; echo "Size: $(stat -c %s "$deb")"; echo "SHA256: $(sha256sum "$deb" | cut -d' ' -f1)"; echo; } > dists/stable/main/binary-amd64/Packages
cd dists/stable
{ echo "Suite: stable"; echo "SHA256:"; for f in main/binary-amd64/Packages; do echo " $(sha256sum $f | cut -d' ' -f1) $(stat -c %s $f) $f"; done; } > Release
gpg --batch --yes --quiet --clearsign -o InRelease Release
