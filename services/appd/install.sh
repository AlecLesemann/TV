#!/bin/sh
# Installs appd's non-Rust parts. usage: install.sh DESTDIR CACHE_DIR
set -e
here=$(cd "$(dirname "$0")" && pwd); d=$1
install -Dm755 "$here/data/runtime-web" "$d/usr/libexec/tvos/runtime-web"
install -Dm755 "$here/data/app-stop" "$d/usr/libexec/tvos/app-stop"
install -Dm755 "$here/data/chrome-install" "$d/usr/libexec/tvos/chrome-install"
[ ! -f "$here/data/google-linux.gpg" ] || install -Dm644 "$here/data/google-linux.gpg" "$d/usr/share/tvos/keys/google-linux.gpg"
python3 "$here/pack-extension.py" "$here/webnav" "$2" "$d"
