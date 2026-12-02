#!/usr/bin/env python3
"""Tests for localcoder's harness. No model, no network: every check is about
the rules that keep the model inside the project."""
import importlib.machinery
import importlib.util
import os
import tempfile
import unittest
from pathlib import Path

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
TOOL = os.path.join(ROOT, "localcoder")

spec = importlib.util.spec_from_loader(
    "lc", importlib.machinery.SourceFileLoader("lc", TOOL))
lc = importlib.util.module_from_spec(spec)
spec.loader.exec_module(lc)


class TestPathSafety(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        (self.root / "src").mkdir()
        (self.root / "src" / "app.py").write_text("print('hi')\n")

    def tearDown(self):
        self.tmp.cleanup()

    def test_allows_a_file_inside(self):
        self.assertIsNotNone(lc.safe_path(self.root, "src/app.py"))

    def test_allows_a_new_file_inside(self):
        self.assertIsNotNone(lc.safe_path(self.root, "src/new.py"))

    def test_refuses_parent_escape(self):
        self.assertIsNone(lc.safe_path(self.root, "../outside.txt"))

    def test_refuses_deep_escape(self):
        self.assertIsNone(lc.safe_path(self.root, "src/../../outside.txt"))

    def test_refuses_absolute_outside(self):
        self.assertIsNone(lc.safe_path(self.root, "/etc/passwd"))

    def test_refuses_secret_names(self):
        for name in (".env", "id_rsa", "server.pem", "api.key",
                     "aws_secret.txt", "credentials.json"):
            self.assertIsNone(lc.safe_path(self.root, name),
                              f"{name} should be refused")


class TestContext(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        (self.root / "main.py").write_text("def greet():\n    return 'hi'\n")
        (self.root / "readme.md").write_text("# project\n")
        (self.root / ".env").write_text("SECRET=abc\n")
        (self.root / "node_modules").mkdir()
        (self.root / "node_modules" / "junk.js").write_text("junk\n")

    def tearDown(self):
        self.tmp.cleanup()

    def test_walk_skips_node_modules(self):
        names = [p.name for p in lc.walk(self.root)]
        self.assertNotIn("junk.js", names)

    def test_walk_skips_secrets(self):
        names = [p.name for p in lc.walk(self.root)]
        self.assertNotIn(".env", names)

    def test_context_finds_the_relevant_file(self):
        ctx, files = lc.context_for(self.root, "what does greet do in main.py")
        self.assertIn("main.py", files)
        self.assertIn("greet", ctx)

    def test_context_never_includes_a_secret(self):
        ctx, _ = lc.context_for(self.root, "SECRET .env credentials")
        self.assertNotIn("SECRET=abc", ctx)


class TestFileBlocks(unittest.TestCase):
    def test_parses_one_block(self):
        reply = "### FILE: a.py\n```python\nprint(1)\n```\n"
        self.assertEqual(lc.FILE_BLOCK.findall(reply), [("a.py", "print(1)\n")])

    def test_parses_two_blocks(self):
        reply = ("### FILE: a.py\n```\nx = 1\n```\n"
                 "### FILE: b.py\n```\ny = 2\n```\n")
        got = lc.FILE_BLOCK.findall(reply)
        self.assertEqual([g[0] for g in got], ["a.py", "b.py"])

    def test_ignores_blocks_without_a_path(self):
        reply = "```python\nprint(1)\n```\n"
        self.assertEqual(lc.FILE_BLOCK.findall(reply), [])


class TestTestDetection(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)

    def tearDown(self):
        self.tmp.cleanup()

    def test_none_in_an_empty_folder(self):
        self.assertIsNone(lc.detect_test_command(self.root))

    def test_pytest_when_tests_exist(self):
        (self.root / "tests").mkdir()
        cmd = lc.detect_test_command(self.root)
        self.assertIn("pytest", " ".join(cmd))

    def test_npm_when_package_json_has_a_test_script(self):
        (self.root / "package.json").write_text('{"scripts":{"test":"jest"}}')
        self.assertEqual(lc.detect_test_command(self.root)[0], "npm")

    def test_swift_when_package_swift(self):
        (self.root / "Package.swift").write_text("// swift-tools-version:5.9\n")
        self.assertEqual(lc.detect_test_command(self.root)[0], "swift")


class TestNoNetworkEscape(unittest.TestCase):
    """The promise is that it talks to Ollama and nothing else."""

    def test_only_ollama_is_reached(self):
        with open(TOOL) as fh:
            src = fh.read()
        self.assertIn("127.0.0.1:11434", src)
        for banned in ("api.openai.com", "api.anthropic.com",
                       "generativelanguage.googleapis.com", "https://api."):
            self.assertNotIn(banned, src, f"found {banned}")

    def test_no_telemetry(self):
        with open(TOOL) as fh:
            src = fh.read().lower()
        for banned in ("telemetry", "analytics", "sentry", "mixpanel"):
            self.assertNotIn(banned, src)


if __name__ == "__main__":
    unittest.main(verbosity=2)
