import sys
import tomllib
import unittest
from pathlib import Path

folder = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(folder))
import merge_deny


class DenyBaseline(unittest.TestCase):
    def setUp(self):
        self.text = (folder / "deny.toml").read_text(encoding="utf-8")
        self.deny = tomllib.loads(self.text)

    def test_only_permissive_licences(self):
        allow = set(self.deny["licenses"]["allow"])
        self.assertNotIn("MPL-2.0", allow)
        self.assertFalse([a for a in allow if "GPL" in a])

    def test_mpl_is_allowed_for_uniffi_crates_only(self):
        for e in self.deny["licenses"]["exceptions"]:
            if "MPL-2.0" in e["allow"]:
                self.assertTrue(e["crate"].startswith("uniffi"), e["crate"])

    def test_version_comment_matches_the_version_file(self):
        version = (folder / "CARGO_DENY_VERSION").read_text(encoding="utf-8").strip()
        self.assertIn(f"({version})", self.text.splitlines()[0])

    def test_unknown_sources_are_denied(self):
        self.assertEqual(self.deny["sources"]["unknown-git"], "deny")
        self.assertEqual(self.deny["sources"]["unknown-registry"], "deny")

    def test_an_app_can_allow_its_own_git_source(self):
        merged = tomllib.loads(merge_deny.merge(self.text, ["https://github.com/aytutuna/LazyKit"]))
        self.assertEqual(merged["sources"]["allow-git"], ["https://github.com/aytutuna/LazyKit"])
        self.assertEqual(merged["sources"]["unknown-git"], "deny")
        self.assertEqual(merge_deny.merge(self.text, []), self.text)


if __name__ == "__main__":
    unittest.main()
