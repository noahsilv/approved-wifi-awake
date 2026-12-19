#!/bin/zsh -f
set -eu
umask 077
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
cd "${0:A:h}"
exec /usr/bin/python3 -I scripts/install.py "$@"
