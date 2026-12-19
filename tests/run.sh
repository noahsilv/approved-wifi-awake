#!/bin/sh
set -eu
umask 077
PATH=/usr/bin:/bin:/usr/sbin:/sbin
export PATH
cd "$(dirname "$0")/.."
tmp=$(/usr/bin/mktemp -d "${TMPDIR:-/tmp}/approved-tests.XXXXXXXX")
trap '/bin/rm -f "$tmp/policy" "$tmp/observe" "$tmp/report.plist"; /bin/rmdir "$tmp"' EXIT
/usr/bin/xcrun clang -std=c11 -Wall -Wextra -Werror -fsanitize=address,undefined -Isrc tests/policy-test.c -o "$tmp/policy"
"$tmp/policy"
/usr/bin/python3 -IB tests/test_installer.py
/usr/bin/python3 -IB tests/test_lid.py
/usr/bin/xcrun clang -fobjc-arc -Wall -Wextra -Werror -framework IOKit -framework CoreGraphics -framework Foundation tests/observe.m -o "$tmp/observe"
"$tmp/observe" 1
/usr/bin/xcrun clang --analyze -fobjc-arc -fblocks -Wno-deprecated-declarations -DOWNER_UID="$(/usr/bin/id -u)" -DSENSOR_HASH='"0000000000000000000000000000000000000000"' src/power.m -o "$tmp/report.plist"
/usr/bin/python3 -I -c 'import plistlib,sys;sys.exit(bool(plistlib.load(open(sys.argv[1],"rb"))["diagnostics"]))' "$tmp/report.plist"
./install.command --check
