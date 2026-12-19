#!/usr/bin/python3
"""Read-only, local evidence for a locked, monitorless closed-lid test."""
import csv
from datetime import datetime
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import time

DURATION = 300
PMSET = '/usr/bin/pmset'
FLAGS = dict(lid=1, ac=1, disabled=1, locked=1, external=0, console=1)


def qualifies(sample):
    return all(sample.get(field) == value for field, value in FLAGS.items())


def counts():
    text = subprocess.check_output([PMSET, '-g', 'stats'], text=True)
    hits = re.findall(r'^(Sleep Count|Dark Wake Count|User Wake Count):\s*(\d+)', text, re.M)
    if len(hits) != 3:
        raise RuntimeError('Could not verify macOS sleep counters.')
    return {k: int(v) for k, v in hits}


def power_event(line, start, end):
    if len(line) < 26 or not line[:4].isdigit():
        return None
    if not start <= line[:19] <= end:
        return None
    fields = line[25:].strip()
    match = re.match(r'(Sleep|DarkWake|Wake|Hibernate|Standby)\s+', fields)
    if match and not fields.startswith(('Wake Requests', 'Wake request')):
        return match.group(1)
    if 'Clamshell Sleep' in fields or 'Maintenance Sleep' in fields:
        return 'sleep reason'
    return None


def log_check(start, end):
    def stamp(epoch):
        return datetime.fromtimestamp(epoch).strftime('%Y-%m-%d %H:%M:%S')
    first, last = stamp(start), stamp(end)
    with subprocess.Popen([PMSET, '-g', 'log'], stdout=subprocess.PIPE, text=True,
                          errors='replace') as child:
        found = []
        lines = 0
        for line in child.stdout:
            lines += 1
            kind = power_event(line, first, last)
            if kind:
                found.append((line[:19], kind))
        if child.wait() != 0 or not lines:
            raise RuntimeError('Power log unavailable.')
    return found


def watch(stream):
    start = prev = None
    largest_gap = 0
    start_deadline = time.monotonic() + 180
    samples = 0
    for row in csv.DictReader(stream):
        data = {k: float(v) for k, v in row.items()}
        if start is None:
            if time.monotonic() > start_deadline:
                raise RuntimeError('No qualifying closed-lid state within three minutes.')
            if not qualifies(data):
                continue
            start = prev = data
            print('Locked and closed on AC. Starting the five-minute interval.', flush=True)
        if not qualifies(data):
            raise RuntimeError('A required hardware, lock, console or power condition changed.')
        elapsed = data['continuous'] - start['continuous']
        slept = elapsed - (data['awake'] - start['awake'])
        largest_gap = max(largest_gap, data['continuous'] - prev['continuous'])
        samples += 1
        if abs(slept) > 0.1 or largest_gap > 2:
            raise RuntimeError('Sleep or a sampling gap interrupted the test.')
        if elapsed >= DURATION:
            print('%.1fs across %d samples. Largest gap %.3fs.' % (elapsed, samples, largest_gap))
            return start['epoch'], data['epoch']
        prev = data
    raise RuntimeError('The observer stopped early.')


def main():
    source = Path(__file__).with_name('observe.m')
    with tempfile.TemporaryDirectory() as folder:
        binary = Path(folder) / 'observe'
        subprocess.run(['/usr/bin/xcrun', 'clang', '-O2', '-fobjc-arc', '-framework',
                        'IOKit', '-framework', 'CoreGraphics', '-framework', 'Foundation',
                        source, '-o', binary], check=True)
        before = counts()
        print('Use the existing remote connection throughout. Lock the Mac and close the lid now.',
              flush=True)
        with subprocess.Popen([binary, '1100'], stdout=subprocess.PIPE, text=True) as child:
            try:
                start, end = watch(child.stdout)
            finally:
                child.terminate()
        after = counts()
        events = log_check(start, end)
        if events or before != after:
            raise RuntimeError('Power event or changed counters: %s -> %s %s' % (before, after, events))
        print('Local checks passed. Verify separate remote replies over the same five minutes.')


if __name__ == '__main__':
    try:
        main()
    except (OSError, RuntimeError, ValueError, subprocess.CalledProcessError) as exc:
        print('No pass:', exc, file=sys.stderr)
        sys.exit(1)
