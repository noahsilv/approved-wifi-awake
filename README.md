# Approved Wi-Fi Awake

**Prevent idle sleep with the lid open, only on AC power and either of two approved Wi-Fi networks.** The default app runs as the signed-in user. It makes no system power changes, installs no privileged service and leaves display sleep and locking alone.

> [!WARNING]
> **Do not rely on the closed-lid experiment for unattended use.** On a real Mac, unplugging after closing the lid cleared the system sleep override within half a second, yet the machine stayed awake on battery for another 47 minutes. An independent application held an idle-sleep assertion. The exact cause of the missing lid sleep is unresolved. The experimental installation was removed.
>
> If you installed it, open the lid and [run rollback](#remove-and-restore-normal-sleep). Confirm actual sleep or shut down before packing the laptop. Setting `SleepDisabled` to No alone does not establish sleep.

## What the default app does

| Current conditions | App's idle-sleep assertion |
| --- | --- |
| Lid open, active console account, AC, exact match to either saved identity | On, with a short timeout |
| Lid closed, power unknown, battery or UPS | Off |
| Wi-Fi off, unreadable, disconnected or a different identity | Off |
| App exits or stops refreshing | Released on exit or expires after about four seconds |

This app does not create remote access, open ports, modify a router or authenticate an access point. Another network can advertise the same SSID. Other apps can independently keep the Mac awake. The default build has no code path for enabling the system sleep override.

## Build and install

Use a Mac you administer with Apple Command Line Tools including Clang, Swift and Python 3. The development machine ran macOS 27.2 on Apple silicon. Older releases and Intel Macs are unverified.

Keep the lid open, plug in AC and join one of the two networks for setup. Start from normal system sleep settings. The installer refuses to overwrite an existing installation. Run as the logged-in user, without `sudo`.

```sh
git clone https://github.com/noahsilv/approved-wifi-awake.git
cd approved-wifi-awake
./tests/run.sh
./install.command
./status.command
```

1. Enter two exact Wi-Fi names twice in Terminal. Input stays hidden. These are network names, **never passwords**. Capitalization, spaces and raw encoding matter.
2. Allow Location for **Approved Wi-Fi Awake** so it can read [the current raw Wi-Fi identity](https://developer.apple.com/documentation/corewlan/cwinterface/ssiddata%28%29?language=objc). The app does not request position updates.
3. Check for the app's live idle assertion on the approved network. Unplug power with the lid open to check that the assertion clears. The default mode should always leave `SleepDisabled = No`.

Already have a private property list? Supply an array of exactly two distinct `Data` values, each 1–32 bytes, instead of typing names. This preserves arbitrary bytes, including non-UTF-8 names. Keep that file outside the checkout.

```sh
./install.command --profiles "/path/outside/the/repository/profiles.plist"
```

Use `./install.command --check` to build both modes with synthetic profiles without installing anything. Reopen a stopped app with `open -gj "$HOME/Applications/Approved Wi-Fi Awake.app"` or sign in again. To replace an installation, use its own rollback first.

## Verify the live state

```sh
./status.command
pmset -g batt
pmset -g assertions | grep ApprovedWifiAwake
ioreg -r -n IOPMrootDomain -d 1 | grep -E '"(SleepDisabled|AppleClamshellState)"'
pmset -g stats
```

The status file is diagnostic. It can be stale or edited. Inspect the power assertion and the I/O Registry directly. A dark wake can briefly answer remote requests even though the computer slept. The [verification guide](docs/TESTING.md) explains how to check both physical state and replies through an existing connection.

## What has been tested

A local installation of the controller, watchdog and signed sensor was exercised on one Apple silicon Mac. The original lid-open app was restored on that Mac. The public package has its own identifier and adds a timeout to the lid-open assertion. Both public modes have been built and tested with synthetic inputs. A fresh public installation on another Mac remains unverified.

| Check | Evidence |
| --- | --- |
| Lid open, AC, one authorized network | Live activation passed. The locked Mac continued answering fresh requests with its display asleep. |
| App freeze or crash, stale or fabricated diagnostic | The live system sleep override cleared on the Mac. |
| Controller or watchdog suspended | Each remaining process cleared the live override. Uninstallation and reinstallation were exercised. |
| Actual Wi-Fi link loss | The first sample with the override off arrived within one second of the recorded link-down event. |
| Unplug after closing the lid | **Failed the practical sleep check.** The override cleared promptly. The Mac stayed awake on battery despite the closed lid. |
| Other inputs | A real nonmatching network on battery was observed with protection off. Isolated unapproved Wi-Fi on AC, unavailable identity, logout, reboot and the second approved profile still need hardware verification. |
| Locked, lid closed, no monitor | Unverified. The short AC interval was unlocked. A five-minute phone test was not completed. |

## Remove and restore normal sleep

Open the lid. In Finder, use **Go → Go to Folder** and enter `~/Library/Application Support/Approved Wi-Fi Awake`. Double-click **Rollback.command**. Only an experimental installation needs administrator approval. Or run it directly.

```sh
"$HOME/Library/Application Support/Approved Wi-Fi Awake/Rollback.command"
```

The default rollback retires the app and login item. For the experiment, it first inhibits activation, verifies `SleepDisabled = No`, unloads the services and removes the privileged files. The private archive in Application Support still contains your profiles. Delete that archive if you no longer want the local copy.

For the experimental build only, if the user files are missing, use the installed **root-owned** uninstaller from a local administrator account.

```sh
sudo /Library/PrivilegedHelperTools/local.ApprovedWifiAwake/uninstall
ioreg -r -n IOPMrootDomain -d 1 | grep '"SleepDisabled"'
```

If that file is also missing, follow [manual recovery](docs/DESIGN.md#manual-recovery). Running `pmset disablesleep 0` alone while a healthy controller is armed can be immediately reversed.

## Archived closed-lid approach

The experimental path is retained for supervised reproduction of the failure. Its explicit installer flag is `--experimental-closed-lid`. **Do not use it for everyday operation.** Review [the design and recovery procedure](docs/DESIGN.md) first. It requires the native administrator prompt, creates two system launch daemons and changes the persistent global `pmset disablesleep` preference. The installer exercises failure and rollback, then reinstalls the conditional services. Remove them with the rollback command when finished.

The signed sensor sends a one-second heartbeat to a controller that checks its code hash, user, active console, AC and the approved bytes. The controller needs a fresh acknowledgement from the independent watchdog. Either job can clear the override. Clearing the flag after the lid has already closed did not reliably cause macOS to enter sleep.

Stay physically present. Lock explicitly before closing, keep the computer on a [stable, well-ventilated surface](https://support.apple.com/en-us/102336) and open the lid before unplugging or changing networks. No configuration in this repository can guarantee remote availability. The repository includes no enrolled profiles, installed binaries or private diagnostic logs.
