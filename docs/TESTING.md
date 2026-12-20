# Verification on a real Mac

## Default mode

Use `./tests/run.sh` for a build and synthetic test. It also checks that the idle-only binary imports the IOKit assertion function and excludes the XPC client used in the experiment.

After installing, run `./status.command` with the lid open. Check for an active assertion from ApprovedWifiAwake on each approved network while on AC. With the lid still open, unplug AC, then reconnect and try an unapproved network. The app's assertion should disappear when the criteria are no longer met. `SleepDisabled` must stay No throughout. The absence of the app's own assertion does not rule out unrelated sleep blockers. No closed-lid test is needed in default mode.

## Experimental reproduction only

The following sections describe the optional privileged experiment. It failed to restore actual sleep after loss of AC with the lid already closed. Never rely on the override flag for safe transport. Keep the lid open until the first three experimental checks pass. Have physical access, check for active transfers and keep the Mac on a hard, ventilated surface. Open the lid before removing AC or switching networks. Do not disconnect a machine you can only reach remotely.

### 1. Build and installation

`./tests/run.sh` checks synthetic cases, shell syntax, app signing, the local build, the power-log parser and the sampling code. It does not prove that a specific Mac can stay awake with the lid closed.

On a live install, the administrator transaction checks the original effective sleep state, starts with the override inhibited and waits for signed readings. It suspends the controller and guard one at a time, checks that sleep returns each time, then exercises removal and reinstallation. Read the output. If a check fails, verify normal sleep and use the installed rollback before retrying.

### 2. Check real inputs

Run `./status.command` after each change. Allow several seconds for each result to settle. Record which rows were physically tested.

| Lid open | Expected `SleepDisabled` |
| --- | --- |
| AC, first approved profile | Yes |
| Battery, same profile | No |
| AC, second approved profile | Yes |
| AC, Wi-Fi disconnected | No |
| AC, different network | No |
| AC, Location unavailable | No |
| Logged out or another active console user | No |
| After a reboot, before a new valid session | No |

Use a separate test for each actual network. A synthetic allowlist mismatch does not test a physical radio change. For a reboot, inspect the power state through an existing authorized observation method if one is available. Otherwise mark the pre-login part unverified. Keep any remote-access and endpoint policies unchanged.

### 3. Test app failure with the lid open

Start on AC with an approved network and `SleepDisabled = Yes`. These commands signal only the app at the exact path for the current user. Check that the first command prints exactly one matching PID before continuing.

```sh
pid=$(pgrep -x -U "$(id -u)" ApprovedWifiAwake)
ps -p "$pid" -o pid=,comm=
```

In a terminal, first check expiry under suspension. The subshell resumes the exact process on exit. A diagnostic status saying approved while suspended must not keep the override on.

```sh
(
  set -eu
  [ "$(ps -p "$pid" -o comm=)" = "$HOME/Applications/Approved Wi-Fi Awake.app/Contents/MacOS/ApprovedWifiAwake" ]
  trap 'kill -CONT "$pid" 2>/dev/null || true' EXIT
  kill -STOP "$pid"
  sleep 6
  ./status.command
)
sleep 3
./status.command
```

Expect No, then Yes. To test unexpected termination with no cleanup handler, recheck the process path before use.

```sh
(
  set -eu
  [ "$(ps -p "$pid" -o comm=)" = "$HOME/Applications/Approved Wi-Fi Awake.app/Contents/MacOS/ApprovedWifiAwake" ]
  kill -KILL "$pid"
  sleep 6
  ./status.command
)
open -gj "$HOME/Applications/Approved Wi-Fi Awake.app"
sleep 3
./status.command
```

Again expect No, then Yes. Compare `pmset -g custom` with the snapshot at `~/Library/Application Support/Approved Wi-Fi Awake/pmset-original.txt`. Display and battery preferences should be unchanged.

### 4. Verify five continuous minutes

1. Keep AC connected on one approved profile. Disconnect external displays. Confirm your existing remote connection works. Start `/usr/bin/python3 tests/lid_test.py` locally.
2. Lock with **Control–Command–Q** and close the lid. The recorder waits for a locked session, closed lid, no online external display, AC, the original console account and the active sleep override.
3. Use the **existing remote connection** to request fresh work repeatedly for at least five minutes. For a shell you already have, run `date -u` and `./status.command` from the checkout every 15–30 seconds. A changing timestamp or a distinct reply to a new request is stronger evidence than an app badge. No new service is needed.
4. After the full interval, reopen the lid and inspect the local result. If the connection stops answering, reopen the lid, check the power log and restore normal sleep. Do not count a short dark wake as a pass.

### Testing through an app instead of a shell

Open the conversation hosted on the Mac and exchange a short, unique message before closing the lid. While it is closed, repeat that exchange at the start, in the middle and after five minutes. A reply sent through another chat or a cached online badge does not prove the original path works. Preserve the exact time of any offline message so it can be compared with the Mac’s sleep log.

For Codex on a phone, choose the correct computer under [Codex or Remote](https://learn.chatgpt.com/docs/remote-connections). If a task is still running, [use Steer to deliver each test immediately](https://developers.openai.com/blog/mastering-codex-remote-for-engineering). Queued messages can wait for the turn to finish. The documented closed-lid setup uses an external display. This project tests the monitorless case experimentally.

### Reading the result

The local observer samples twice a second. It checks the continuous and awake clocks, the lid sensor, power, console, lock and display inventory. A gap over two seconds, more than 0.1 seconds of clock divergence, a changed power counter or an intervening sleep/wake event prevents a pass. It reads `pmset -g log` locally and prints only event categories and times. The screen-lock flag and log formats are OS-dependent. Missing evidence should remain unverified.

The local program cannot prove reachability by itself. A pass requires both uninterrupted **local evidence** and **fresh remote replies** throughout the same interval. Repeat on the other approved network before claiming both work.

When finished, open the lid, run the installed rollback and verify that both services are gone and that the override is off.
