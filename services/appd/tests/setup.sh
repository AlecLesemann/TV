#!/bin/bash
# Prepares a booted Ubuntu 26.04 test machine (systemd-nspawn) for e2e.py. Run as root inside it.
# usage: setup.sh STAGE_DIR APPD_BINARY CHROMIUM_DIR SETTINGSD_BINARY
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
cp -r "$1/usr/." /usr/; install -Dm755 "$2" /usr/libexec/tvos/tvos-appd
install -m755 "$4" /usr/libexec/tvos/tvos-settingsd
[ -d /var/tmp/fp/repo ] || bash "$here/make-flatpak-repo.sh" /var/tmp/fp
# Chrome for Testing reads its policies from its own folder.
mkdir -p /etc/opt/chrome_for_testing/policies; rm -rf /etc/opt/chrome_for_testing/policies/managed
cp -r "$1/etc/opt/chrome/policies/managed" /etc/opt/chrome_for_testing/policies/
sed -i 's#"https://\[\*\.\]twitch.tv"#&, "http://spa.localhost:8099"#' /etc/opt/chrome_for_testing/policies/managed/tvos.json
mkdir -p /var/lib/tvos /var/tmp/site /run/fullproc
chown -R 1000:1000 /var/lib/tvos /var/tmp/site
cp "$here"/site/* /var/tmp/site/
[ -d /run/fullproc/1 ] || mount -t proc proc /run/fullproc   # nspawn hides parts of /proc, which stops nested sandboxes
for v in 1.0.0.1-1 1.0.0.2-1; do [ -f "/var/tmp/chrome/repo/pool/chrome_$v.deb" ] || bash "$here/make-chrome-repo.sh" "$3" /var/tmp/chrome "$v"; done
chmod -R a+rX /var/tmp/chrome/repo /var/tmp/chrome/key.gpg; chmod a+x /var/tmp/chrome
mountpoint -q /proc/sys/user || mount --bind /run/fullproc/sys/user /proc/sys/user   # Flatpak limits nested namespaces there
