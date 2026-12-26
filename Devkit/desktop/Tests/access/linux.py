import os
import pathlib
import subprocess
import sys
import tempfile
import time
from contextlib import ExitStack

import gi

gi.require_version("Atspi", "2.0")
from gi.repository import Atspi, Gio, GLib  # noqa: E402

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1] / "ime"))
from linux import Wayland  # noqa: E402


def wait(find, what):
    for _ in range(100):
        try:
            found = find()
        except GLib.Error:
            found = None
        if found:
            return found
        time.sleep(0.1)
    raise SystemExit(f"timed out: {what}")


class Events:
    def __init__(self):
        self.heard = []
        self.listener = Atspi.EventListener.new(lambda event: self.heard.append((event.type, event.source.get_name(), event.detail1, event.any_data)))
        for name in ("object:text-caret-moved", "object:text-selection-changed", "object:announcement"):
            self.listener.register(name)

    def listen(self, seconds):
        end = time.monotonic() + seconds
        while time.monotonic() < end:
            if not GLib.MainContext.default().iteration(False):
                time.sleep(0.01)

    def said(self):
        return [event[3] for event in self.heard if event[0].startswith("object:announcement")]


def walk(node):
    yield node
    for index in range(node.get_child_count()):
        child = node.get_child_at_index(index)
        if child:
            yield from walk(child)


def stop(process):
    process.kill()
    process.wait(timeout=5)


def main():
    if len(sys.argv) != 2:
        raise SystemExit("usage: linux.py LoomDesktop-folder")
    if "LOOM_ACCESS_BUS" not in os.environ:
        os.execvpe("dbus-run-session", ["dbus-run-session", "--", sys.executable, *sys.argv], os.environ | {"LOOM_ACCESS_BUS": "1"})
    app = pathlib.Path(sys.argv[1]).resolve()
    with tempfile.TemporaryDirectory() as folder, tempfile.TemporaryFile() as log, ExitStack() as started:
        runtime = pathlib.Path(folder)
        (runtime / "sway").write_text("output HEADLESS-1 resolution 800x600\n")
        env = {k: v for k, v in os.environ.items() if k not in ("DISPLAY", "WAYLAND_DISPLAY", "SWAYSOCK")}
        env |= {"XDG_RUNTIME_DIR": str(runtime), "WLR_BACKENDS": "headless", "WLR_RENDERER": "pixman", "WLR_LIBINPUT_NO_DEVICES": "1"}
        bus = Gio.bus_get_sync(Gio.BusType.SESSION)

        def turn(name, on):
            bus.call_sync("org.a11y.Bus", "/org/a11y/bus", "org.freedesktop.DBus.Properties", "Set",
                          GLib.Variant("(ssv)", ("org.a11y.Status", name, GLib.Variant("b", on))), None, 0, -1, None)

        def workspace(number):
            socket = next(runtime.glob("sway-ipc.*.sock"))
            subprocess.run(["swaymsg", "-s", str(socket), "workspace", str(number)], env=env, stdout=subprocess.DEVNULL, check=True)

        turn("ScreenReaderEnabled", False)
        turn("IsEnabled", True)
        Atspi.init()
        sway = subprocess.Popen(["sway", "-c", str(runtime / "sway")], env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        started.callback(stop, sway)
        wait(lambda: (runtime / "wayland-1").exists(), "sway")
        seat = Wayland(str(runtime / "wayland-1"))
        loom = subprocess.Popen([app / "LoomDesktop", pathlib.Path(__file__).with_name("access.loom")], env=env | {"WAYLAND_DISPLAY": "wayland-1"},
                                stdout=log, stderr=log)
        started.callback(stop, loom)
        try:
            check(loom, seat, lambda on: turn("ScreenReaderEnabled", on), workspace)
            seat.roundtrip()
        except BaseException:
            log.seek(0)
            sys.stderr.write(log.read().decode(errors="replace")[-2000:])
            raise


def check(loom, seat, screen_reader, workspace):
    def nodes():
        desktop = Atspi.get_desktop(0)
        for index in range(desktop.get_child_count()):
            child = desktop.get_child_at_index(index)
            if child and child.get_process_id() == loom.pid:
                child.clear_cache()
                return list(walk(child))
        return []

    def find(role, name):
        return next((n for n in nodes() if n.get_role_name() == role and n.get_name() == name), None)

    def state():
        return next((n.get_name() for n in nodes() if n.get_name().startswith("state ")), "")

    def expect(text):
        wait(lambda: state() == text, f"{text!r}, last {state()!r}")

    def press(role, name):
        node = wait(lambda: find(role, name), f"{role} {name}")
        if not node.get_action_iface().do_action(0):
            raise SystemExit(f"{name} refused the press")

    wait(state, "the screen")
    for node in nodes():
        extents = node.get_component_iface().get_extents(Atspi.CoordType.WINDOW) if node.get_component_iface() else None
        print(node.get_role_name(), repr(node.get_name()), extents and (extents.x, extents.y, extents.width, extents.height))
    if any("Nothing here" in n.get_name() for n in nodes()):
        raise SystemExit("a view with the role none is exposed")
    expect("state false 40 0 0 none")
    press("push button", "Save")
    expect("state false 40 1 0 none")
    press("radio button", "Night")
    expect("state false 40 1 1 none")
    press("link", "rules")
    expect("state false 40 1 1 https://example.com/rules")
    toggle = find("toggle button", "Alerts") or find("switch", "Alerts")
    if not toggle:
        raise SystemExit("no switch")
    toggle.get_action_iface().do_action(0)
    expect("state true 40 1 1 https://example.com/rules")
    find("slider", "Volume").get_value_iface().set_current_value(70)
    expect("state true 70 1 1 https://example.com/rules")
    find("entry", "Name").get_component_iface().grab_focus()
    wait(lambda: find("entry", "Name").get_state_set().contains(Atspi.StateType.FOCUSED), "the focused field")
    check_text(find, nodes, seat)
    check_secrets(find, nodes, screen_reader, workspace)
    check_frames(find, press, expect)
    print("passed")


def check_secrets(find, nodes, screen_reader, workspace):
    def spoken():
        screen = nodes()
        texts = [text for n in screen for text in (n.get_name(), n.get_description(), Atspi.Text.get_text(n, 0, -1) if n.get_text_iface() else "")]
        if not any(text.startswith("state ") for text in texts):
            return None
        return [word for word in ("amber leaf", "river stone") if any(word in text for text in texts)]

    def expect(words, what):
        start = time.monotonic()
        wait(lambda: spoken() == words, what)
        print(what, words, f"{time.monotonic() - start:.1f} s")

    def stay_silent(what):
        time.sleep(1)
        heard = wait(lambda: (spoken(),), what)[0]
        print(what, heard)
        if heard != []:
            raise SystemExit(f"sensitive texts are read: {what}")

    stay_silent("no screen reader")
    for _ in range(2):
        screen_reader(True)
        expect(["amber leaf", "river stone"], "screen reader on")
        screen_reader(False)
        expect([], "screen reader off")
    screen_reader(True)
    expect(["amber leaf", "river stone"], "screen reader on")
    workspace(2)
    time.sleep(1)
    screen_reader(False)
    time.sleep(1)
    names = wait(lambda: [n.get_name() for n in nodes()], "the window out of sight")
    print("screen reader off out of sight", names)
    if any(word in name for name in names for word in ("amber leaf", "river stone")):
        raise SystemExit("a window out of sight keeps sensitive texts")
    workspace(1)
    expect([], "shown again")


def check_frames(find, press, expect):
    def extents():
        frame = find("push button", "Below").get_component_iface().get_extents(Atspi.CoordType.WINDOW)
        return frame.width, frame.height

    if extents() != (0, 0):
        raise SystemExit(f"a button that is scrolled out has a frame of {extents()}")
    press("push button", "Below")
    expect("state true 70 1 1 below")
    find("push button", "Below").get_component_iface().scroll_to(Atspi.ScrollType.ANYWHERE)
    wait(lambda: min(extents()) > 0, "the button in sight")
    print("scrolled to", extents())


def check_text(find, nodes, seat):
    events = Events()
    word, line = Atspi.TextGranularity.WORD, Atspi.TextGranularity.LINE

    def text(name):
        found = wait(lambda: find("entry", name) or find("text", name), name).get_text_iface()
        if not found:
            raise SystemExit(f"{name} offers no text")
        return found

    def at(name, offset, size):
        found = Atspi.Text.get_string_at_offset(text(name), offset, size)
        return found.content, found.start_offset, found.end_offset

    def same(what, found, wanted):
        print(what, repr(found))
        if found != wanted:
            raise SystemExit(f"{what}: expected {wanted!r}")

    def caret(name, offset):
        wait(lambda: Atspi.Text.get_caret_offset(text(name)) == offset, f"the caret at {offset}")

    def content(name):
        return Atspi.Text.get_text(text(name), 0, Atspi.Text.get_character_count(text(name)))

    same("name", content("Name"), "Ann")
    seat.press("Left")
    caret("Name", 2)
    events.listen(0.3)
    same("caret events", [e[1:3] for e in events.heard if e[0].startswith("object:text-caret-moved")][-1:], [("Name", 2)])
    Atspi.Text.set_caret_offset(text("Name"), 1)
    caret("Name", 1)
    seat.press("b")
    wait(lambda: content("Name") == "Abnn", "a letter at the new caret")
    caret("Name", 2)

    note = content("Note")
    family, hebrew = note.index("\U0001f468"), note.index("\u05e9")
    same("note", note, "Zoë \U0001f468\u200d\U0001f469\u200d\U0001f467 says\none two three four five six seven eight nine ten eleven twelve\nשלום world")
    Atspi.Text.set_caret_offset(text("Note"), family)
    caret("Note", family)
    same("character", at("Note", family, Atspi.TextGranularity.CHAR), (note[family:family + 5], family, family + 5))
    same("word", at("Note", 1, word)[0], "Zoë " + note[family:family + 6])
    lines, offset = [], 0
    while offset < len(note):
        found, start, end = at("Note", offset, line)
        lines.append(found)
        offset = max(end, offset + 1)
    same("lines", lines[:1] + lines[-1:] + ["".join(lines) == note, len(lines) > 3], [note[:note.index("\n") + 1], "שלום world", True, True])
    first, second = (Atspi.Text.get_character_extents(text("Note"), hebrew + i, Atspi.CoordType.WINDOW) for i in (0, 1))
    same("right to left", first.x > second.x and first.width > 0 and first.y == second.y, True)
    Atspi.Text.add_selection(text("Note"), hebrew, hebrew + 4)
    wait(lambda: Atspi.Text.get_n_selections(text("Note")) == 1, "a selection")
    chosen = Atspi.Text.get_selection(text("Note"), 0)
    same("selection", note[chosen.start_offset:chosen.end_offset], "שלום")
    seat.press("BackSpace")
    wait(lambda: content("Note") == note.replace("שלום", ""), "the erased selection")

    for node in nodes():
        offered = node.get_text_iface()
        words = [node.get_name(), node.get_description(), Atspi.Text.get_text(offered, 0, -1) if offered else ""]
        if any("hunter2" in word for word in words):
            raise SystemExit("the password is exposed")
    same("password", bool(wait(lambda: find("password text", "Password"), "the password").get_text_iface()), False)

    events.listen(0.5)
    events.heard.clear()
    find("push button", "Blink").get_action_iface().do_action(0)
    events.listen(1)
    same("a short wait says", events.said(), [])
    find("push button", "Load").get_action_iface().do_action(0)
    events.listen(2)
    same("a long wait says", events.said(), ["Loading", "Done"])


if __name__ == "__main__":
    main()
