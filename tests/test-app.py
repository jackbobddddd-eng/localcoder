#!/usr/bin/env python3
"""Checks on the Mac app bundle. Builds nothing: it inspects what make-app.sh
produced and what the Swift source promises."""
import os
import plistlib
import subprocess
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
APP = os.path.join(ROOT, "build", "LocalCoder.app")
SRC = os.path.join(ROOT, "app", "main.swift")


class TestBundle(unittest.TestCase):
    def test_app_exists(self):
        self.assertTrue(os.path.isdir(APP), "run ./make-app.sh first")

    def test_info_plist_parses(self):
        with open(os.path.join(APP, "Contents", "Info.plist"), "rb") as fh:
            data = plistlib.load(fh)
        self.assertEqual(data["CFBundleExecutable"], "LocalCoder")
        self.assertEqual(data["CFBundlePackageType"], "APPL")
        self.assertIn("CFBundleIdentifier", data)

    def test_executable_is_executable(self):
        exe = os.path.join(APP, "Contents", "MacOS", "LocalCoder")
        self.assertTrue(os.access(exe, os.X_OK))

    def test_icon_present(self):
        self.assertTrue(os.path.exists(
            os.path.join(APP, "Contents", "Resources", "LocalCoder.icns")))

    def test_dmg_exists(self):
        self.assertTrue(os.path.exists(
            os.path.join(ROOT, "build", "LocalCoder.dmg")))

    def test_code_signature_valid(self):
        r = subprocess.run(["codesign", "--verify", "--deep", APP],
                           capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, r.stderr)


class TestSourcePromises(unittest.TestCase):
    """The app must be usable by someone who has never opened Terminal."""

    def setUp(self):
        with open(SRC) as fh:
            self.src = fh.read()

    def test_talks_only_to_local_ollama(self):
        self.assertIn("127.0.0.1:11434", self.src)
        for banned in ("api.openai.com", "api.anthropic.com", "https://api."):
            self.assertNotIn(banned, self.src)

    def test_picks_a_model_that_fits_the_machine(self):
        self.assertIn("ram < 12", self.src)
        self.assertIn("qwen2.5-coder:1.5b", self.src)
        self.assertIn("qwen2.5-coder:14b", self.src)

    def test_refuses_to_write_outside_the_chosen_folder(self):
        self.assertIn("hasPrefix(", self.src)
        self.assertIn("outside the folder", self.src)

    def test_has_a_folder_picker_not_a_path_field(self):
        self.assertIn("NSOpenPanel", self.src)
        self.assertIn("canChooseDirectories = true", self.src)

    def test_asks_before_saving_files(self):
        self.assertIn("NSAlert", self.src)
        self.assertIn("file(s)?", self.src)

    def test_skips_credential_files(self):
        self.assertIn("id_rsa", self.src)
        self.assertIn(".env", self.src)

    def test_no_terminal_required(self):
        # nothing in the UI should ask the user to type a command
        for bad in ("run this command", "type the following", "open a terminal"):
            self.assertNotIn(bad.lower(), self.src.lower())


if __name__ == "__main__":
    unittest.main(verbosity=2)
