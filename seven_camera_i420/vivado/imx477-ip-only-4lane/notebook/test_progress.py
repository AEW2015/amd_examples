"""Exercise the notebook display and log reader without a hardware server."""
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

import j31_lab as lab


class ProgressTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        with patch.object(lab, 'RUNS', Path(temp.name)):
            self.camera = lab.Session()
        display = patch('IPython.display.display')
        self.addCleanup(display.stop)
        self.display = display.start()

    def messages(self):
        self.display.assert_called_once()
        calls = [self.display.call_args, *self.display.return_value.update.call_args_list]
        return [call.args[0]['text/plain'] for call in calls]

    def replay(self, code, timeout=5):
        with tempfile.TemporaryFile() as lock:
            return lab._command([sys.executable, '-c', code], self.camera.path,
                                'console.txt', timeout, lock, self.camera._advance)

    def test_profile(self):
        with self.camera.progress('Sensor'):
            self.replay("print('PROFILE_PROGRESS 197 394'); print('PROFILE_PROGRESS 394 394')")
            self.camera._advance(20, 'Stale milestone')
            self.assertNotIn('100%', self.messages()[-1])
        self.assertEqual(self.messages(), [
            'Sensor · 0% · Starting', 'Sensor · 58% · I²C registers · 197/394',
            'Sensor · 88% · I²C registers · 394/394', 'Sensor · 100% · Complete'])

    def test_read_error(self):
        with self.assertRaisesRegex(RuntimeError, 'Read failed'):
            with self.camera.progress('Frame'):
                self.replay("print('DDR_PROGRESS 1620 3240'); raise SystemExit('Read failed')")
        self.assertEqual(self.messages()[-1], 'Frame · 66% · Failed')

    def test_interrupt(self):
        with self.assertRaises(KeyboardInterrupt):
            with self.camera.progress('Frame'):
                self.camera._advance(*lab._milestone('DDR_PROGRESS 3240 3240'))
                raise KeyboardInterrupt
        self.assertEqual(self.messages()[-1], 'Frame · 90% · Interrupted')

    def test_timeout(self):
        with self.assertRaises(subprocess.TimeoutExpired), patch('builtins.print'):
            with self.camera.progress('Frame'):
                self.replay("import time; time.sleep(30)", timeout=.3)
        self.assertEqual(self.messages()[-1], 'Frame · 0% · Failed')


if __name__ == '__main__':
    unittest.main()
