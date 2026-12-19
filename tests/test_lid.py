import contextlib
import importlib.util
from io import StringIO
from pathlib import Path
import unittest

spec = importlib.util.spec_from_file_location('lid_test', Path(__file__).with_name('lid_test.py'))
lid = importlib.util.module_from_spec(spec)
spec.loader.exec_module(lid)


def series(*, drop=False, unlock=False, sleep=False, short=False):
    out = StringIO()
    print('epoch,continuous,awake,lid,disabled,ac,locked,external,builtinAsleep,console', file=out)
    for i in range(590 if short else 602):
        if drop and 110 < i < 116:
            continue
        t = i / 2
        a = t - (4 if sleep and i > 50 else 0)
        locked = int(not (unlock and i == 222))
        print(1000+t, t, a, 1, 1, 1, locked, 0, 1, 1, sep=',', file=out)
    out.seek(0)
    return out


class LidChecks(unittest.TestCase):
    def test_gate(self):
        self.assertTrue(lid.qualifies(lid.FLAGS))
        for field in lid.FLAGS:
            self.assertFalse(lid.qualifies({**lid.FLAGS, field: -1}))
            self.assertFalse(lid.qualifies({k: v for k, v in lid.FLAGS.items() if k != field}))

    def test_log(self):
        start = '2024-06-01 10:00:00'
        end = '2024-06-01 10:05:00'
        for line, kind in [
            ('Sleep    Entering Sleep state due to Clamshell Sleep', 'Sleep'),
            ('DarkWake     DarkWake from Deep Idle', 'DarkWake'),
            ('Sleep     Entering Sleep state due to Maintenance Sleep', 'Sleep'),
            ('Wake    Wake from Deep Idle', 'Wake'),
            ('Wake Requests       Process=example', None),
            ('Notification   Display is turned off', None),
            ('Assertions    Created PreventUserIdleSystemSleep', None),
        ]:
            self.assertEqual(lid.power_event(start+' -0700 '+line, start, end), kind)
            self.assertEqual(lid.power_event(end+' +0000 '+line, start, end), kind)
            self.assertIsNone(lid.power_event('2024-06-01 09:59:59 +0000 '+line, start, end))

    def test_synthetic_watch(self):
        with contextlib.redirect_stdout(StringIO()):
            self.assertEqual(lid.watch(series()), (1000, 1300))
            for field in ('drop', 'unlock', 'sleep', 'short'):
                with self.subTest(condition=field), self.assertRaises(RuntimeError):
                    lid.watch(series(**{field: True}))


if __name__ == '__main__':
    unittest.main()
