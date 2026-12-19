"""Regression tests for the Peat data boundary. No network access required."""

import importlib.util
import json
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch


spec = importlib.util.spec_from_file_location("prepare_data", Path(__file__).with_name("prepare-data.py"))
data = importlib.util.module_from_spec(spec)
spec.loader.exec_module(data)


class DataTests(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name)
        self.source = {"url": "https://example.org/setup.exe", "sha256": "a" * 64}
        self.recipe = {"id": "test", "engine": "wine", "steps": [{"type": "installer", "package": "setup"}]}
        self.catalog = {
            "catalog.json": {"defaultProfile": "wine", "formatVersion": 1, "manifestSchema": "v0"},
            "packages/wine.json": {"v1": {"kind": "engine", **self.source}},
            "profiles/wine.json": {"id": "wine", "packages": {"wine": "v1"}},
        }

    def test_expands_catalog_without_losing_recipe_arguments_or_history(self):
        self.recipe["steps"][0]["arguments"] = ["/S"]
        self.recipe["lastVerified"] = {"engine": "custom"}
        data.resolve(self.recipe, data.profiles(self.catalog), {"setup": self.source})
        self.assertEqual(self.recipe["steps"], [{"type": "installer", "arguments": ["/S"], **self.source}])
        self.assertEqual(self.recipe["lastVerified"]["engine"], "custom")

    def test_rejects_missing_preview_profile_and_missing_components(self):
        self.recipe["previewRoute"] = {"engine": "missing", "steps": []}
        with self.assertRaisesRegex(ValueError, "unknown profile"):
            data.resolve(self.recipe, data.profiles(self.catalog), {"setup": self.source})
        del self.catalog["packages/wine.json"]
        with self.assertRaises(KeyError):
            data.profiles(self.catalog)

    def test_installer_cannot_override_the_source(self):
        for key in ("url", "sha256"):
            recipe = {"id": "test", "steps": [{"type": "installer", "package": "setup", key: None}]}
            with self.assertRaisesRegex(ValueError, "catalog package"):
                data.resolve(recipe, {}, {"setup": self.source})

    def test_source_pins(self):
        for bad in ({"sha256": None}, {"sha256": "short"}, {"rolling": True}, {"url": "file:///tmp/installer"}):
            with self.assertRaises(ValueError):
                data.resolve(json.loads(json.dumps(self.recipe)), {"wine"}, {"setup": {**self.source, **bad}})
        rolling = dict(self.source, sha256=None, rolling=True)
        data.resolve(self.recipe, {"wine"}, {"setup": rolling})
        self.assertIsNone(self.recipe["steps"][0]["sha256"])

    def test_colliding_bundle_names_leave_previous_data_intact(self):
        build = self.root / ".build"
        previous = build / "peat-data/recipes/games/test.json"
        data.write_json(previous, {"previous": True})
        data.write_json(self.root / "DataSources.json", {"peat-catalog": "local", "peat-compatibility": "local"})
        self.catalog["packages/installers.json"] = {}
        compat = {
            "recipes/games/test.json": {"kind": "game", "id": "test"},
            "recipes/launchers/Test.json": {"kind": "launcher", "id": "Test"},
        }
        with patch.object(data, "ROOT", self.root), patch.object(data, "BUILD", build), \
                patch.object(data, "source", side_effect=[self.catalog, compat]):
            with self.assertRaisesRegex(ValueError, "duplicate recipe"):
                data.prepare(local=True)
        self.assertEqual(json.loads(previous.read_bytes()), {"previous": True})

    def test_default_snapshot_can_only_be_refreshed_explicitly(self):
        engines = data.profiles(self.catalog)
        with patch.object(data, "ROOT", self.root):
            with self.assertRaisesRegex(ValueError, "differs"):
                data.check_snapshot(engines, "wine", False)
            data.check_snapshot(engines, "wine", True)
            data.check_snapshot(engines, "wine", False)
            self.assertEqual(json.loads((self.root / "spike/engine-manifest.json").read_text()), engines["wine"])

    def test_pins_ignore_worktree_edits_and_never_reset_them(self):
        repo = self.root / "peat-catalog"
        repo.mkdir()

        def git(*args):
            return subprocess.check_output(["git", "-C", str(repo), *args], text=True).strip()

        git("init", "--quiet")
        file = repo / "catalog.json"
        file.write_text('{"value":"pinned"}')
        git("add", "catalog.json")
        git("-c", "user.name=Test", "-c", "user.email=test@example.org",
            "commit", "--quiet", "--no-gpg-sign", "-m", "Fixture")
        revision = git("rev-parse", "HEAD")
        file.write_text('{"value":"edited"}')
        with patch.object(data, "ROOT", self.root / "Peat"):
            with self.assertRaises(ValueError):
                data.source("peat-catalog", "main", ["catalog.json"], False)
            pinned = data.source("peat-catalog", revision, ["catalog.json"], False)
            local = data.source("peat-catalog", revision, ["catalog.json"], True)
        self.assertEqual(pinned["catalog.json"]["value"], "pinned")
        self.assertEqual(local["catalog.json"]["value"], "edited")
