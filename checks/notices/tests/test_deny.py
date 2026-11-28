import tomllib
import unittest
from pathlib import Path

folder = Path(__file__).resolve().parent.parent


class DenyBaseline(unittest.TestCase):
    def setUp(self):
        self.deny = tomllib.loads((folder / "deny.toml").read_text(encoding="utf-8"))

    def test_only_permissive_licences_and_the_uniffi_one(self):
        allow = set(self.deny["licenses"]["allow"])
        self.assertIn("MPL-2.0", allow)
        self.assertFalse([a for a in allow if "GPL" in a])

    def test_version_comment_matches_the_version_file(self):
        version = (folder / "CARGO_DENY_VERSION").read_text(encoding="utf-8").strip()
        self.assertIn(f"({version})", (folder / "deny.toml").read_text(encoding="utf-8").splitlines()[0])

    def test_unknown_sources_are_denied(self):
        self.assertEqual(self.deny["sources"]["unknown-git"], "deny")
        self.assertEqual(self.deny["sources"]["unknown-registry"], "deny")


if __name__ == "__main__":
    unittest.main()
