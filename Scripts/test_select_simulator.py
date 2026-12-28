"""Run the selector against synthetic simctl output, without an Apple SDK."""
import contextlib
import io
import json
import os
from pathlib import Path
import runpy
import unittest
from unittest.mock import patch


def choose(version, devices):
    raw = json.dumps({"devices": {
        "com.apple.CoreSimulator.SimRuntime.iOS-" + runtime: entries
        for runtime, entries in devices.items()
    }})
    output = io.StringIO()
    with patch.dict(os.environ, {"XCODE_VERSION": version}), \
         patch("subprocess.check_output", return_value=raw), contextlib.redirect_stdout(output):
        runpy.run_path(str(Path(__file__).with_name("select_simulator.py")), run_name="__main__")
    return output.getvalue().strip()


class SimulatorTests(unittest.TestCase):
    def test_ios_27_uses_available_27_device(self):
        devices = {
            "26-5": [{"name": "iPhone 17 Pro Max", "udid": "old"}],
            "27-0": [{"name": "iPhone 18 Pro Max", "udid": "earlier"}],
            "27-2": [{"name": "iPhone 18 Pro Max", "udid": "correct"}],
            "27-3": [{"name": "iPhone 18 Pro Max", "udid": "offline", "isAvailable": False}],
        }
        self.assertEqual(choose("27.2", devices), "correct")

    def test_26_keeps_original_simulator(self):
        devices = {
            "26-5": [{"name": "iPhone 17 Pro Max", "udid": "original"}],
            "27-2": [{"name": "iPhone 18 Pro Max", "udid": "other"}],
        }
        self.assertEqual(choose("26.6", devices), "original")

    def test_missing_27_runtime_does_not_fall_back_to_26(self):
        with self.assertRaises(SystemExit):
            choose("27.2", {"26-5": [{"name": "iPhone 17 Pro Max", "udid": "wrong"}]})
