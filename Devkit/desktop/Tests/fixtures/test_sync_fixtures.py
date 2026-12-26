import os
import pathlib
import runpy
import subprocess
import sys
import tempfile
import unittest


SCRIPT = pathlib.Path(__file__).resolve().parents[2] / "sync-fixtures.py"
tool = runpy.run_path(str(SCRIPT))
closure = tool["closure"]


class SyncFixturesTests(unittest.TestCase):
    def test_wrong_arguments_end_with_a_message(self):
        with tempfile.TemporaryDirectory() as folder:
            root = pathlib.Path(folder)
            for arguments in ([root / "no-checkout", root / "out"], [root, root / "out", "inbox"]):
                with self.subTest(arguments=arguments):
                    result = subprocess.run(
                        [sys.executable, str(SCRIPT), *map(str, arguments)],
                        capture_output=True, text=True,
                    )
                    self.assertEqual(result.returncode, 1)
                    self.assertNotIn("Traceback", result.stderr)
                    self.assertFalse((root / "out").exists())

    def test_sync_preserves_sources_inside_generated_asset_folders(self):
        for asset in ("prelude", "theme", "icons", "media"):
            with self.subTest(asset=asset), tempfile.TemporaryDirectory() as folder:
                root = pathlib.Path(folder)
                generated = root / "assets" / asset
                generated.mkdir(parents=True)
                source = root / "inbox.loom"
                source.write_text(f'import "./assets/{asset}/label.loom"', encoding="utf-8")
                label = generated / "label.loom"
                label.write_text('Text("Label")', encoding="utf-8")
                draft = generated / "draft.loom"
                draft.write_text('Text("Unpublished")', encoding="utf-8")
                selected = "label=assets/prelude" if asset == "prelude" else "inbox=."
                result = subprocess.run(
                    [sys.executable, str(SCRIPT), str(root), str(root), selected],
                    capture_output=True, text=True,
                )
                self.assertNotEqual(result.returncode, 0)
                self.assertEqual(draft.read_text(encoding="utf-8"), 'Text("Unpublished")')
                self.assertEqual(label.read_text(encoding="utf-8"), 'Text("Label")')
                self.assertIn(str(generated.resolve()), result.stderr)
                self.assertFalse((root / "fixtures").exists())

    def test_sync_does_not_remove_a_screen_link_under_generated_assets(self):
        with tempfile.TemporaryDirectory() as folder:
            root = pathlib.Path(folder)
            generated = root / "work" / "prelude"
            generated.mkdir(parents=True)
            screen = root / "inbox.loom"
            screen.write_text('Text("Inbox")', encoding="utf-8")
            link = generated / "linked.loom"
            try:
                (root / "assets").symlink_to(generated.parent, target_is_directory=True)
                (root / "source-alias").symlink_to(generated, target_is_directory=True)
                link.symlink_to(screen)
            except (NotImplementedError, PermissionError) as error:
                self.skipTest(str(error))
            except OSError as error:
                if getattr(error, "winerror", None) != 1314:
                    raise
                self.skipTest(str(error))
            for name in ("assets/prelude/linked", "source-alias/linked"):
                with self.subTest(name=name):
                    result = subprocess.run(
                        [sys.executable, str(SCRIPT), str(root), str(root), f"{name}=."],
                        capture_output=True, text=True,
                    )
                    self.assertNotEqual(result.returncode, 0)
                    self.assertTrue(link.is_symlink())
                    self.assertFalse((root / "fixtures").exists())

    def test_sync_rejects_linked_output_destinations_before_writing(self):
        for kind in ("file-link", "parent-link", "hard-link", "assets-link",
                     "strings-link", "strings-hard-link", "directory-target"):
            with self.subTest(kind=kind), tempfile.TemporaryDirectory() as folder:
                root = pathlib.Path(folder)
                source = root / "checkout" / "screens"
                source.mkdir(parents=True)
                for name in ("first", "second"):
                    (source / f"{name}.loom").write_text(f'Text("{name}")', encoding="utf-8")
                output, outside = root / "out", root / "outside"
                output.mkdir()
                outside.mkdir()
                draft = outside / "first.loom"
                original = 'Text("Unrelated draft")'
                draft.write_text(original, encoding="utf-8")
                fixtures, assets = output / "fixtures", output / "assets"
                try:
                    if kind == "parent-link":
                        fixtures.symlink_to(outside, target_is_directory=True)
                    else:
                        fixtures.mkdir()
                        if kind == "file-link":
                            (fixtures / "first.loom").symlink_to(draft)
                        elif kind == "hard-link":
                            os.link(draft, fixtures / "first.loom")
                        elif kind == "assets-link":
                            (outside / "prelude").mkdir()
                            draft = outside / "prelude" / "keep.loom"
                            draft.write_text(original, encoding="utf-8")
                            assets.symlink_to(outside, target_is_directory=True)
                        elif kind in ("strings-link", "strings-hard-link"):
                            assets.mkdir()
                            strings = assets / "Localizable.strings"
                            if kind == "strings-link":
                                strings.symlink_to(draft)
                            else:
                                os.link(draft, strings)
                        elif kind == "directory-target":
                            (fixtures / "first.loom").mkdir()
                except (NotImplementedError, PermissionError) as error:
                    self.skipTest(str(error))
                except OSError as error:
                    if getattr(error, "winerror", None) != 1314:
                        raise
                    self.skipTest(str(error))
                result = subprocess.run(
                    [sys.executable, str(SCRIPT), str(source.parent), str(output),
                     "first=screens", "second=screens"],
                    capture_output=True, text=True,
                )
                self.assertEqual(result.returncode, 1)
                self.assertIn("fixture output", result.stderr)
                self.assertNotIn("Traceback", result.stderr)
                self.assertEqual(draft.read_text(encoding="utf-8"), original)
                self.assertFalse((fixtures / "second.loom").exists())

    def test_nested_screens_keep_their_own_mocks(self):
        files = {
            "left/item.loom": 'Text("Left")',
            "left/item.mock.json": '{"scenarios":{"left":{}}}',
            "right/item.loom": 'Text("Right")',
            "right/item.mock.json": '{"scenarios":{"right":{}}}',
        }
        with tempfile.TemporaryDirectory() as folder:
            root = pathlib.Path(folder)
            for name, source in files.items():
                file = root / "screens" / name
                file.parent.mkdir(parents=True, exist_ok=True)
                file.write_text(source, encoding="utf-8")
            screens = {"left/item": "screens", "right/item": "screens"}
            self.assertEqual(closure(root, screens), files)

    def test_nested_relative_imports_keep_their_paths(self):
        files = {
            "sample.loom": 'import "./summary.loom"\nimport "./left/item.loom"\nimport "./right/item.loom"',
            "summary.loom": 'Text("Summary")',
            "left/item.loom": 'import "./detail/label.loom"\nimport "../shared.loom"',
            "left/detail/label.loom": 'import "../../common/./label.loom"\nimport "../shared files/a+b.loom"\nText("Left")',
            "left/shared files/a+b.loom": 'Text("Extra")',
            "right/item.loom": 'import "./../shared.loom"\nText("Right")',
            "shared.loom": 'import "./common/label.loom"',
            "common/label.loom": 'Text("Label")',
            "sample.mock.json": "{}",
        }
        with tempfile.TemporaryDirectory() as folder:
            root = pathlib.Path(folder)
            for name, source in files.items():
                file = root / "screens" / name
                file.parent.mkdir(parents=True, exist_ok=True)
                file.write_text(source, encoding="utf-8")
            self.assertEqual(closure(root, {"sample": "screens"}), files)

    def test_indented_and_tab_separated_imports_keep_their_modules(self):
        files = {
            "sample.loom": '  import "./label.loom"\n\timport\tparts from "./parts.loom"\nText(label + parts.suffix)',
            "label.loom": 'let label = "Hello"',
            "parts.loom": '\timport\t"./nested/suffix.loom"\nlet suffix = nestedSuffix',
            "nested/suffix.loom": 'let nestedSuffix = "!"',
        }
        with tempfile.TemporaryDirectory() as folder:
            root = pathlib.Path(folder)
            for name, source in files.items():
                file = root / "screens" / name
                file.parent.mkdir(parents=True, exist_ok=True)
                file.write_text(source, encoding="utf-8")
            self.assertEqual(closure(root, {"sample": "screens"}), files)

    def test_imports_cannot_leave_the_screen_directory(self) -> None:
        source = 'import "../outside/item.loom"\nimport "./outside/.."'
        with tempfile.TemporaryDirectory() as folder:
            root = pathlib.Path(folder)
            screens = root / "screens"
            screens.mkdir()
            outside = root / "outside"
            outside.mkdir()
            (outside / "item.loom").write_text('Text("Outside")', encoding="utf-8")
            (screens / "sample.loom").write_text(source, encoding="utf-8")
            self.assertEqual(
                closure(root, {"sample": "screens"}), {"sample.loom": source}
            )

    def test_imports_follow_the_source_file_but_keep_the_exported_path(self) -> None:
        source = 'import "./left/item.loom"\nimport "./external.loom"'
        item = 'import "../shared.loom"'
        with tempfile.TemporaryDirectory() as folder:
            root = pathlib.Path(folder)
            screens = root / "screens"
            real = screens / "real" / "sub"
            real.mkdir(parents=True)
            (screens / "left").mkdir()
            (real / "item.loom").write_text(item, encoding="utf-8")
            (real.parent / "shared.loom").write_text('Text("Real")', encoding="utf-8")
            (screens / "shared.loom").write_text('Text("Other")', encoding="utf-8")
            (root / "outside.loom").write_text('Text("Outside")', encoding="utf-8")
            try:
                (screens / "left/item.loom").symlink_to(real / "item.loom")
                (screens / "external.loom").symlink_to(root / "outside.loom")
            except (NotImplementedError, PermissionError) as error:
                self.skipTest(str(error))
            except OSError as error:
                if getattr(error, "winerror", None) != 1314:
                    raise
                self.skipTest(str(error))
            (screens / "sample.loom").write_text(source, encoding="utf-8")
            self.assertEqual(
                closure(root, {"sample": "screens"}),
                {
                    "sample.loom": source,
                    "left/item.loom": item,
                    "shared.loom": 'Text("Real")',
                },
            )
            (screens / "alias.loom").symlink_to(real / "item.loom")
            screen = screens / "sample.loom"
            screen.write_text('import "./alias.loom"', encoding="utf-8")
            with self.assertRaisesRegex(ValueError, "shared.loom"):
                closure(root, {"sample": "screens"})
            screen.write_text(source + '\nimport "./shared.loom"', encoding="utf-8")
            with self.assertRaisesRegex(ValueError, "shared.loom"):
                closure(root, {"sample": "screens"})

    def test_icon_lists_are_found_in_the_app_and_in_the_package(self):
        entries = '= [\n        ("icon.%s", .%s),\n    ]\n'
        lists = [entries % name for name in (("direct", "tabContacts"), ("upright", "settingsSecurity"), ("asset", "iconQuote"))]
        old = "private let loomBaseDirectIcons {}private let loomBaseUprightIcons {}private let loomBaseAssets {}private var bundledIconsTheme".format(*lists)
        shared = "private static let directIcons {}private static let uprightIcons {}private static let assets {}".format(*lists)
        app = 'private let loomAppImageSpecs = [("icon.wallet", "Wallet")]\n    let files: [("icon.paper", "Paper")]'
        for files in ({tool["INSTALL"]: old}, {tool["INSTALL"]: app, tool["IMAGES"]: shared}):
            with tempfile.TemporaryDirectory() as folder:
                root = pathlib.Path(folder)
                for name, source in files.items():
                    (root / name).parent.mkdir(parents=True, exist_ok=True)
                    (root / name).write_text(source, encoding="utf-8")
                source, upright = tool["icon_tables"](root)
                self.assertEqual([name in source for name in ("icon.direct", "icon.upright", "icon.asset", "icon.wallet", "icon.paper")], [True, True, True, tool["IMAGES"] in files, False])
                self.assertEqual([name in upright for name in ("icon.direct", "icon.upright", "icon.asset")], [False, True, False])
