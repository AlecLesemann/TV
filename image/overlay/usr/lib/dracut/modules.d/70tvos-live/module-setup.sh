#!/bin/bash
# Installation medium: mounts it at /run/tvosmedium so that root=/run/tvosmedium/tvos/root.erofs can be loop-mounted.
check() { return 0; }
depends() { echo systemd; }
installkernel() { instmods loop iso9660 vfat erofs; }
install() {
  inst_simple "$moddir/run-tvosmedium.mount" /usr/lib/systemd/system/run-tvosmedium.mount
  inst_hook cmdline 05 "$moddir/rootok.sh"
}
