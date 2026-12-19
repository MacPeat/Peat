#!/usr/bin/env python3
"""Build Peat's data from pinned JSON, without running code from either data repository."""

import argparse
import io
import json
from pathlib import Path
import re
import subprocess
import sys
import tarfile
import tempfile
from urllib.parse import urlsplit


ROOT = Path(__file__).resolve().parents[1]
BUILD = ROOT / ".build"
GROUPS = {"games": "game", "launchers": "launcher", "tweaks": "tweak"}


def source(repo, revision, paths, local):
    """Use a sibling Git object store or fetch the exact commit into a private bare cache."""
    sibling = ROOT.parent / repo
    if local:
        files = {}
        for path in paths:
            entry = sibling / path
            for file in entry.rglob("*.json") if entry.is_dir() else [entry]:
                files[file.relative_to(sibling).as_posix()] = json.loads(file.read_bytes())
        return files

    if not re.fullmatch(r"[a-f0-9]{40}", revision):
        raise ValueError(f"{repo}: expected a full commit ID")
    cache = BUILD / "sources" / (repo + ".git")
    for directory in (sibling, cache):
        if directory.is_dir() and subprocess.run(
            ["git", "-C", str(directory), "cat-file", "-e", revision + "^{commit}"],
            stderr=subprocess.DEVNULL,
        ).returncode == 0:
            break
    else:
        directory = cache
        subprocess.run(["git", "init", "--quiet", "--bare", str(cache)], check=True)
        subprocess.run(["git", "-C", str(cache), "fetch", "--quiet", "--no-tags", "--depth=1",
                        f"https://github.com/MacPeat/{repo}.git", revision], check=True)

    # Read JSON blobs in memory. Never check out a branch or reset a contributor's working tree.
    archive = subprocess.check_output(["git", "-C", str(directory), "archive", "--format=tar",
                                       revision, "--", *paths])
    with tarfile.open(fileobj=io.BytesIO(archive)) as entries:
        return {member.name: json.load(entries.extractfile(member)) for member in entries
                if member.isfile() and member.name.endswith(".json")}


def profiles(catalog):
    meta = catalog["catalog.json"]
    if meta["formatVersion"] != 1:
        raise ValueError("unsupported Peat catalog format")
    result = {}
    for path, profile in catalog.items():
        if not path.startswith("profiles/"):
            continue
        name = profile["id"]
        if path != f"profiles/{name}.json" or not re.fullmatch(r"[a-zA-Z0-9][a-zA-Z0-9._-]*", name):
            raise ValueError(f"invalid profile name in {path}")
        if "components" in profile or "$schema" in profile:
            raise ValueError(f"{name}: inline component definitions are not supported")
        manifest = {"$schema": meta["manifestSchema"], **profile}
        manifest["components"] = {slot: catalog[f"packages/{slot}.json"][key]
                                  for slot, key in manifest.pop("packages").items()}
        result[name] = manifest
    if meta["defaultProfile"] not in result:
        raise ValueError("missing default profile")
    return result


def write_json(path, value):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(value, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")


def check_snapshot(engines, default, refresh):
    # Source builds and offline engine tests use these same versioned v0 manifests.
    spike = ROOT / "spike"
    stale = {p.stem for p in (spike / "engines").glob("*.json")} - (set(engines) - {default})
    if stale:
        raise ValueError(f"review obsolete engine snapshots in spike/engines: {sorted(stale)}")
    for name, manifest in engines.items():
        path = spike / ("engine-manifest.json" if name == default else f"engines/{name}.json")
        if not path.exists() or json.loads(path.read_bytes()) != manifest:
            if not refresh:
                raise ValueError(f"{path.name} differs from peat-catalog. Check the pins or run with --refresh-profiles.")
            write_json(path, manifest)


def resolve(recipe, engines, installers):
    # lastVerified and community reports are evidence, not installation requirements.
    for route in [recipe, recipe.get("previewRoute") or {}]:
        engine = route.get("engine")
        if engine is not None and engine not in engines:
            raise ValueError(f"{recipe['id']}: unknown profile {engine}")
        for step in route.get("steps", []):
            if step["type"] != "installer":
                continue
            key = step.pop("package", None)
            if "url" in step or "sha256" in step or key not in installers:
                raise ValueError(f"{recipe['id']}: installer must reference a catalog package")
            package = installers[key]
            url = urlsplit(package["url"])
            if url.scheme != "https" or not url.hostname or url.username is not None:
                raise ValueError(f"{key}: expected an HTTPS installer")
            digest = package["sha256"]
            if (digest is None) != (package.get("rolling") is True):
                raise ValueError(f"{key}: only rolling installers must have a null checksum")
            if digest is not None and not re.fullmatch(r"[a-f0-9]{64}", digest):
                raise ValueError(f"{key}: invalid installer checksum")
            step.update(url=package["url"], sha256=digest)


def prepare(local=False, refresh=False):
    pins = json.loads((ROOT / "DataSources.json").read_bytes())
    BUILD.mkdir(exist_ok=True)
    catalog = source("peat-catalog", pins["peat-catalog"], ["catalog.json", "packages", "profiles"], local)
    compat = source("peat-compatibility", pins["peat-compatibility"], ["db/games", "recipes"], local)
    engines = profiles(catalog)
    recipes, games = set(), set()
    with tempfile.TemporaryDirectory(dir=BUILD) as scratch:
        stage = Path(scratch) / "data"
        for path, item in compat.items():
            parent, group, filename = path.split("/")
            if not filename.endswith(".json") or filename.startswith("."):
                raise ValueError(f"invalid data path {path}")
            # Recipe groups share one resource folder on usually case-insensitive Macs.
            resource = filename.casefold()
            if parent == "recipes" and group in GROUPS:
                if (item["kind"] != GROUPS[group] or filename != item["id"] + ".json"
                        or resource in recipes or resource == "engine-manifest.json"):
                    raise ValueError(f"invalid or duplicate recipe {path}")
                resolve(item, engines, catalog["packages/installers.json"])
                recipes.add(resource)
            elif (parent, group) == ("db", "games"):
                if resource in games:
                    raise ValueError(f"duplicate game {path}")
                games.add(resource)
            else:
                raise ValueError(f"unexpected data path {path}")
            write_json(stage / path, item)
        if not games or not all((stage / "recipes" / group).is_dir() for group in GROUPS):
            raise ValueError("incomplete compatibility data")
        check_snapshot(engines, catalog["catalog.json"]["defaultProfile"], refresh)
        target = BUILD / "peat-data"
        if target.exists():
            target.rename(Path(scratch) / "previous")
        stage.rename(target)
    print(f"Peat data ({'local' if local else 'pinned'}): {len(engines)} profiles, "
          f"{len(recipes)} recipes and {len(games)} games.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--local", action="store_true", help="use edits in both adjacent data checkouts")
    parser.add_argument("--refresh-profiles", action="store_true", help="write changed v0 snapshots to spike/")
    options = parser.parse_args()
    try:
        prepare(options.local, options.refresh_profiles)
    except (OSError, ValueError, KeyError, TypeError, AttributeError, subprocess.CalledProcessError) as error:
        sys.exit(f"Could not prepare Peat data: {error}")
