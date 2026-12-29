#!/bin/bash
# Makes a tiny Flatpak repository (one runtime, one app at two versions) to test installs without Flathub.
# usage: make-flatpak-repo.sh OUT_DIR
set -euo pipefail
out=$1; rm -rf "$out"; mkdir -p "$out"; cd "$out"; export HOME=$out
arch=$(flatpak --default-arch)
mkdir -p rt/usr/bin rt/usr/lib rt/files
printf '[Runtime]\nname=org.tvos.TestRuntime\nruntime=org.tvos.TestRuntime/%s/1\nsdk=org.tvos.TestRuntime/%s/1\n' "$arch" "$arch" > rt/metadata
cp /bin/sh /usr/bin/sleep rt/usr/bin/
for l in $(ldd /bin/sh /usr/bin/sleep | grep -o '/[^ ]*' | grep -v ':$' | sort -u); do mkdir -p "rt/usr$(dirname "${l#/usr}")"; cp -L "$l" "rt/usr${l#/usr}"; done
mkdir -p rt/usr/lib64; cp -L /lib64/ld-linux-x86-64.so.2 rt/usr/lib64/
flatpak build-export --runtime repo rt 1 >/dev/null
mkdir -p app/files/bin app/export
printf '#!/bin/sh\necho hello > "$XDG_DATA_HOME/ran"\nexec sleep 1000\n' > app/files/bin/run; chmod +x app/files/bin/run
printf '[Application]\nname=org.tvos.TestApp\nruntime=org.tvos.TestRuntime/%s/1\nsdk=org.tvos.TestRuntime/%s/1\ncommand=run\n[Context]\nsockets=wayland;\n' "$arch" "$arch" > app/metadata
flatpak build-export repo app >/dev/null
flatpak build-update-repo repo >/dev/null
printf '[Flatpak Repo]\nTitle=Test\nUrl=file://%s/repo\n' "$out" > test.flatpakrepo
chmod -R a+rX "$out"
