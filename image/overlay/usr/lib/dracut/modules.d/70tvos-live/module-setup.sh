#!/bin/bash
# Installation medium: runs the system from /tvos/root.erofs on the volume labelled TVOS_INSTALL.
check() { return 0; }
depends() { echo systemd; }
installkernel() { instmods loop iso9660 vfat erofs; }
install() {
  inst_simple "$moddir/generator" /usr/lib/systemd/system-generators/tvos-live-generator
  inst_multiple cat mkdir ln losetup
  inst_hook cmdline 05 "$moddir/rootok.sh"
}
