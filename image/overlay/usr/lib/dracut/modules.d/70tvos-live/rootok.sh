#!/bin/sh
# dracut does not know a file as root device; systemd mounts it.
case $(getarg root=) in /run/tvosmedium/*) root=file; rootok=1 ;; esac
