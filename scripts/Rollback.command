#!/bin/zsh -f
# Run as the original login user. Only a fixed, installed, root-owned uninstaller is elevated.
set -eu
umask 077
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
[[ "$EUID" != 0 ]] || { echo "Run without sudo, from the account that installed the app."; exit 1; }
support="$HOME/Library/Application Support/Approved Wi-Fi Awake"
app="$HOME/Applications/Approved Wi-Fi Awake.app"
agent="$HOME/Library/LaunchAgents/local.ApprovedWifiAwake.login.plist"
systemDir=/Library/PrivilegedHelperTools/local.ApprovedWifiAwake
[[ -f "$support/.local.ApprovedWifiAwake" ]] || { echo "No matching installation for this account."; exit 1; }
mode=$(/bin/cat "$support/.local.ApprovedWifiAwake")
if [[ "$mode" != idle && -d "$systemDir" ]]; then
    /usr/bin/osascript <<'APPLESCRIPT'
do shell script "/Library/PrivilegedHelperTools/local.ApprovedWifiAwake/uninstall" with administrator privileges with prompt "Restore normal sleep and remove the Approved Wi-Fi Awake services."
APPLESCRIPT
fi
for role in control guard; do
    if [[ -e "/Library/LaunchDaemons/local.ApprovedWifiAwake.$role.plist" ]] || /bin/launchctl print "system/local.ApprovedWifiAwake.$role" >/dev/null 2>&1; then
        echo "A service remains. Check the recovery instructions before deleting files."; exit 1
    fi
done
if [[ "$mode" != idle ]] && ! /usr/sbin/ioreg -r -n IOPMrootDomain -d 1 | /usr/bin/grep -q '"SleepDisabled" = No'; then
    echo "Normal sleep has not been verified. Follow the recovery instructions."; exit 1
fi
/bin/launchctl bootout "gui/$EUID/local.ApprovedWifiAwake.login" 2>/dev/null || true
for pid in $(/usr/bin/pgrep -x -U "$EUID" ApprovedWifiAwake 2>/dev/null || true); do
    if [[ "$(/bin/ps -p "$pid" -o comm=)" == "$app/Contents/MacOS/ApprovedWifiAwake" ]]; then
        /bin/kill -CONT "$pid" 2>/dev/null || true
        /bin/kill -TERM "$pid" 2>/dev/null || true
    fi
done
# Keep any private profiles recoverable until the user removes the archive.
archive=$(/usr/bin/mktemp -d "$HOME/Library/Application Support/Approved Wi-Fi Awake Removed.XXXXXXXX")
if [[ -f "$agent" ]]; then /bin/mv "$agent" "$archive/login.plist"; fi
if [[ -d "$app" ]]; then /bin/mv "$app" "$archive/App.retired"; fi
/bin/mv "$support" "$archive/Support"
echo "App and login item removed. Private copies remain in $archive"
