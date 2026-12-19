#!/bin/zsh -f
set -eu
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
echo 'Current hardware and power policy'
/usr/bin/pmset -g batt | /usr/bin/head -1
/usr/sbin/ioreg -r -n IOPMrootDomain -d 1 | /usr/bin/grep -E '"(AppleClamshellState|SleepDisabled)" = (Yes|No)'
/usr/bin/pmset -g stats
for role in control guard; do
    item="system/local.ApprovedWifiAwake.$role"
    if /bin/launchctl print "$item" >/dev/null 2>&1; then
        printf '%s ' "$role"
        /bin/launchctl print "$item" | /usr/bin/awk '/^[[:space:]]*state = /{print $3;exit}'
    else
        echo "$role service missing"
    fi
done
file="$HOME/Library/Application Support/Approved Wi-Fi Awake/status"
if [[ -f "$file" ]]; then
    echo "App diagnostic age $(( $(/bin/date +%s) - $(/usr/bin/stat -f %m "$file") ))s (never authorizes the override)"
    /usr/bin/grep -Eo '(authorization|profiles|identityAvailable|approved|AC)=(true|false|[0-9]+)' "$file" || true
fi
