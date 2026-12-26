import importlib.util
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import types
import unittest


def stub_dbus_registration():
    def module(name, **members):
        result = types.ModuleType(name)
        result.__dict__.update(members)
        sys.modules[name] = result
        return result

    class Object:
        def __init__(self, *args, **kwargs):
            pass

    def decorator(*args, **kwargs):
        return lambda function: function

    service = module("dbus.service", Object=Object, BusName=Object, method=decorator, signal=decorator)
    dbus_glib = module("dbus.mainloop.glib", DBusGMainLoop=lambda **kwargs: None)
    mainloop = module("dbus.mainloop", glib=dbus_glib)
    module("dbus", service=service, mainloop=mainloop, SessionBus=Object,
           PROPERTIES_IFACE="org.freedesktop.DBus.Properties")


def run_with_stubbed_service_receipts(source, scenario, command):
    stub_dbus_registration()
    spec = importlib.util.spec_from_file_location("checker", source)
    checker = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(checker)
    checker.Thumbnailer.requests = 0 if scenario == "missing-thumbnail" else 1
    checker.Previewer.shown = [] if scenario == "missing-preview" else ["/tmp/Отчёт #1.pdf", "/tmp/b.pdf"]
    checker.serve(command)


class LaunchTests(unittest.TestCase):
    def run_checker(self, scenario, *command):
        source = os.environ.get("FILES_CHECK_SCRIPT", str(Path(__file__).with_name("check.py")))
        return subprocess.run([sys.executable, "-B", __file__, "--driver", source, scenario, *command],
                              capture_output=True, text=True, timeout=3)

    def test_missing_executable(self):
        with tempfile.TemporaryDirectory() as work:
            result = self.run_checker("valid", str(Path(work, "unavailable")))
        self.assertEqual(result.returncode, 1)
        self.assertIn("FileNotFoundError:", result.stderr)
        self.assertNotIn("Exception in thread", result.stderr)
        self.assertNotIn("files: ok", result.stdout)

    def test_not_executable(self):
        with tempfile.TemporaryDirectory() as work:
            executable = Path(work, "no-execute")
            executable.write_text("#!/bin/sh\nexit 0\n")
            executable.chmod(0o600)
            result = self.run_checker("valid", str(executable))
        self.assertEqual(result.returncode, 1)
        self.assertIn("PermissionError:", result.stderr)
        self.assertNotIn("Exception in thread", result.stderr)
        self.assertNotIn("files: ok", result.stdout)

    def test_nonzero_child(self):
        result = self.run_checker("valid", sys.executable, "-c", "raise SystemExit(17)")
        self.assertEqual(result.returncode, 1)
        self.assertIn("AssertionError: [17]", result.stderr)
        self.assertNotIn("files: ok", result.stdout)

    def test_successful_child(self):
        result = self.run_checker("valid", sys.executable, "-c",
                                  "import os; assert os.environ['LOOM_FILES_SMOKE']=='1'")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.strip(), "files: ok")

    def test_existing_thumbnail_assertion(self):
        result = self.run_checker("missing-thumbnail", sys.executable, "-c", "pass")
        self.assertEqual(result.returncode, 1)
        self.assertIn("0 requests, expected 1", result.stderr)

    def test_existing_preview_assertion(self):
        result = self.run_checker("missing-preview", sys.executable, "-c", "pass")
        self.assertEqual(result.returncode, 1)
        self.assertIn("AssertionError: []", result.stderr)


if __name__ == "__main__":
    if sys.argv[1:2] == ["--driver"]:
        run_with_stubbed_service_receipts(sys.argv[2], sys.argv[3], sys.argv[4:])
    else:
        unittest.main()
