import contextlib
import errno
import importlib.util
import os
import pathlib
import subprocess
import sys
import tempfile
import time
import traceback
import types
import unittest
from unittest import mock


@unittest.skipUnless(sys.platform == "linux", "The headless AT-SPI launcher is Linux-only")
class LauncherLifecycle(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = pathlib.Path(self.temp.name)
        self.bin = self.root / "bin"
        self.app = self.root / "app"
        self.runtime = self.root / "runtime"
        for folder in (self.bin, self.app, self.runtime):
            folder.mkdir()
        self.children = []
        self.stack = contextlib.ExitStack()
        self.addCleanup(self.stack.close)

        # The launcher is real; only the unavailable accessibility bus is replaced.
        gi = types.ModuleType("gi")
        gi.require_version = lambda *_: None
        repo = types.ModuleType("gi.repository")
        repo.Atspi = mock.Mock()
        repo.GLib = types.SimpleNamespace(Error=Exception, Variant=lambda *args: args)
        repo.Gio = types.SimpleNamespace(BusType=types.SimpleNamespace(SESSION=0),
                                         bus_get_sync=lambda _: mock.Mock())
        spec = importlib.util.spec_from_file_location("access_launcher", pathlib.Path(__file__).with_name("linux.py"))
        self.tool = importlib.util.module_from_spec(spec)
        with mock.patch.dict(sys.modules, {"gi": gi, "gi.repository": repo}), mock.patch.object(sys, "path", sys.path.copy()):
            sys.modules.pop("linux", None)
            spec.loader.exec_module(self.tool)

        real_popen = subprocess.Popen

        def start(*args, **kwargs):
            env = kwargs["env"]
            self.assertNotIn("DISPLAY", env)
            self.assertNotIn("SWAYSOCK", env)
            self.assertEqual(env.get("WAYLAND_DISPLAY"), None if args[0][0] == "sway" else "wayland-1")
            self.assertEqual((env["WLR_BACKENDS"], env["WLR_RENDERER"], env["WLR_LIBINPUT_NO_DEVICES"]),
                             ("headless", "pixman", "1"))
            self.assertEqual(pathlib.Path(env["XDG_RUNTIME_DIR"]).parent, self.runtime)
            child = real_popen(*args, **kwargs)
            self.children.append(child)
            self.addCleanup(self.stop, child)
            return child

        self.stack.enter_context(mock.patch.object(subprocess, "Popen", side_effect=start))
        self.stack.enter_context(mock.patch.object(tempfile, "tempdir", str(self.runtime)))
        self.stack.enter_context(mock.patch.object(sys, "argv", [str(spec.origin), str(self.app)]))
        self.stack.enter_context(mock.patch.dict(os.environ, {"PATH": str(self.bin), "LOOM_ACCESS_BUS": "1",
                                                              "DISPLAY": ":99", "WAYLAND_DISPLAY": "other", "SWAYSOCK": "other"}))

    @staticmethod
    def stop(process):
        if process.poll() is None:
            process.kill()
        process.wait(timeout=5)

    def executable(self, path, ready=False):
        source = (f"#!{sys.executable}\nimport os, pathlib, signal\n"
                  + ('(pathlib.Path(os.environ["XDG_RUNTIME_DIR"]) / "wayland-1").touch()\n' if ready else "")
                  + "while True: signal.pause()\n")
        path.write_text(source)
        path.chmod(0o755)

    def closed(self, count):
        self.assertEqual(len(self.children), count)
        with self.subTest("children reaped"):
            self.assertTrue(all(child.poll() is not None for child in self.children))
        with self.subTest("runtime removed"):
            self.assertEqual(list(self.runtime.iterdir()), [])

    def test_sway_launch_failure_removes_runtime(self):
        with self.assertRaises(FileNotFoundError):
            self.tool.main()
        self.closed(0)

    def test_sway_readiness_timeout_closes_child(self):
        self.executable(self.bin / "sway")
        sleep = time.sleep
        with mock.patch.object(time, "sleep", side_effect=lambda _: sleep(0.001)):
            with self.assertRaisesRegex(SystemExit, "timed out: sway"):
                self.tool.main()
        self.closed(1)

    def test_wayland_connect_failure_closes_child(self):
        self.executable(self.bin / "sway", ready=True)
        # A stale readiness path is enough to pass exists(), but a real AF_UNIX
        # connect refuses it. This executes the stock Wayland socket constructor.
        try:
            self.tool.main()
        except OSError as error:
            self.assertIn(error.errno, (errno.ECONNREFUSED, errno.EACCES, errno.EPERM))
            frames = traceback.extract_tb(error.__traceback__)
            self.assertTrue(any(frame.name == "__init__" and pathlib.Path(frame.filename).resolve()
                                == pathlib.Path(__file__).resolve().parents[1] / "ime/linux.py"
                                for frame in frames))
            print(f"Wayland setup failed with errno={error.errno}")
        else:
            self.fail("Wayland setup unexpectedly succeeded")
        self.closed(1)

    def test_desktop_launch_failure_closes_compositor(self):
        self.executable(self.bin / "sway", ready=True)
        with mock.patch.object(self.tool, "Wayland"):
            with self.assertRaises(FileNotFoundError):
                self.tool.main()
        self.closed(1)

    def launch_both(self, fail):
        self.executable(self.bin / "sway", ready=True)
        self.executable(self.app / "LoomDesktop")
        with mock.patch.object(self.tool, "Wayland") as wayland, mock.patch.object(self.tool, "check") as check:
            def verify(loom, seat, turn, workspace):
                self.assertIs(loom, self.children[-1])
                self.assertEqual(len(self.children), 2)
                self.assertTrue(all(child.poll() is None for child in self.children))
                if fail:
                    raise RuntimeError("controlled assertion failure")

            check.side_effect = verify
            if fail:
                with self.assertRaisesRegex(RuntimeError, "controlled assertion failure"):
                    self.tool.main()
            else:
                self.tool.main()
                wayland.return_value.roundtrip.assert_called_once()
            check.assert_called_once()
        self.closed(2)

    def test_assertion_failure_closes_both(self):
        self.launch_both(True)

    def test_success_closes_both(self):
        self.launch_both(False)


if __name__ == "__main__":
    unittest.main()
