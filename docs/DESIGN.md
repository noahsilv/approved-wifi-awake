# Design and recovery

## Default lid-open mode

The default build links the idle branch of `src/sensor.m` to the Swift app. It checks the exact current Wi-Fi identity, AC, active console ownership and the lid sensor. Matching readings renew a short `PreventUserIdleSystemSleep` assertion through IOKit. Loss of eligibility releases it. An OS-managed timeout turns the assertion off if the app does not renew it. The idle build never creates an XPC service connection, installs a system job, enrolls a root copy of the networks or invokes `pmset` to change settings.

Only the app, its private support directory and a login item are installed. The status command also reads the actual power assertions. The standard rollback removes these user components without administrative access.

## Experimental decision path

**The remaining sections describe the failed closed-lid experiment.** A Mac that lost AC with its lid already closed continued running for 47 minutes on battery even though the system override was cleared. A separate app held an idle-sleep assertion at the time. There is no evidence that merely clearing the override replays the earlier lid-close event. This project never issues a forced sleep command.

```text
Logged-in user                         System launchd domain
┌─────────────────────┐                ┌────────────────────────┐
│ Swift app           │  local XPC     │ Controller             │
│ Location permission │ ─────────────► │ pinned client code     │
│ CoreWLAN + IOKit    │  every 1 s     │ user + console + AC    │
│ local profile pair  │                │ private profile pair   │
└─────────────────────┘                └───────┬─────▲──────────┘
                                              │     │
                                      eligible│     │fresh reply
                                              ▼     │
                                       ┌────────────────────────┐
                                       │ Independent watchdog   │
                                       │ console + AC + expiry  │
                                       │ can restore sleep only │
                                       └────────────────────────┘
```

Both system jobs run a local, root-owned executable in different roles. The controller's only power operation is a fixed invocation of `/usr/bin/pmset disablesleep 0` or `1`. The watchdog's execution path rejects `1`. Neither daemon runs a shell, loads user code, accepts a command line from a client or reads user-writable diagnostic files.

### What authenticates each reading

The app uses the [Location entitlement](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.security.personal-information.location) and hardened runtime. It reads the current interface with CoreWLAN and sends raw bytes only on a local match while on AC. There is no discovery by substring, preferred-network history, IP address, router name or BSSID. If the app can't read two distinct valid profiles, it sends a denial.

The controller requires the installing UID, a graphical security session and the active console account. Each app connection has an [XPC peer code-signing requirement](https://developer.apple.com/forums/thread/681053) for the identifier and exact CDHash of the locally built app. The controller compares incoming bytes to its root-private copy. The guard accepts messages only from UID 0. The app and controller look up privileged system Mach services. Nothing binds a TCP or UDP port.

The app stamps data before reading power or Wi-Fi. Old, repeated, pre-start and future samples cannot renew permission. The transit limit is two seconds. Each approval and watchdog reply expires four seconds after the sample. Both daemons re-evaluate at half-second intervals. On a responsive Mac, expect a disconnection to clear promptly and a frozen app to lose its lease in roughly four seconds, plus scheduling and command latency. These are software timers, not hard real-time guarantees.

### Lifecycle

| Event | Effect |
| --- | --- |
| Wi-Fi off, disassociated, unreadable or mismatched | The next denial clears the lease. A blocked read also expires. |
| AC lost or console account changes | Either daemon can restore normal sleep independently. |
| App exits | XPC disconnect clears permission. Login starts the app. Reopen it manually after a crash to resume sooner. |
| Controller hangs | Its confirmations stop. The watchdog restores sleep. |
| Watchdog hangs | The controller's last confirmed sample expires. |
| A daemon exits | The peer can revoke, and launchd's KeepAlive restarts the exited job. |
| Restart | The watchdog requests normal sleep on startup. A new logged-in app reading and acknowledgment are required. |
| Rollback | The root-only enable marker is removed before either service is unloaded. |

The app does not supply an indefinite idle-sleep assertion. Power operations use fixed arguments, a small environment and a bounded child wait. Jobs re-read the live I/O Registry. A failed restore is retried while the live state remains on or unknown.

### Limits to understand

`disablesleep` is a persistent system preference. It has no OS-enforced expiry. A working watchdog protects against a single blocked controller or sensor. If both system jobs are forcibly disabled, the OS stops scheduling them, the power service fails, or an update prevents the binaries from starting, the setting could remain on. Check after OS updates or interrupted removal. A hard shutdown cannot run cleanup code. Recovery at next boot requires working launch daemons.

A matching SSID does not authenticate the physical network. A stale value reported by the operating system cannot be distinguished from a current value by comparing bytes. No network association, Wi-Fi password, firewall, remote-login, display or screen-lock setting is changed. Network policies, VPNs, idle timeouts and remote applications still determine end-to-end availability.

## Files and privileges for the experiment

| Path | Function |
| --- | --- |
| `~/Applications/Approved Wi-Fi Awake.app` | Locally built and ad hoc signed GUI sensor |
| `~/Library/LaunchAgents/local.ApprovedWifiAwake.login.plist` | Opens the user app at login |
| `~/Library/Application Support/Approved Wi-Fi Awake/` | Private profile plist, diagnostic status, baseline and rollback |
| `/Library/PrivilegedHelperTools/local.ApprovedWifiAwake/` | Root-only binary, enrolled pair, enable marker, service events and uninstaller |
| `/Library/LaunchDaemons/local.ApprovedWifiAwake.{control,guard}.plist` | System launchd jobs with no Wi-Fi data |

Review the repository and local build environment before authorizing installation. The installer builds as the regular user. It constructs the native administrator request with fixed SHA-256 digests of the staged files. The system transaction refuses existing paths, copies into a new root-only directory and verifies each protected copy before use. A digest binds the authorized payload to that build. It cannot establish that unreviewed source or a compromised compiler is safe.

The app itself is ad hoc signed, not notarized. Changing or rebuilding it can require another Location prompt and will require re-enrolling its code hash. There are no automatic updates. Private networks are stored as bytes in access-restricted files, not encrypted by this software. Keep profiles, diagnostics, local builds and backups out of bug reports and source control. Service event logs contain generic state changes and timestamps.

## Manual recovery

The following instructions concern only the experimental system jobs. Prefer the [normal rollback](../README.md#remove-and-restore-normal-sleep). For damaged installations only, open the lid and use a local administrator session. These paths apply to the public build. Never substitute a similarly named user-owned executable.

1. Inhibit further activation and unload the exact two jobs. A missing job can report that it could not be found.

   ```sh
   sudo /bin/rm -f /Library/PrivilegedHelperTools/local.ApprovedWifiAwake/enabled
   sudo /bin/launchctl bootout system/local.ApprovedWifiAwake.control
   sudo /bin/launchctl bootout system/local.ApprovedWifiAwake.guard
   sudo /usr/bin/pmset disablesleep 0
   /usr/sbin/ioreg -r -n IOPMrootDomain -d 1 | grep '"SleepDisabled"'
   ```

2. Verify `SleepDisabled = No`. Check both jobs with `launchctl print system/local.ApprovedWifiAwake.control` and the corresponding `.guard` command. Both should report no such service. If a service is still loaded, keep the lid open and resolve that before removing files.

3. If the protected uninstaller exists, use it. Otherwise, after verifying the services are absent, remove only the specific installed system files, then run the user rollback to retire the login item and app.

   ```sh
   sudo /bin/rm -f /Library/LaunchDaemons/local.ApprovedWifiAwake.control.plist \
     /Library/LaunchDaemons/local.ApprovedWifiAwake.guard.plist
   dir=/Library/PrivilegedHelperTools/local.ApprovedWifiAwake
   sudo /bin/rm -f "$dir/power" "$dir/pair" "$dir/events"
   sudo /bin/rmdir "$dir"
   "$HOME/Library/Application Support/Approved Wi-Fi Awake/Rollback.command"
   ```

A rollback can leave an explicit false value for the setting where the default was previously implicit. The intended effective state is `SleepDisabled = No`. Do not replace entire macOS power-preference files from an old backup.
