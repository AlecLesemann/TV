#!/bin/sh
# There is no root= on the installation medium; systemd mounts the root (see generator).
if getargbool 0 tvos.installer; then root=tvos-live; rootok=1; fi
