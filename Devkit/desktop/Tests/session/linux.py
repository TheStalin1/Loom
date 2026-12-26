import os
import select
import subprocess
import sys
import tempfile

import dbus.bus
import dbus.service
from dbus.mainloop.glib import DBusGMainLoop
from gi.repository import GLib

LOGIN = "org.freedesktop.login1"
GNOME = "org.gnome.ScreenSaver"
KDE = "org.freedesktop.ScreenSaver"
MUTTER = "org.gnome.Mutter.DisplayConfig"
PROPERTIES = "org.freedesktop.DBus.Properties"


class Properties(dbus.service.Object):
    def __init__(self, bus, path, interface, values):
        super().__init__(bus, path)
        self.interface = interface
        self.values = values

    @dbus.service.method(PROPERTIES, in_signature="s", out_signature="a{sv}")
    def GetAll(self, interface):
        assert interface == self.interface
        return self.values

    @dbus.service.method(PROPERTIES, in_signature="ss", out_signature="v")
    def Get(self, interface, name):
        assert interface == self.interface
        return self.values[name]

    @dbus.service.signal(PROPERTIES, signature="sa{sv}as")
    def PropertiesChanged(self, interface, changed, invalidated):
        pass

    def report(self, name):
        self.PropertiesChanged(self.interface, {name: self.values[name]}, [])


class Manager(dbus.service.Object):
    @dbus.service.method(LOGIN + ".Manager", in_signature="ssss", out_signature="h")
    def Inhibit(self, what, who, why, mode):
        assert (what, mode) == ("sleep", "delay") and who and why
        reader, writer = os.pipe()
        delays.append(reader)
        delay = dbus.types.UnixFd(writer)
        os.close(writer)
        return delay

    @dbus.service.signal(LOGIN + ".Manager", signature="b")
    def PrepareForSleep(self, start):
        pass


def screen_saver(name):
    class ScreenSaver(dbus.service.Object):
        @dbus.service.method(name, out_signature="b")
        def GetActive(self):
            return values["ScreenSaver"]

        @dbus.service.signal(name, signature="b")
        def ActiveChanged(self, active):
            pass

    return ScreenSaver


class Controller(dbus.service.Object):
    def __init__(self):
        super().__init__(connect("session"), "/test")
        self.connection.request_name("test.Session")
        self.services = {}
        self.toggle(GNOME, True)
        self.toggle(MUTTER, True)

    def toggle(self, name, on):
        if not on:
            self.services.pop(name)[0].close()
            return
        bus = connect("system" if name == LOGIN else "session")
        path = "/" + name.replace(".", "/")
        if name == LOGIN:
            Properties(bus, path + "/session/auto", LOGIN + ".Session", session)
            objects = Manager(bus, path), Properties(bus, path + "/session/_32", LOGIN + ".Session", session)
        elif name == MUTTER:
            objects = (Properties(bus, path, MUTTER, displays),)
        else:
            objects = (screen_saver(name)(bus, path),)
        self.services[name] = bus, *objects
        bus.request_name(name)

    @dbus.service.method("test.Session", in_signature="sb", out_signature="u")
    def Set(self, name, on):
        login = self.services.get(LOGIN)
        if name == "bus" and on:
            buses["system"] = daemon("system")
            self.toggle(LOGIN, True)
        elif name == "bus":
            self.toggle(LOGIN, False)
            buses["system"].kill()
            buses["system"].wait()
        elif name in (LOGIN, GNOME, KDE):
            self.toggle(name, on)
        elif name in session:
            session[name] = on
            if login:
                login[2].report(name)
        elif name == "PrepareForSleep":
            login[1].PrepareForSleep(on)
        elif name == "ScreenSaver":
            values[name] = on
            (self.services.get(GNOME) or self.services[KDE])[1].ActiveChanged(on)
        elif name == "Displays":
            displays["PowerSaveMode"] = dbus.Int32(0 if on else 3)
            self.services[MUTTER][1].report("PowerSaveMode")
        elif name != "delays":
            raise ValueError(name)
        poller = select.poll()
        for reader in delays:
            poller.register(reader, select.POLLIN)
        closed = {reader for reader, _ in poller.poll(0)}
        for reader in closed:
            os.close(reader)
        delays[:] = [reader for reader in delays if reader not in closed]
        return len(delays)


def address(name):
    return f"unix:path={folder}/{name}"


def connect(name):
    return dbus.bus.BusConnection(address(name))


def daemon(name):
    process = subprocess.Popen(["dbus-daemon", "--session", "--nofork", "--print-address", "--address=" + address(name)], stdout=subprocess.PIPE)
    process.stdout.readline()
    return process


def finished(pid, status):
    child.returncode = os.waitstatus_to_exitcode(status)
    loop.quit()


def check_delays():
    from types import SimpleNamespace

    controller = SimpleNamespace(services={})

    def token():
        return Manager.Inhibit(None, "sleep", "verification", "checker", "delay").take()

    def expect(actual, expected):
        if actual != expected:
            raise AssertionError(f"expected {expected}, found {actual}")

    def count():
        return Controller.Set(controller, "delays", True)

    before = len(os.listdir("/proc/self/fd"))
    held = token()
    try:
        expect(count(), 1)
        for _ in range(1100):
            transient = token()
            try:
                expect(count(), 2)
            finally:
                os.close(transient)
            expect(count(), 1)
        expect(len(delays), 1)
    finally:
        os.close(held)
    expect((count(), len(delays), len(os.listdir("/proc/self/fd"))), (0, 0, before))
    print(f"1100 closed delay tokens, held-token counts preserved, open descriptors back to {before}")


DBusGMainLoop(set_as_default=True)
session = {"Active": True, "LockedHint": False}
displays = {"PowerSaveMode": dbus.Int32(0)}
values = {"ScreenSaver": False}
delays = []
if sys.argv[1:] == ["--check-delays"]:
    check_delays()
    sys.exit(0)
with tempfile.TemporaryDirectory() as folder:
    buses = {"session": daemon("session")}
    try:
        controller = Controller()
        loop = GLib.MainLoop()
        env = os.environ | {"DBUS_SYSTEM_BUS_ADDRESS": address("system"), "DBUS_SESSION_BUS_ADDRESS": address("session"), "LOOM_SESSION_SMOKE": "1"}
        child = subprocess.Popen(sys.argv[1:], env=env)
        GLib.child_watch_add(child.pid, finished)
        loop.run()
    finally:
        for bus in buses.values():
            bus.kill()
sys.exit(child.returncode)
