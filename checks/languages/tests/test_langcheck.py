import io
import json
import shutil
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import jsliteral
import langcheck


def write(path, text):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text, encoding="utf-8")


class Literal(unittest.TestCase):
    def parse(self, text):
        return jsliteral.Reader(text).object()

    def test_keys_strings_and_comments(self):
        t = self.parse("{ a: 'x', 'b.c': \"y\", /* c */ d: `z`, // gone\n e: 'it\\'s' }")
        self.assertEqual(t, {"a": "x", "b.c": "y", "d": "z", "e": "it's"})

    def test_concatenation_and_escapes(self):
        t = self.parse("{ a: 'one ' + 'two', b: 'caf\\u00e9\\n' }")
        self.assertEqual(t, {"a": "one two", "b": "café\n"})

    def test_malformed_input_is_an_error_not_a_hang(self):
        bad = ["{ a: [ } ] }", "{ a: 'b' ] }", "{ a: 'x\\u12' }", "{ a: 'x\\u{zz}' }", "{ a: 'open }",
               "{ a: " + "[" * 300 + " }", "{ a: " + "{ b: " * 300]
        for text in bad:
            with self.assertRaises(jsliteral.LiteralError, msg=text[:20]):
                self.parse(text)

    def test_functions_and_calls_are_opaque_and_do_not_break_the_next_key(self):
        t = self.parse("{ f: (v, t) => v.r ? t('a, b', v) + ',' : 'J', g: v => { return [1, 2]; }, h(x) { return 'q'; }, z: 'ok' }")
        self.assertEqual(t, {"f": None, "g": None, "h": None, "z": "ok"})

    def test_nested_objects_arrays_and_trailing_commas(self):
        t = self.parse("{ a: { one: 'x', other: 'y', }, b: ['p', ['q']], }")
        self.assertEqual(t, {"a": {"one": "x", "other": "y"}, "b": ["p", ["q"]]})

    def test_spread_and_computed_keys_are_dropped(self):
        self.assertEqual(self.parse("{ ...rest, [k]: 'v', a: 'b' }"), {"a": "b"})

    def test_find_object_by_pattern(self):
        text = "const RANKS = [1];\nconst de: Locale = { a: 'x' };\n"
        self.assertEqual(jsliteral.find_object(text, langcheck.LOCALE_PATTERNS), {"a": "x"})
        self.assertEqual(jsliteral.find_object("I18n.add('de', { a: 'x' });", langcheck.LOCALE_PATTERNS), {"a": "x"})
        self.assertEqual(jsliteral.find_object("LANG['de'] = { a: 'x' };", langcheck.LOCALE_PATTERNS), {"a": "x"})


class Compare(unittest.TestCase):
    def test_every_problem_kind(self):
        base = {"a": "Hello {name}", "b": "Two", "c": "Count %d", "d": {"one": "{n} item", "other": "{n} items"}, "e": "Plain", "f": "x"}
        got = {"a": "Hallo", "c": "Zahl %1$d", "d": {"one": "{n}", "other": "{n}"}, "e": "  ", "f": {"other": "x"}, "g": "extra"}
        p = langcheck.compare(base, got)
        self.assertEqual(p["missing"], ["b"])
        self.assertEqual(p["extra"], ["g"])
        self.assertEqual(p["empty"], ["e"])
        self.assertEqual([x.split(":")[0] for x in p["placeholders"]], ["a"])
        self.assertEqual([x.split(":")[0] for x in p["shape"]], ["f"])

    def test_positional_printf_matches_plain(self):
        self.assertEqual(langcheck.compare({"a": "%s of %s"}, {"a": "%2$s von %1$s"})["placeholders"], [])

    def test_positional_types_are_kept(self):
        self.assertEqual(langcheck.compare({"a": "%s has %d"}, {"a": "%2$d von %1$s"})["placeholders"], [])
        self.assertTrue(langcheck.compare({"a": "%s has %d"}, {"a": "%2$s von %1$d"})["placeholders"])
        self.assertTrue(langcheck.compare({"a": "%1$s %2$d"}, {"a": "%1$d %2$s"})["placeholders"])

    def test_default_aliases_for_android_chinese_and_portuguese(self):
        langs = langcheck.Languages(json.loads((Path(langcheck.__file__).parent / "languages.json").read_text(encoding="utf-8")), {})
        for code, want in (("zh-CN", "zh-Hans"), ("zh-TW", "zh-Hant"), ("es-US", "es-419"), ("pt", "pt-BR"), ("iw", "he")):
            self.assertEqual(langs.resolve(code), want, code)

    def test_a_percent_sign_in_prose_is_not_a_placeholder(self):
        self.assertEqual(langcheck.placeholders("50% sales and 100% done"), [])

    def test_plural_forms_are_compared_as_a_set(self):
        base = {"d": {"one": "{n} item", "other": "{n} items"}}
        self.assertEqual(langcheck.compare(base, {"d": {"few": "{n} a", "other": "{n} b"}})["placeholders"], [])
        self.assertTrue(langcheck.compare(base, {"d": {"one": "x"}})["shape"])


class Adapters(unittest.TestCase):
    def setUp(self):
        self.dir = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.dir, True)

    def run_tool(self, *args):
        code = langcheck.main(["--repo", str(self.dir), *args, "--report", "r.txt"])
        return code, (self.dir / "r.txt").read_text(encoding="utf-8")

    def test_json_files_with_a_section_and_a_base_file(self):
        write(self.dir / "shared.json", json.dumps({"Hi {n}": {}, "Bye": {}}))
        write(self.dir / "lang/de.json", json.dumps({"strings": {"Hi {n}": "Hallo {n}", "Bye": ""}}))
        write(self.dir / "lang/xx.json", json.dumps({"strings": {}}))
        code, report = self.run_tool("--format", "json", "--dir", "lang", "--base-file", "shared.json", "--section", "strings")
        self.assertEqual(code, 1)
        self.assertIn("de: 1 empty", report)
        self.assertNotIn("placeholders", report)
        self.assertIn("not in the list: xx", report)
        self.assertIn("missing languages", report)

    def test_json_base_keys_are_the_expected_text(self):
        write(self.dir / "shared.json", json.dumps({"Page {0} of {1}": {}, "Copy": {}}))
        write(self.dir / "lang/de.json", json.dumps({"strings": {"Page {0} of {1}": "Seite {0}", "Copy": "Kopie"}}))
        code, report = self.run_tool("--format", "json", "--dir", "lang", "--base-file", "shared.json", "--section", "strings")
        self.assertIn("de: 1 placeholders", report)

    def test_json_plural_translation_of_a_key_may_add_the_count(self):
        base = {"Page removed": langcheck.KeyText("Page removed")}
        ok = {"Page removed": {"one": "{0} page removed", "other": "{0} pages removed"}}
        self.assertEqual(langcheck.compare(base, ok), {"missing": [], "extra": [], "empty": [], "placeholders": [], "shape": []})

    def test_android_folders_map_to_the_list(self):
        write(self.dir / "res/values/strings.xml", '<resources><string name="a">Hi %1$s</string><string name="t" translatable="false">x</string>'
                                                    '<plurals name="p"><item quantity="one">%d</item><item quantity="other">%d</item></plurals></resources>')
        write(self.dir / "res/values-b+pt+BR/strings.xml", '<resources><string name="a">Oi %1$s</string><plurals name="p"><item quantity="other">%d</item></plurals></resources>')
        write(self.dir / "res/values-iw/strings.xml", '<resources><string name="a">שלום</string></resources>')
        code, report = self.run_tool("--format", "android", "--dir", "res", "--wave", "0")
        self.assertEqual(code, 1)
        self.assertIn("pt-BR: ok", report)
        self.assertIn("iw: 1 missing, 1 placeholders", report)
        self.assertNotIn("missing languages", report)

    def test_xcstrings_reads_plurals_and_skips_untranslatable(self):
        catalog = {"sourceLanguage": "en", "strings": {
            "Hello %@": {"localizations": {"tr": {"stringUnit": {"value": "Merhaba %@"}}}},
            "Skip": {"shouldTranslate": False},
            "n files": {"localizations": {"en": {"variations": {"plural": {"one": {"stringUnit": {"value": "%lld file"}}, "other": {"stringUnit": {"value": "%lld files"}}}}},
                                          "tr": {"variations": {"plural": {"other": {"stringUnit": {"value": "%lld dosya"}}}}}}},
        }}
        write(self.dir / "L.xcstrings", json.dumps(catalog))
        code, report = self.run_tool("--format", "xcstrings", "--file", "L.xcstrings", "--wave", "0")
        self.assertEqual((code, "tr: ok" in report), (0, True), report)

    def test_js_tables_with_a_base_const_and_language_in_base(self):
        write(self.dir / "i18n.js", "const en = { a: 'Hi {x}', b: 'B' };\nconst tr = { a: 'Selam {x}', b: 'B' };\n")
        write(self.dir / "lang/de.js", "{ const t = 1;\n I18n.add('de', { a: 'Hallo', c: v => v, b: 'B' }); }")
        code, report = self.run_tool("--format", "js", "--dir", "lang", "--base-file", "i18n.js", "--base-name", "en",
                                     "--lang-in-base", "tr=tr", "--wave", "0")
        self.assertEqual(code, 1)
        self.assertIn("de: 1 extra, 1 placeholders", report)
        self.assertIn("tr: ok", report)

    def test_partial_lets_missing_languages_and_keys_through(self):
        write(self.dir / "i18n.js", "const en = { a: 'A', b: 'B' };")
        write(self.dir / "lang/de.js", "LANG['de'] = { a: 'A' };")
        args = ("--format", "js", "--dir", "lang", "--base-file", "i18n.js", "--base-name", "en")
        self.assertEqual(self.run_tool(*args)[0], 1)
        self.assertEqual(self.run_tool(*args, "--partial")[0], 0)

    def test_exclude_keeps_a_helper_file_out_of_the_languages(self):
        write(self.dir / "i18n.js", "const en = { a: 'A' };")
        write(self.dir / "lang/check.ts", "const x = { z: 'q' };")
        write(self.dir / "lang/de.js", "LANG['de'] = { a: 'A' };")
        args = ("--format", "js", "--dir", "lang", "--base-file", "i18n.js", "--base-name", "en", "--wave", "0")
        self.assertIn("not in the list: check", self.run_tool(*args)[1])
        self.assertNotIn("not in the list", self.run_tool(*args, "--exclude", "check")[1])

    def test_xcstrings_files_with_the_same_name_do_not_collide(self):
        def catalog(word):
            return json.dumps({"sourceLanguage": "en", "strings": {"Hi": {"localizations": {"tr": {"stringUnit": {"value": word}}}}}})
        write(self.dir / "a/Localizable.xcstrings", catalog("Selam"))
        write(self.dir / "b/Localizable.xcstrings", catalog(" "))
        code, report = self.run_tool("--format", "xcstrings", "--file", "a/Localizable.xcstrings", "--file", "b/Localizable.xcstrings", "--wave", "0")
        self.assertIn("(2 keys)", report)
        self.assertIn("tr: 1 empty", report)

    def test_option_combinations_that_cannot_work_are_usage_errors(self):
        for args in (["--format", "js", "--dir", "lang", "--lang-in-base", "tr=tr"],
                     ["--format", "js", "--dir", "lang", "--base-file", "i18n.js"],
                     ["--format", "xcstrings"]):
            with self.assertRaises(SystemExit) as raised:
                langcheck.main(["--repo", str(self.dir), *args])
            self.assertEqual(raised.exception.code, 2, args)

    def test_skip_and_alias(self):
        write(self.dir / "i18n.js", "const en = { a: 'A' };")
        write(self.dir / "lang/pt.js", "LANG['pt'] = { a: 'A' };")
        code, report = self.run_tool("--format", "js", "--dir", "lang", "--base-file", "i18n.js", "--base-name", "en",
                                     "--alias", "pt=pt-BR", "--wave", "0")
        self.assertEqual((code, "pt: ok" in report), (0, True), report)


class List(unittest.TestCase):
    def test_the_shared_list(self):
        rows = json.loads((Path(langcheck.__file__).parent / "languages.json").read_text(encoding="utf-8"))
        self.assertEqual(len(rows), 50)
        for key in ("store", "apple", "android", "windows", "web"):
            self.assertEqual(len({r[key] for r in rows}), 50, key)

    def test_compare_list_names_the_differences(self):
        rows = json.loads((Path(langcheck.__file__).parent / "languages.json").read_text(encoding="utf-8"))
        other = [{"code": r["apple"], "store": r["store"], "ship": "ios"} for r in rows if r["apple"] != "en-GB"]
        path = Path(tempfile.mkdtemp()) / "o.json"
        path.write_text(json.dumps(other), encoding="utf-8")
        out = io.StringIO()
        langcheck.compare_list(path, out)
        self.assertIn("only in ours: en-GB", out.getvalue())
        self.assertIn("field only in theirs: ship", out.getvalue())


if __name__ == "__main__":
    unittest.main()
