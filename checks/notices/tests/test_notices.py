import json
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import notices

MIT = "MIT License\n\nPermission is hereby granted, free of charge, to any person obtaining a copy\n"
PINS = """[[pin]]
name = "onnxruntime-nuget"
version = "1.24.2"
url = "https://example.org/ort.zip"
notices = "https://example.org/notices"
sha256 = "%s"
licence = "MIT"
""" % ("a" * 64)


def write(path, text):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text, encoding="utf-8")


class Scratch(unittest.TestCase):
    def setUp(self):
        self.dir = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.dir, True)


class Cargo(Scratch):
    def metadata(self, crates):
        packages = []
        for name, version, files in crates:
            folder = self.dir / f"{name}-{version}"
            folder.mkdir()
            for f, text in files.items():
                write(folder / f, text)
            packages.append({"id": f"{name} {version}", "name": name, "version": version,
                             "manifest_path": str(folder / "Cargo.toml"), "license": "MIT"})
        own = {"id": "own 0.1.0", "name": "own", "version": "0.1.0", "manifest_path": str(self.dir / "Cargo.toml")}
        return {"workspace_members": ["own 0.1.0"], "packages": packages + [own]}

    def test_workspace_crates_are_left_out(self):
        rows = notices.cargo_from_metadata(self.metadata([("a", "1.0.0", {"LICENSE-MIT": MIT})]), [])
        self.assertEqual([r[0] for r in rows], ["a"])

    def test_a_crate_without_text_uses_the_fallback(self):
        fb = self.dir / "fb"
        write(fb / "a-1.0.0" / "LICENSE", MIT)
        write(fb / "a-1.0.0" / "SOURCE", "https://example.org")
        rows = notices.cargo_from_metadata(self.metadata([("a", "1.0.0", {})]), [fb])
        self.assertEqual([f for f, _ in rows[0][4]], ["LICENSE"])

    def test_a_composed_fallback_is_marked_in_the_text(self):
        fb = self.dir / "fb"
        write(fb / "a-1.0.0" / "LICENSE", MIT)
        write(fb / "a-1.0.0" / "SOURCE", "no licence file published; text built from the package's SPDX id and author")
        rows = notices.cargo_from_metadata(self.metadata([("a", "1.0.0", {})]), [fb])
        self.assertTrue(rows[0][4][0][1].startswith("[no licence file published; text built from"))

    def test_a_fallback_for_another_version_does_not_count(self):
        fb = self.dir / "fb"
        write(fb / "a-0.9.0" / "LICENSE", MIT)
        rows = notices.cargo_from_metadata(self.metadata([("a", "1.0.0", {})]), [fb])
        self.assertEqual(rows[0][4], [])

    def test_real_cargo_on_a_crate_with_a_path_dependency(self):
        if not shutil.which("cargo"):
            self.skipTest("no cargo")
        manifest = '[package]\nname = "own"\nversion = "0.1.0"\nedition = "2021"\n[dependencies]\ndep = { path = "dep" }\n'
        manifest += '[dev-dependencies]\ndevonly = { path = "devonly" }\n[build-dependencies]\nbuildonly = { path = "buildonly" }\n'
        write(self.dir / "Cargo.toml", manifest)
        write(self.dir / "build.rs", "fn main() {}")
        for name in ("devonly", "buildonly"):
            write(self.dir / name / "Cargo.toml", f'[package]\nname = "{name}"\nversion = "1.0.0"\nedition = "2021"\nlicense = "MIT"\n')
            write(self.dir / name / "src" / "lib.rs", "")
            write(self.dir / name / "LICENSE", MIT)
        write(self.dir / "src" / "lib.rs", "")
        write(self.dir / "dep" / "Cargo.toml", '[package]\nname = "dep"\nversion = "2.0.0"\nedition = "2021"\nlicense = "MIT"\n')
        write(self.dir / "dep" / "src" / "lib.rs", "")
        write(self.dir / "dep" / "LICENSE", MIT)
        subprocess.run(["cargo", "generate-lockfile", "--manifest-path", str(self.dir / "Cargo.toml")], check=True, capture_output=True)
        out = self.dir / "N.txt"
        args = ["--repo", str(self.dir), "--name", "Fixture", "--cargo", "Cargo.toml", "--out", str(out)]
        self.assertEqual(notices.main(args), 0)
        text = out.read_text(encoding="utf-8")
        self.assertIn("dep 2.0.0\n  MIT", text)
        self.assertNotIn("own 0.1.0", text)
        self.assertNotIn("devonly", text)
        self.assertNotIn("buildonly", text)
        self.assertEqual(notices.main(args + ["--check"]), 0)


class Npm(Scratch):
    def lock(self, packages):
        write(self.dir / "package-lock.json", json.dumps({"lockfileVersion": 3, "packages": packages}))

    def test_production_packages_only_with_texts_from_node_modules(self):
        self.lock({
            "": {"name": "app"},
            "node_modules/a": {"version": "1.0.0", "license": "MIT"},
            "node_modules/@s/b": {"version": "2.0.0", "license": "ISC"},
            "node_modules/a/node_modules/c": {"version": "3.0.0"},
            "node_modules/d": {"version": "1.0.0", "dev": True, "license": "MIT"},
            "node_modules/own": {"resolved": "own", "link": True},
            "packages/w": {"version": "1.0.0"},
        })
        write(self.dir / "node_modules/a/LICENSE", MIT)
        write(self.dir / "node_modules/@s/b/license.md", "ISC text")
        write(self.dir / "node_modules/a/node_modules/c/package.json", '{"license": "MIT"}')
        write(self.dir / "node_modules/a/node_modules/c/LICENSE", MIT)
        rows = notices.npm(self.dir, [])
        self.assertEqual(sorted((r[0], r[2]) for r in rows), [("@s/b", "ISC"), ("a", "MIT"), ("c", "MIT")])
        self.assertTrue(all(r[4] for r in rows))

    def test_dev_optional_packages_are_kept(self):
        self.lock({"node_modules/a": {"version": "1.0.0", "license": "MIT", "devOptional": True},
                   "node_modules/b": {"version": "1.0.0", "license": "MIT", "dev": True}})
        write(self.dir / "node_modules/a/LICENSE", MIT)
        self.assertEqual([r[0] for r in notices.npm(self.dir, [])], ["a"])

    def test_platform_builds_never_read_node_modules_so_every_platform_agrees(self):
        base = {"version": "1.0.0", "license": "MIT", "optional": True, "cpu": ["x64"]}
        self.lock({
            "node_modules/@x/lib-win32-x64": {**base, "os": ["win32"]},
            "node_modules/@x/lib-linux-x64": {**base, "os": ["linux"]},
            "node_modules/a": {"version": "1.0.0", "license": "MIT"},
        })
        write(self.dir / "node_modules/a/LICENSE", MIT)
        args = ["--repo", str(self.dir), "--name", "X", "--npm", "."]
        outputs = []
        for installed in ("win32", "linux"):
            shutil.rmtree(self.dir / "node_modules/@x", ignore_errors=True)
            write(self.dir / f"node_modules/@x/lib-{installed}-x64/LICENSE", "text of " + installed)
            out = self.dir / f"{installed}.txt"
            self.assertEqual(notices.main(args + ["--out", str(out)]), 0)
            outputs.append(out.read_text(encoding="utf-8"))
        self.assertEqual(outputs[0], outputs[1])
        self.assertIn("(optional package: licence text not copied)", outputs[0])
        self.assertNotIn("text of", outputs[0])

    def test_an_optional_package_without_platform_fields_is_not_read_from_node_modules(self):
        self.lock({"node_modules/o": {"version": "1.0.0", "license": "MIT", "optional": True}})
        write(self.dir / "node_modules/o/LICENSE", "installed here only")
        rows = notices.npm(self.dir, [])
        self.assertIsNone(rows[0][4])

    def test_a_missing_text_is_an_error_and_a_fallback_fixes_it(self):
        self.lock({"node_modules/a": {"version": "1.0.0", "license": "MIT"}})
        args = ["--repo", str(self.dir), "--name", "X", "--npm", ".", "--out", str(self.dir / "N.txt")]
        self.assertEqual(notices.main(args), 1)
        fb = self.dir / "fb"
        write(fb / "a-1.0.0" / "LICENSE", MIT)
        self.assertEqual(notices.main(args + ["--fallback", str(fb)]), 0)

    def test_check_notices_a_stale_file(self):
        self.lock({"node_modules/a": {"version": "1.0.0", "license": "MIT"}})
        write(self.dir / "node_modules/a/LICENSE", MIT)
        args = ["--repo", str(self.dir), "--name", "X", "--npm", ".", "--out", str(self.dir / "N.txt")]
        self.assertEqual(notices.main(args + ["--check"]), 1)
        notices.main(args)
        self.assertEqual(notices.main(args + ["--check"]), 0)
        self.lock({"node_modules/a": {"version": "1.0.1", "license": "MIT"}})
        write(self.dir / "node_modules/a/LICENSE", MIT)
        self.assertEqual(notices.main(args + ["--check"]), 1)


class Paths(Scratch):
    def test_relative_paths_are_under_the_repo(self):
        write(self.dir / "package-lock.json", json.dumps({"packages": {"node_modules/a": {"version": "1.0.0", "license": "MIT"}}}))
        write(self.dir / "fb" / "a-1.0.0" / "LICENSE", MIT)
        args = ["--repo", str(self.dir), "--name", "X", "--npm", ".", "--fallback", "fb", "--out", "out/N.txt"]
        (self.dir / "out").mkdir()
        self.assertEqual(notices.main(args), 0)
        self.assertTrue((self.dir / "out" / "N.txt").is_file())
        self.assertEqual(notices.main(args + ["--check"]), 0)


class Usage(Scratch):
    def test_a_component_without_pins_is_a_usage_error(self):
        with self.assertRaises(SystemExit) as raised:
            notices.main(["--repo", str(self.dir), "--name", "X", "--component", "onnxruntime"])
        self.assertEqual(raised.exception.code, 2)

    def test_an_unknown_component_is_a_usage_error(self):
        write(self.dir / "pins.toml", PINS)
        with self.assertRaises(SystemExit) as raised:
            notices.main(["--repo", str(self.dir), "--name", "X", "--pins", "pins.toml", "--component", "nope"])
        self.assertEqual(raised.exception.code, 2)


class Others(Scratch):
    def test_swift_pins_of_both_file_versions(self):
        state = {"version": "1.2.3", "revision": "r"}
        v2 = {"pins": [{"identity": "Foo", "location": "https://example.org/foo", "state": state}]}
        v1 = {"object": {"pins": [{"package": "Foo", "repositoryURL": "https://example.org/foo", "state": state}]}}
        write(self.dir / "co/Foo/LICENSE", MIT)
        for i, data in enumerate((v2, v1)):
            write(self.dir / f"r{i}.json", json.dumps(data))
            rows = notices.swift(self.dir / f"r{i}.json", self.dir / "co", [])
            self.assertEqual(rows[0][:3], ("Foo" if i == 0 else "foo", "1.2.3", "MIT"))
            self.assertTrue(rows[0][4])

    def test_gradle_keeps_only_release_runtime_classpaths(self):
        lines = [
            "# comment",
            "x:lib:1.0=releaseRuntimeClasspath,debugRuntimeClasspath",
            "k:kotlin:1.0=releaseUnitTestRuntimeClasspath,releaseAndroidTestRuntimeClasspath",
            "d:dbg:1.0=debugRuntimeClasspath",
            "t:tool:1.0=kotlinCompilerClasspath,lintClassPath",
            "j:jvm:2.0=runtimeClasspath",
            "empty=",
        ]
        write(self.dir / "gradle.lockfile", chr(10).join(lines))
        fb = self.dir / "fb"
        for key in ("x_lib-1.0", "j_jvm-2.0"):
            write(fb / key / "LICENSE", MIT)
        rows = notices.gradle(self.dir / "gradle.lockfile", [fb])
        self.assertEqual(sorted(r[0] for r in rows), ["j:jvm", "x:lib"])

    def test_pins_and_components_fill_in_versions(self):
        text = notices.render("X", {}, pins_text=PINS, components=["onnxruntime"])
        self.assertIn("onnxruntime-nuget 1.24.2\n  MIT\n  https://example.org/ort.zip", text)
        self.assertIn("ONNX Runtime 1.24.2 (MIT)", text)
        self.assertIn("THIRD PARTY SOFTWARE NOTICES AND INFORMATION", text)
        self.assertNotIn("github.com/microsoft/onnxruntime", text)
        self.assertNotIn("{{", text)

    def test_equal_texts_are_listed_once(self):
        rows = [("a", "1", "MIT", "s", [("L", MIT)]), ("b", "2", "MIT", "s", [("L", MIT + "\n")])]
        sections = notices.text_sections(rows)
        self.assertEqual(len(sections), 1)
        self.assertEqual(sections[0][0], ["a 1", "b 2"])

    def test_uniffi_note_appears_with_uniffi(self):
        rows = [("uniffi", "0.32.0", "MPL-2.0", "s", [("L", "t")])]
        self.assertIn("UniFFI (MPL-2.0)", notices.render("X", {"Rust crates": rows}))
        self.assertNotIn("UniFFI", notices.render("X", {"Rust crates": [("a", "1", "MIT", "s", [("L", "t")])]}))


class Fallbacks(unittest.TestCase):
    def test_every_shared_fallback_has_a_text_and_a_source_note(self):
        for folder in (Path(notices.__file__).parent / "licences").iterdir():
            names = {f.name for f in folder.iterdir()}
            self.assertIn("SOURCE", names, folder.name)
            self.assertTrue(names - {"SOURCE"}, folder.name)


if __name__ == "__main__":
    unittest.main()
