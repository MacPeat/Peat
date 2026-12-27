import contextlib
import hashlib
import io
import json
from pathlib import Path
import shutil
import tempfile
import unittest
from unittest.mock import patch

import check


class CatalogTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        for directory in ("profiles", "packages"):
            shutil.copytree(check.ROOT / directory, self.root / directory)
        shutil.copyfile(check.ROOT / "catalog.json", self.root / "catalog.json")
        override = patch.object(check, "ROOT", self.root)
        override.start()
        self.addCleanup(override.stop)
        self.before = self.snapshot()
        self.contents = {}
        self.output = io.StringIO()

    def snapshot(self):
        return {p.relative_to(self.root): p.read_bytes() for p in self.root.rglob("*.json")}

    def release(self, key, tag, assets):
        repo = check.FEEDS[key][0]
        result = {"tag_name": tag, "prerelease": False, "draft": False, "assets": []}
        for name, paths in assets.items():
            url = f"https://github.com/{repo}/releases/download/{tag}/{name}"
            digest = hashlib.sha256(url.encode()).hexdigest()
            result["assets"].append(dict(name=name, digest="sha256:" + digest,
                                         browser_download_url=url, state="uploaded", size=2026))
            self.contents[url] = set(paths)
        return result

    def apply(self, key, release):
        candidate = check.discover(key, [release])
        self.assertIsNotNone(candidate)
        with patch.object(check, "inspect", side_effect=lambda r: self.contents[r["url"]]), \
                contextlib.redirect_stdout(self.output):
            check.prepare(key, *candidate)
        self.assertIsNone(check.discover(key, [release]))
        catalog = check.read("catalog.json")
        original = json.loads(self.before[Path("catalog.json")])
        self.assertEqual(catalog["defaultProfile"], original["defaultProfile"])
        self.assertEqual(catalog["engineFamilies"], original["engineFamilies"])
        for path, data in self.before.items():
            if path.parts[0] == "profiles":
                self.assertEqual((self.root / path).read_bytes(), data)
            if path.parts[0] == "packages":
                for id, value in json.loads(data).items():
                    self.assertEqual(check.read(path)[id], value)
        return catalog

    def dxmt(self):
        paths = ["renderers/dxmt/wine/" + p for p in [
            "i386-windows/d3d11.dll", "x86_64-windows/d3d11.dll", "x86_64-unix/winemetal.so"]]
        return self.release("dxmt", "dxmt-99.0-r1", {
            "peat-dxmt-99.0-r1.tar.xz": paths, "peat-dxmt-99.0-r1-sources.tar": [], "SHA256SUMS": []})

    def test_dxmt_compatible_with_both_wines_without_replacing_default(self):
        index = self.apply("dxmt", self.dxmt())
        entry = index["rendererPackages"]["dxmt-99.0-peat-r1"]
        self.assertFalse(entry["standard"])
        self.assertEqual(len(entry["wine"]), 2)
        old = json.loads(self.before[Path("catalog.json")])["rendererPackages"]
        self.assertTrue(all(index["rendererPackages"][k] == v for k, v in old.items()))
        package = check.read("packages/dxmt.json")[entry["packages"]["dxmt"]]
        self.assertEqual(package["extract"], {"subpath": "renderers/dxmt", "into": "renderers/dxmt"})

    def test_dxvk_both_overlays_require_one_download(self):
        paths = [f"renderers/{role}/wine/{arch}-windows/{dll}.dll"
                 for role, dll in [("d9vk", "d3d9"), ("dxvk", "d3d11")] for arch in ["x86_64", "i386"]]
        release = self.release("dxvk", "dxvk-99.0.1-async-r2", {
            "peat-dxvk-99.0.1-async-r2.tar.xz": paths,
            "peat-dxvk-99.0.1-async-r2-sources.tar": [], "SHA256SUMS": []})
        index = self.apply("dxvk", release)
        entry = index["rendererPackages"]["dxvk-99.0.1-peat-r2"]
        self.assertEqual(entry["packages"]["dxvk"], entry["packages"]["d9vk"])
        self.assertIn("d9vk-modern", entry["recipePackages"])

    def test_metalvulkan_complete_set_and_missing_asset_rollback(self):
        names = ["metalvulkan-wine-v99.0", "dxvk-v99.0-i386", "dxvk-v99.0-x86_64",
                 "vkd3d-proton-v99.0-x86_64", "moltenvk-v99.0-universal"]
        release = self.release("metalvulkan", "v99.0", {k + ".tar.zst": [k + "/test"] for k in names})
        last = release["assets"].pop()
        with self.assertRaises(ValueError):
            self.apply("metalvulkan", release)
        self.assertEqual(self.snapshot(), self.before)
        release["assets"].append(last)
        entry = self.apply("metalvulkan", release)["rendererPackages"]["metalvulkan-99.0"]
        self.assertEqual(len(entry["packages"]), 5)
        self.assertEqual(entry["renderer"], "vkd3d")

    def test_upstream_renderer_releases(self):
        for key, tag, name, subpath in [
            ("mullion", "v99.0", "mullion-v99.0", "v99.0"),
            ("winemetalgl", "winemetalgl-99.0", "winemetalgl-99.0-x86_64", "winemetalgl-99.0-x86_64")
        ]:
            release = self.release(key, tag, {name + ".tar.gz": [subpath + "/test"]})
            entry = self.apply(key, release)["rendererPackages"][key + "-99.0"]
            self.assertFalse(entry["standard"])

    def test_d3dmetal_only_stages_the_new_archive(self):
        release = self.release("d3dmetal", "d3dmetal-99.0b1", {
            "gptk-99.0b1-redist.tar.xz": ["redist/lib/D3DMetal.framework"], "License.rtf": []})
        release["prerelease"] = True
        self.apply("d3dmetal", release)
        self.assertEqual((self.root / "catalog.json").read_bytes(), self.before[Path("catalog.json")])
        self.assertIn("shim", self.output.getvalue())

    def test_reject_relabeled_files_partial_builds_or_missing_checksums(self):
        for prop, value in (("digest", None), ("size", 0), ("state", "open"),
                            ("browser_download_url", "https://example.org/file")):
            release = self.dxmt()
            release["assets"][0][prop] = value
            with self.assertRaises(ValueError):
                self.apply("dxmt", release)
        release = self.dxmt()
        self.contents[release["assets"][0]["browser_download_url"]].remove(
            "renderers/dxmt/wine/x86_64-unix/winemetal.so")
        with self.assertRaises(ValueError):
            self.apply("dxmt", release)
        self.assertEqual(self.snapshot(), self.before)

    def test_no_previews_older_releases_or_moved_assets(self):
        stable = self.dxmt()
        for attr in ("draft", "prerelease"):
            self.assertIsNone(check.discover("dxmt", [{**stable, attr: True}]))
        dev = {**stable, "tag_name": "dxmt-99.0-r1-dev-0000abcdef11"}
        self.assertIsNone(check.discover("dxmt", [dev]))
        self.apply("dxmt", stable)
        self.assertIsNone(check.discover("dxmt", [{**stable, "tag_name": "dxmt-2.0-r9"}]))
        stable["assets"][0]["digest"] = "sha256:" + "b" * 64
        with self.assertRaises(ValueError):
            check.discover("dxmt", [stable])

    def test_download_size_and_digest(self):
        file = self.root / "archive"
        file.write_bytes(b"ok")
        record = {"size": 2, "sha256": hashlib.sha256(b"ok").hexdigest()}
        check.verify(file, record)
        for sample in (b"no", b"truncated"):
            file.write_bytes(sample)
            with self.assertRaises(ValueError):
                check.verify(file, record)

    def test_signed_metalsharp_requires_both_architectures(self):
        release = self.release("metalsharp", "v99.0", {
            "MetalSharp-Wine-99.0-arm64.zip": ["MetalSharp-Wine.app/Contents/MacOS/wine"],
            "MetalSharp-Wine-99.0-x86_64.zip": ["MetalSharp-Wine-x86_64.app/Contents/MacOS/wine"]})
        other = release["assets"].pop()
        with self.assertRaises(ValueError):
            self.apply("metalsharp", release)
        self.assertEqual(self.snapshot(), self.before)
        release["assets"].append(other)
        self.apply("metalsharp", release)
        for arch in ("arm64", "x64"):
            profile = check.read(f"profiles/{arch}-metalsharp99.0-r1.json")
            self.assertEqual(profile["runtimeFamily"], "metalSharp")
            translator = "FEX" if arch == "arm64" else "Rosetta"
            self.assertEqual(profile["displayName"], f"MetalSharp Wine + {translator} · Wine 99.0")

    def test_peats_shared_runtime_stages_two_profiles(self):
        release = self.release("runtime", "shared-runtime-x86_64-v99", {
            "peat-runtime-x86_64-v99.tar.xz": ["frameworks/test"],
            "peat-runtime-x86_64-v99-sources.tar": [], "SHA256SUMS": []})
        self.apply("runtime", release)
        new = [check.read(p) for p in set(self.snapshot()) - set(self.before)]
        self.assertEqual(len(new), 2)
        self.assertEqual(len({p["packages"]["runtime"] for p in new}), 1)

    def test_wine_profile_preserves_standard_renderers_for_current_profiles(self):
        tag = "engine-wine-11.0-20990101T115530Z"
        release = self.release("crossover", tag, {tag + ".tar.gz": ["engine/bin/wine"]})
        meta = {"wine": {"url": "https://media.codeweavers.com/pub/crossover/source/crossover-sources-99.0.0.tar.gz"}}
        with patch.object(check, "metadata", return_value=meta):
            index = self.apply("crossover", release)
        profile = check.read("profiles/x64-crossover99.0-r1.json")
        self.assertEqual(profile["displayName"], "CrossOver Wine + Rosetta · CrossOver 99.0 · Wine 11.0")
        key = profile["packages"]["wine"]
        self.assertEqual(sorted(entry["renderer"] for entry in index["rendererPackages"].values()
                                if entry["standard"] and key in entry["wine"]), ["d3dmetal", "dxmt", "dxvk"])

    def test_sikarugir_requires_paired_patches_and_exact_engine(self):
        rev = "10.0_90-r1"
        release = self.release("sikarugir", "sikarugir-" + rev, {
            "winemac-focus-" + rev + ".tar.xz": ["winemac.so"],
            "wine10-msync-" + rev + ".tar.xz": ["wineserver", "ntdll.so"]})
        name = "WS12WineSikarugir10.0_90.tar.xz"
        url = "https://github.com/Sikarugir-App/Engines/releases/download/v1.0/" + name
        engine = {"tag_name": "v1.0", "assets": [dict(name=name, digest="sha256:" + "a" * 64, state="uploaded",
                                                        browser_download_url=url, size=2026)]}
        self.contents[url] = {"wswine.bundle/bin/wine"}
        pins = dict(version="10.0_90", url=url, sha256="b" * 64)
        with patch.object(check, "metadata", return_value=pins), patch.object(check, "github", return_value=engine):
            with self.assertRaises(ValueError):
                self.apply("sikarugir", release)
            pins["sha256"] = "a" * 64
            self.apply("sikarugir", release)
        profile = check.read("profiles/x64-sikarugir10.0_90-r1.json")
        self.assertEqual(profile["displayName"], "Sikarugir Wine + Rosetta · Wine 10.0_90")
        refs = profile["packages"]
        self.assertEqual(refs["wineserver"], refs["ntdll-unix"])

    def test_native_preview_does_not_inherit_test_results(self):
        tag = "engine-arm64-wine-99.0-20990101T115530Z-preview"
        release = self.release("wine-arm64", tag, {tag + ".tar.gz": ["engine/bin/wine", "frameworks/test"]})
        self.apply("wine-arm64", release)
        new = check.read("profiles/arm64-wine99.0-r1.json")
        self.assertEqual(new["displayName"], "WineHQ Wine + FEX · Wine 99.0")
        self.assertNotIn("verified", new)
        self.assertEqual(new["channel"], "preview")
        self.assertEqual(new["packages"]["wine"], new["packages"]["frameworks"])

    def test_published_helpers_and_arm_renderers(self):
        for key, tag, extension, paths in (
            ("x87sidecar", "x87sidecar-abcdef1-20990101T115530Z", ".tar.xz", ["x87sidecar/x87sidecar"]),
            ("renderers-arm64", "renderers-arm64-20990101T115530Z-manual", ".tar.gz", ["renderers/dxvk", "renderers/vkd3d"]),
            ("moltenvk-arm64", "moltenvk-arm64-9.9.9-20990101T115530Z-manual", ".tar.gz", ["lib/libMoltenVK.dylib"]),
        ):
            before = self.snapshot()
            self.apply(key, self.release(key, tag, {tag + extension: paths}))
            if key.endswith("-arm64"):
                new, = [check.read(p) for p in set(self.snapshot()) - set(before) if p.parts[0] == "profiles"]
                self.assertEqual(new["channel"], "preview")
                self.assertTrue(new["displayName"].startswith("WineHQ Wine + FEX · "))
                self.assertNotRegex(new["displayName"], r"\br\d+\b")

    def test_schedule_handles_partial_outages(self):
        def offline(repo):
            if repo == "dttdrv/mullion":
                raise OSError("offline")
            return [self.dxmt()] if repo == check.RUNTIMES else []
        with patch.object(check, "releases", side_effect=offline), \
                patch.dict(check.os.environ, {"GITHUB_ACTIONS": "true", "RUNNER_TEMP": str(self.root),
                                              "GITHUB_STEP_SUMMARY": str(self.root / "summary")}), \
                patch("sys.stdout", new=self.output), patch("sys.stderr", new=io.StringIO()):
            check.scan()
        self.assertEqual(json.loads(self.output.getvalue()), [{"component": "dxmt", "revision": "99.0-r1"}])
        self.assertTrue((self.root / "check-failed").is_file())


if __name__ == "__main__":
    unittest.main()
