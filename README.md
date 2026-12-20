# Approved Wi-Fi Awake

> [!WARNING]
> **Do not rely on the closed-lid experiment for unattended use.** On a real Mac, unplugging after closing the lid cleared the system sleep override within half a second, yet the machine stayed awake on battery for another 47 minutes. An independent application held an idle-sleep assertion. The exact cause of the missing lid sleep is unresolved. The experimental installation was removed.
>
> If you installed it, open the lid and [run rollback](#remove-and-restore-normal-sleep). Confirm actual sleep or shut down before packing the laptop. Setting `SleepDisabled` to No alone does not establish sleep.

This project tests an AC and Wi-Fi policy for a Mac laptop. The experimental system override requires AC power and an exact byte match to one of two local profiles.

| Power | Current Wi-Fi | Healthy app and watchdog | Desired `SleepDisabled` |
| --- | --- | --- | --- |
| AC | First or second approved profile | Yes | Yes |
| AC | Other, disconnected or unreadable | Either | No |
| Battery, UPS or unknown | Any | Either | No |
| Any | Any | No, or no active login | No |

**Experimental.** This changes the system-wide `pmset disablesleep` setting. It can affect manual sleep as well as closing the lid. It does not set up remote access, turn off locking, prevent display sleep, open a network port or guarantee that a network will keep a connection alive. Check the result on your own hardware before depending on it.

## What has been tested

A local installation of the controller, watchdog and signed sensor was exercised on one Apple silicon Mac. The public package uses its own identifier and a fresh-install workflow. Its clean build and synthetic tests were checked separately.

| Check | Evidence |
| --- | --- |
| Lid open, AC, one authorized network | Live activation passed. The locked Mac continued answering fresh requests with its display asleep. |
| App freeze or crash, stale or fabricated diagnostic | Normal sleep returned on the real Mac. |
| Controller or watchdog suspended | Each remaining process restored normal sleep. Uninstallation and reinstallation were exercised. |
| Actual Wi-Fi link loss | The first sample with the override off arrived within one second of the recorded link-down event. |
| Unplug after closing the lid | **Failed the practical sleep check.** The override cleared promptly. The Mac stayed awake on battery despite the closed lid. |
| Other inputs | A real nonmatching network on battery was observed with protection off. Isolated unapproved Wi-Fi on AC, unavailable identity, logout, reboot and the second approved profile still need hardware verification. |
| Locked, lid closed, no monitor | Unverified. The short AC interval was unlocked. No five-minute phone test passed. |

## Before you start

- Use a Mac you administer, with a local desktop session and Apple Command Line Tools including Clang, Swift and Python 3. The development machine ran macOS 27.2 on Apple silicon. Older releases and Intel Macs are unverified.
- Have a working remote connection already. Stay physically present for setup, check for important transfers and save work. Use a [stable, well-ventilated surface](https://support.apple.com/en-us/102336). Never pack an awake laptop in a bag.
- Keep the lid open, plug in AC and join one of the two networks. The installer requires `SleepDisabled = No` and refuses to overwrite an existing app, login item or service. Avoid other tools that manage the same global setting.
- **Lock explicitly with Control–Command–Q before closing the lid.** Preventing sleep can remove a sleep-triggered opportunity to lock. The app makes no changes to your lock or password preferences.

## Build and install

Review the source before authorizing a system change. Run these commands as the logged-in user, without `sudo`.

```sh
git clone https://github.com/noahsilv/approved-wifi-awake.git
cd approved-wifi-awake
./tests/run.sh
./install.command
```

The tests use synthetic profiles, build the binaries, check the signatures and read one local hardware sample. They do not install anything or change sleep settings.

1. Enter two exact Wi-Fi names twice in Terminal. Input stays hidden. These are network names, **never passwords**. Capitalization, spaces and raw encoding matter.
2. Allow Location for **Approved Wi-Fi Awake** so the app can read the current Wi-Fi identity. The app does not request position updates.
3. Approve the native macOS administrator prompt. Keep the lid open and AC connected. Installation temporarily suspends each service, verifies restoration, runs the actual system uninstaller and checks the baseline before reinstalling.
4. Run `./status.command`. Verify both services are running and macOS reports the correct policy for your current conditions. Complete the [hardware tests](docs/TESTING.md) before leaving the machine unattended.

If you already have a private property list containing an array of exactly two distinct `Data` values, each 1–32 bytes, supply it instead of typing names. This preserves arbitrary bytes, including non-UTF-8 names. Keep it outside the checkout.

```sh
./install.command --profiles "/path/outside/the/repository/profiles.plist"
```

Run `./install.command --check` for a build-only check. If a previous installation exists, use its own rollback first. A fresh install is necessary when the app binary or approved pair changes.

## Verify the live state

```sh
./status.command
pmset -g batt
ioreg -r -n IOPMrootDomain -d 1 | grep -E '"(SleepDisabled|AppleClamshellState)"'
pmset -g stats
```

The app's `status` file is diagnostic. It can be old, missing or edited. The controller never reads it. Check the I/O Registry and the power log when testing. **A dark wake can briefly answer remote requests even though the Mac slept.** The [test procedure](docs/TESTING.md) requires a continuous five-minute window and independent replies through your existing connection.

If you quit or kill the app, normal sleep should return. Relaunch with `open -gj "$HOME/Applications/Approved Wi-Fi Awake.app"` or sign in again. If the Mac already slept when you disconnected AC, opening the lid may be necessary before it can check for AC again.

## Remove and restore normal sleep

Open the lid. In Finder, use **Go → Go to Folder** and enter `~/Library/Application Support/Approved Wi-Fi Awake`. Double-click **Rollback.command** and approve the native prompt. Or run it directly.

```sh
"$HOME/Library/Application Support/Approved Wi-Fi Awake/Rollback.command"
```

Rollback first inhibits activation, restores and verifies `SleepDisabled = No`, unloads the two services and removes the privileged files. It then retires the user app and login item. Its private archive in Application Support still contains your profiles. Delete that archive yourself if you no longer want the local copy.

If the user files are missing, use the installed **root-owned** uninstaller from a local administrator account.

```sh
sudo /Library/PrivilegedHelperTools/local.ApprovedWifiAwake/uninstall
ioreg -r -n IOPMrootDomain -d 1 | grep '"SleepDisabled"'
```

If that file is also missing, follow [manual recovery](docs/DESIGN.md#manual-recovery). Running `pmset disablesleep 0` alone while a healthy controller is armed can be immediately reversed.

## How the system works

- The signed user app queries [CoreWLAN's current raw SSID](https://developer.apple.com/documentation/corewlan/cwinterface/ssiddata%28%29?language=objc) and the power source every second. It sends a timestamped local XPC message. Missing permission or identity produces a denial.
- A controller checks the client's code hash, user and graphical login, compares the bytes with its private approved pair and checks AC independently. It requests confirmation from a separate watchdog before enabling the override.
- Either service can restore sleep. Only the controller can enable the override. Both check the active console and power, and the four-second validity interval uses a clock that advances during sleep. The two launch daemons are supervised by macOS.
- This project compares SSID bytes. Another access point can advertise identical bytes. Keep your normal network authentication and remote-access protections in place.

See [design, limitations and recovery](docs/DESIGN.md) for the privilege boundary, stored files, timing and failure modes. The project contains no enrolled profiles, credentials, installed binaries or device logs.
