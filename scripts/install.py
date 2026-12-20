"""Install the user-only lid-open helper. The closed-lid experiment requires explicit opt-in."""
import argparse
import getpass
import hashlib
import os
from pathlib import Path
import plistlib
import re
import shlex
import shutil
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / 'src'
SCRIPTS = ROOT / 'scripts'
NAME = 'Approved Wi-Fi Awake'
LABEL = 'local.ApprovedWifiAwake'
SYSTEM = Path('/Library/PrivilegedHelperTools') / LABEL
HOME = Path.home()
APP = HOME / 'Applications' / (NAME + '.app')
SUPPORT = HOME / 'Library/Application Support' / NAME
LOGIN = HOME / 'Library/LaunchAgents' / (LABEL + '.login.plist')
DOMAIN = 'gui/' + str(os.getuid())
ARTIFACTS = {'power': '0700', 'uninstall': '0700', 'pair': '0600',
             'control.plist': '0644', 'guard.plist': '0644'}


def require(condition, message):
    if not condition:
        raise RuntimeError(message)


def run(*args):
    result = subprocess.run(args, stdout=subprocess.PIPE, text=True, check=True)
    return result.stdout


def valid_pair(items):
    return (isinstance(items, list) and len(items) == 2
            and all(isinstance(s, bytes) and 1 <= len(s) <= 32 for s in items)
            and items[0] != items[1])


def get_pair(path):
    if path:
        require(path.is_file() and path.stat().st_size <= 4096, 'Invalid profile file.')
        try:
            items = plistlib.loads(path.read_bytes())
        except Exception:
            raise RuntimeError('Could not decode the profile file.') from None
    else:
        require(sys.stdin.isatty(), 'Enter names from a terminal or supply --profiles.')
        print('Enter two exact names. Input stays hidden and is encoded as UTF-8.')
        items = []
        for i in (1, 2):
            s = getpass.getpass('Network %d: ' % i)
            require(s == getpass.getpass('Repeat network %d: ' % i), 'Entries differed.')
            items.append(s.encode('utf-8'))
    require(valid_pair(items), 'Expected two distinct raw SSIDs of 1 to 32 bytes each.')
    return items


def signature(app):
    result = subprocess.run(['/usr/bin/codesign', '-dvvv', app],
                            text=True, capture_output=True, check=True)
    m = re.search(r'^CDHash=([a-f0-9]{40})$', result.stderr, re.MULTILINE)
    require(m, 'Could not find local sensor code hash.')
    return m.group(1)


def build(stage, items, *, experimental=False):
    bundle = stage / APP.name
    exe = bundle / 'Contents/MacOS/ApprovedWifiAwake'
    exe.parent.mkdir(parents=True, mode=0o700)
    shutil.copyfile(SRC / 'Info.plist', bundle / 'Contents/Info.plist')
    flags = ['-O2', '-fobjc-arc', '-fblocks', '-Wall', '-Wextra', '-Werror']
    definitions = ['-DCLOSED_LID_EXPERIMENT=1'] if experimental else []
    run('/usr/bin/xcrun', 'clang', *flags, *definitions, '-c', SRC / 'sensor.m', '-o', stage / 'sensor.o')
    run('/usr/bin/xcrun', 'swiftc', '-O', '-module-name', 'ApprovedWifiAwake',
        '-import-objc-header', SRC / 'sensor.h', SRC / 'main.swift',
        stage / 'sensor.o', '-framework', 'IOKit', '-o', exe)
    sign = ['/usr/bin/codesign', '--force', '--sign', '-', '--options', 'runtime',
            '--timestamp=none']
    run(*sign, '--entitlements', SRC / 'location.entitlements', bundle)
    digest = signature(bundle)
    requirement = 'identifier "' + LABEL + '" and cdhash H"' + digest + '"'
    run('/usr/bin/codesign', '--verify', '--strict', '-R=' + requirement, bundle)
    if not experimental:
        return bundle, digest
    run('/usr/bin/xcrun', 'clang', *flags, '-Wno-deprecated-declarations',
        '-DOWNER_UID=' + str(os.getuid()), '-DSENSOR_HASH="' + digest + '"',
        SRC / 'power.m', '-o', stage / 'power', '-framework', 'Security',
        '-framework', 'SystemConfiguration', '-framework', 'CoreFoundation',
        '-framework', 'IOKit', '-framework', 'Foundation')
    run(*sign, '-i', LABEL + '.power', stage / 'power')
    run('/usr/bin/codesign', '--verify', '--strict', stage / 'power')
    (stage / 'pair').write_bytes(bytes(map(len, items)) + b''.join(items))
    shutil.copyfile(SCRIPTS / 'uninstall', stage / 'uninstall')
    run('/bin/sh', '-n', stage / 'uninstall')
    for role in ('control', 'guard'):
        service = LABEL + '.' + role
        spec = dict(Label=service, ProgramArguments=[str(SYSTEM / 'power'), role],
                    RunAtLoad=True, KeepAlive=True, MachServices={service: True},
                    ThrottleInterval=2, ExitTimeOut=6, ProcessType='Standard',
                    UserName='root', GroupName='wheel', WorkingDirectory='/',
                    Umask=0o077, StandardErrorPath=str(SYSTEM / 'events'),
                    AssociatedBundleIdentifiers=[LABEL])
        out = stage / (role + '.plist')
        out.write_bytes(plistlib.dumps(spec))
        run('/usr/bin/plutil', '-lint', out)
    return bundle, digest


def system_script(stage):
    lines = []
    for name, mode in ARTIFACTS.items():
        src = stage / name
        checksum = hashlib.sha256(src.read_bytes()).hexdigest()
        lines.append('    copy_checked %s %s %s %s' %
                     (shlex.quote(str(src)), name, checksum, mode))
    text = (SCRIPTS / 'system-install.sh.in').read_text()
    require(text.count('@PAYLOAD@') == 1, 'Unexpected installation template.')
    script = text.replace('@PAYLOAD@', '\n'.join(lines))
    subprocess.run(['/bin/sh', '-n'], input=script, text=True, check=True)
    return script


def authorize(script):
    # Feed AppleScript through stdin. Neither SSID is placed on a command line.
    escaped = script.replace('\\', '\\\\').replace('"', '\\"')
    text = ('do shell script "' + escaped + '" with administrator privileges '
            'with prompt "Install and test Approved Wi-Fi Awake with the lid open. '
            'Remove, verify, then reinstall the conditional services."')
    result = subprocess.run(['/usr/bin/osascript', '-'], input=text, text=True,
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    print(re.sub(r'(?i)[a-f0-9]{40,}', '[digest]', result.stdout))
    require(result.returncode == 0, 'Administrator stage failed or was cancelled.')


def preflight():
    require(os.getuid() != 0, 'Run from a logged-in Mac desktop without sudo.')
    for path in (APP, SUPPORT, LOGIN, SYSTEM, *[
            Path('/Library/LaunchDaemons') / (LABEL + '.' + r + '.plist')
            for r in ('guard', 'control')]):
        require(not os.path.lexists(path), 'Existing installation. Refusing to overwrite ' + str(path))
    require(os.stat('/dev/console').st_uid == os.getuid(), 'Run from the active console account.')
    data = run('/usr/sbin/ioreg', '-r', '-n', 'IOPMrootDomain', '-d', '1')
    require('"SleepDisabled" = No' in data, 'Normal sleep must be enabled before installing.')
    require('"AppleClamshellState" = No' in data, 'Open the lid before installing.')
    require("'AC Power'" in run('/usr/bin/pmset', '-g', 'batt'), 'Connect AC power first.')
    require(not re.search(r'\bSleepDisabled\s+1\b', run('/usr/bin/pmset', '-g')),
            'A system sleep override already exists.')


def install_user(bundle, digest, items, *, experimental=False):
    SUPPORT.mkdir(parents=True, mode=0o700)
    (SUPPORT / '.local.ApprovedWifiAwake').write_text(
        'experiment' if experimental else 'idle')
    rollback = SUPPORT / 'Rollback.command'
    shutil.copyfile(SCRIPTS / 'Rollback.command', rollback)
    rollback.chmod(0o700)
    run('/bin/zsh', '-n', rollback)
    (SUPPORT / 'profiles.plist').write_bytes(plistlib.dumps(items, fmt=plistlib.FMT_BINARY))
    (SUPPORT / 'pmset-original.txt').write_text(run('/usr/bin/pmset', '-g', 'custom'))
    (SUPPORT / 'original-sleep.txt').write_text('SleepDisabled = No\n')
    APP.parent.mkdir(parents=True, exist_ok=True)
    shutil.copytree(bundle, APP)
    run('/usr/bin/codesign', '--verify', '--strict', APP)
    require(signature(APP) == digest, 'The installed sensor signature changed.')
    LOGIN.parent.mkdir(parents=True, exist_ok=True)
    login = dict(Label=LABEL + '.login', LimitLoadToSessionType='Aqua', RunAtLoad=True,
                 ProgramArguments=['/usr/bin/open', '-gj', str(APP)])
    with LOGIN.open('xb') as f:
        plistlib.dump(login, f)
    run('/bin/launchctl', 'bootstrap', DOMAIN, LOGIN)
    print('Allow Location for Approved Wi-Fi Awake if prompted. Waiting for Wi-Fi and AC…', flush=True)
    # A readiness hint only. The root components ignore this file completely.
    for _ in range(120):
        try:
            diagnostic = (SUPPORT / 'status').read_text()
            if 'profiles=2 identityAvailable=true approved=true AC=true' in diagnostic:
                return
        except (FileNotFoundError, UnicodeError):
            pass
        time.sleep(1)
    raise RuntimeError('No approved identity on AC. Check Location permission and profile bytes.')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    group = parser.add_mutually_exclusive_group()
    group.add_argument('--profiles', type=Path, help='Private plist containing two Data values')
    group.add_argument('--check', action='store_true', help='Build with synthetic values only')
    parser.add_argument('--experimental-closed-lid', action='store_true',
                        help='Lab use only. Enables the privileged experiment that failed battery sleep validation.')
    args = parser.parse_args()
    require(sys.platform == 'darwin' and os.getuid() != 0, 'Use macOS, without sudo.')
    if args.check:
        items = [b'test-a', b'test-b']
    else:
        preflight()
        items = get_pair(args.profiles)
    with tempfile.TemporaryDirectory(prefix='ApprovedWifiAwake-') as tmp:
        stage = Path(tmp)
        if args.check:
            idle = stage / 'idle'
            experiment = stage / 'experiment'
            idle_bundle, _ = build(idle, items)
            require(not any((idle / name).exists() for name in ARTIFACTS),
                    'The idle build unexpectedly staged a privileged component.')
            exe = idle_bundle / 'Contents/MacOS/ApprovedWifiAwake'
            symbols = run('/usr/bin/nm', '-u', exe)
            require('_IOPMAssertionCreateWithDescription' in symbols and
                    '_xpc_connection_create_mach_service' not in symbols,
                    'The default sensor must use only the idle assertion path.')
            build(experiment, items, experimental=True)
            system_script(experiment)
            print('Both builds, signatures, mode isolation, plists and shell syntax passed. Nothing installed.')
            return
        experimental = args.experimental_closed_lid
        if experimental:
            print('WARNING: The closed-lid experiment failed actual sleep after unplugging. '
                  'Keep the Mac supervised and open the lid before unplugging.', flush=True)
        bundle, digest = build(stage, items, experimental=experimental)
        script = system_script(stage) if experimental else None
        preflight()
        print('Preparing the app and rollback.')
        install_user(bundle, digest, items, experimental=experimental)
        if not experimental:
            print('Lid-open helper installed. No system jobs or sleep preferences changed.')
            print('Check the live idle assertion with ./status.command')
            print('Rollback:', SUPPORT / 'Rollback.command')
            return
        require(run(stage / 'power', '--inspect').strip() == 'AC=1 console=1 SleepDisabled=0',
                'The power state changed. Recheck the Mac before installing.')
        authorize(script)
        require(run(stage / 'power', '--inspect').strip() == 'AC=1 console=1 SleepDisabled=1',
                'Live activation could not be confirmed.')
        require(run('/usr/bin/pmset', '-g', 'custom') == (SUPPORT / 'pmset-original.txt').read_text(),
                'Other power settings changed during installation. Inspect them before proceeding.')
        print('Conditional sleep override is active. Keep the lid open for the failure tests.')
        print('Rollback:', SUPPORT / 'Rollback.command')


if __name__ == '__main__':
    os.umask(0o077)
    try:
        main()
    except (RuntimeError, OSError, subprocess.CalledProcessError, KeyboardInterrupt) as exc:
        print('Stopped:', exc, file=sys.stderr)
        if (SUPPORT / '.local.ApprovedWifiAwake').is_file():
            print('To remove this installation, run', SUPPORT / 'Rollback.command', file=sys.stderr)
        sys.exit(1)
