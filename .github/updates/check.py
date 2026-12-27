#!/usr/bin/env python3
"""Propose catalog additions from published releases, preserving live selections."""
import copy
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import zipfile

ROOT = Path(__file__).resolve().parents[2] / "Packages/PeatCatalog"
RUNTIMES = "MacPeat/peat-runtimes"
NAMES = {
    "dxmt": "DXMT", "dxvk": "DXVK", "runtime": "shared Wine runtime",
    "crossover": "CrossOver Wine", "sikarugir": "Sikarugir", "wine-arm64": "native Wine",
    "renderers-arm64": "native DXVK and VKD3D-Proton", "moltenvk-arm64": "native MoltenVK",
    "x87sidecar": "x87sidecar", "metalsharp": "MetalSharp Wine", "mullion": "Mullion",
    "metalvulkan": "MetalVulkan", "winemetalgl": "WineMetalGL", "d3dmetal": "D3DMetal",
}
# Specific feeds and tag formats prevent previews, source bundles, unrelated
# products and GitHub Actions artifacts from becoming catalog downloads.
VERSION = r"\d+\.\d+(?:\.\d+)?"
STAMP = r"\d{8}T\d{6}Z(?:-[a-zA-Z0-9._-]+)?"
FEEDS = {
    # GitHub publisher, allowed tag, package used to locate previously added versions
    "dxmt": (RUNTIMES, rf"dxmt-({VERSION}-r[1-9]\d*)", "dxmt"),
    "dxvk": (RUNTIMES, rf"dxvk-({VERSION}-async-r[1-9]\d*)", "dxvk"),
    "runtime": (RUNTIMES, r"shared-runtime-x86_64-v([1-9]\d*)", "runtime"),
    "crossover": (RUNTIMES, rf"engine-wine-({VERSION}-{STAMP})", "wine"),
    "sikarugir": (RUNTIMES, r"sikarugir-(10\.0_\d+-r[1-9]\d*)", "winemac"),
    "wine-arm64": (RUNTIMES, rf"engine-arm64-wine-({VERSION}-{STAMP})", "wine"),
    "renderers-arm64": (RUNTIMES, rf"renderers-arm64-({STAMP})", "renderers"),
    "moltenvk-arm64": (RUNTIMES, rf"moltenvk-arm64-({VERSION}-{STAMP})", "moltenvk"),
    "x87sidecar": (RUNTIMES, rf"x87sidecar-([0-9a-f]{{7,40}}-{STAMP})", "x87sidecar"),
    "metalsharp": ("metalsharp/MetalSharp-Wine", rf"v({VERSION})", "wine"),
    "mullion": ("dttdrv/mullion", rf"v({VERSION})", "mullion"),
    "metalvulkan": ("metalsharp/MetalVulkan", rf"v({VERSION})", "metalvulkan-wine"),
    "winemetalgl": ("metalsharp/WineMetalGL", rf"winemetalgl-({VERSION})", "winemetalgl"),
    "d3dmetal": ("SELCORE/silver-palace-launcher", rf"d3dmetal-({VERSION}(?:b\d+)?)", "d3dmetal"),
}


def read(path):
    return json.loads((ROOT / path).read_text())


def github(repo, endpoint):
    return json.loads(subprocess.check_output(["gh", "api", f"repos/{repo}/{endpoint}"]))


def releases(repo):
    pages = subprocess.check_output(["gh", "api", "--paginate", "--slurp", f"repos/{repo}/releases?per_page=100"])
    return [release for page in json.loads(pages) for release in page]


def order(component, value):
    if component == "d3dmetal":
        number, _, beta = value.partition("b")
        return tuple(map(int, number.split("."))) + (0 if beta else 1, int(beta or 0))
    date = re.search(r"\d{8}T\d{6}Z", value)
    if date:
        return (date[0],)
    return tuple(map(int, re.findall(r"\d+", value)))


def discover(component, items):
    repo, pattern, role = FEEDS[component]
    matches = {}
    for item in items:
        tag = item["tag_name"]
        m = re.fullmatch(pattern, tag)
        # SELCORE deliberately marks its dedicated GPTK redist tags as prereleases.
        if not m or item["draft"] or (item["prerelease"] and component != "d3dmetal"):
            continue
        matches[m[1]] = item
    if not matches:
        return None
    latest = max(matches, key=lambda x: order(component, x))
    item = matches[latest]
    prefix = f"https://github.com/{repo}/releases/download/"
    seen = []
    for record in read(f"packages/{role}.json").values():
        url = record["url"]
        if not url.startswith(prefix):
            continue
        tag, _, filename = url[len(prefix):].partition("/")
        old = re.fullmatch(pattern, tag)
        if old:
            seen.append(order(component, old[1]))
        if tag == item["tag_name"] and record["sha256"] != asset(repo, item, filename)["sha256"]:
            raise ValueError(f"{repo} replaced a catalog asset. Review {filename} manually.")
    if seen and max(seen) >= order(component, latest):
        return None
    return latest, item


def asset(repo, release, name):
    hits = [a for a in release["assets"] if a["name"] == name]
    if len(hits) != 1:
        raise ValueError(f"Expected one published {name}")
    a = hits[0]
    url = f"https://github.com/{repo}/releases/download/{release['tag_name']}/{name}"
    if a["browser_download_url"] != url or a["state"] != "uploaded":
        raise ValueError(f"Unexpected asset for {name}")
    if not re.fullmatch(r"sha256:[0-9a-f]{64}", a.get("digest") or "") or not 0 < a["size"] <= 2**31:
        raise ValueError(f"Missing digest or invalid size for {name}")
    return {"url": url, "sha256": a["digest"][7:], "size": a["size"]}


def verify(file, record):
    if file.stat().st_size != record["size"]:
        raise ValueError(f"Size mismatch for {file.name}")
    digest = hashlib.sha256()
    with file.open("rb") as src:
        for chunk in iter(lambda: src.read(1048576), b""):
            digest.update(chunk)
    if digest.hexdigest() != record["sha256"]:
        raise ValueError(f"Checksum mismatch for {file.name}")


def inspect(record):
    """Check bytes and list archive paths without installing or running code."""
    name = record["url"].split("/")[-1]
    with tempfile.TemporaryDirectory() as work:
        file = Path(work) / name
        subprocess.run(["curl", "-q", "-fsSL", "--retry", "3", "--max-time", "600",
                        "--proto", "=https", "--proto-redir", "=https", "--max-filesize",
                        str(record["size"]), "-o", str(file), record["url"]], check=True)
        verify(file, record)
        if name.endswith(".zip"):
            with zipfile.ZipFile(file) as z:
                paths = z.namelist()
        else:
            paths = subprocess.check_output(["tar", "-tf", str(file)], text=True).splitlines()
        if not paths or any(p.startswith("/") or ".." in p.split("/") for p in paths):
            raise ValueError(f"Unsafe or empty archive {name}")
        return {p.removeprefix("./").rstrip("/") for p in paths}


class Catalog:
    def __init__(self):
        self.index = read("catalog.json")
        self.packages = {}
        self.profiles = {}
        self.checked = {}

    def table(self, role):
        if role not in self.packages:
            self.packages[role] = read(f"packages/{role}.json")
        return self.packages[role]

    def add(self, role, record, into, subpath=None, *, kind="renderer", required=(), **attrs):
        if record["sha256"] in self.index["installedOnlyArchives"]:
            raise ValueError("Refusing to offer a retired archive")
        if record["url"] not in self.checked:
            self.checked[record["url"]] = inspect(record)
        paths = self.checked[record["url"]]
        for path in filter(None, [subpath, *required]):
            if not any(p == path or p.startswith(path + "/") for p in paths):
                raise ValueError(f"{path} missing from {role} archive")
        layout = {"into": into}
        if subpath:
            layout["subpath"] = subpath
        row = dict(kind=kind, **record, **attrs, extract=layout)
        key = record["sha256"][:12]
        table = self.table(role)
        if key in table:
            old = table[key]
            if any(old.get(k) != row[k] for k in ("kind", "sha256", "size", "extract")):
                raise ValueError(f"Review conflicting {role} package {key}")
        else:
            table[key] = row
        return key

    def current(self, family):
        info = next(x for x in self.index["engineFamilies"] if x["id"] == family)
        return [read(f"profiles/{name}.json") for name in info["profiles"]]

    def renderer(self, key, mode, label, packages, **extra):
        table = self.index["rendererPackages"]
        if key in table:
            raise ValueError("Refusing to overwrite an existing renderer")
        wines = sorted({p["packages"]["wine"] for f in ("sikarugir", "crossover")
                        for p in self.current(f) if p["arch"] == "x86_64"})
        if len(wines) != 2:
            raise ValueError("Review compatible Wine profiles")
        table[key] = dict(renderer=mode, version=label, arch="x86_64", wine=wines,
                          packages=packages, standard=False, **extra)

    def profile(self, base, line, label, packages, origin):
        # Stage a versioned profile. Selecting a family or changing the default
        # requires a maintainer to review the built-in versions and test results.
        ids = [int(f.stem.split("-r")[-1]) for f in (ROOT / "profiles").glob(line + "-r*.json")
               if re.fullmatch(re.escape(line) + r"-r\d+", f.stem)]
        identifier = line + "-r" + str(max(ids, default=0) + 1)
        if identifier in self.profiles:
            raise ValueError("Duplicate candidate profile")
        new = copy.deepcopy(base)
        new.update(id=identifier, displayName=label, notes=["Release files from " + origin])
        new.pop("verified", None)
        new["packages"].update(packages)
        if new.get("runtimeFamily") == "wine" and "wine" in packages:
            # Associate the candidate with the same renderer set for review.
            for renderer in self.index["rendererPackages"].values():
                wine = renderer["wine"]
                if base["packages"]["wine"] in wine and packages["wine"] not in wine:
                    if not any(self.table(k)[v]["sha256"] in self.index["installedOnlyArchives"]
                               for k, v in renderer["packages"].items()):
                        wine.append(packages["wine"])
        self.profiles[identifier] = new

    def save(self):
        existing = read("catalog.json")
        if self.index["defaultProfile"] != existing["defaultProfile"] or self.index["engineFamilies"] != existing["engineFamilies"]:
            raise ValueError("Current engine selection changed")
        for key, entry in self.index["rendererPackages"].items():
            if entry["standard"] != existing["rendererPackages"].get(key, {}).get("standard", False):
                raise ValueError("Current renderer preference changed")
            for role, pin in entry["packages"].items():
                if pin not in self.table(role):
                    raise ValueError("Bad renderer package reference")
        for profile in self.profiles.values():
            for role, pin in profile["packages"].items():
                if pin not in self.table(role):
                    raise ValueError("Bad engine package reference")
        changes = {f"packages/{k}.json": v for k, v in self.packages.items()}
        changes.update({f"profiles/{k}.json": v for k, v in self.profiles.items()})
        changes["catalog.json"] = self.index
        for path, data in changes.items():
            dest = ROOT / path
            if not dest.exists() or data != read(path):
                dest.write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n")


def rendering(catalog, component, v, get):
    review = "Test this optional version on CrossOver and Sikarugir before promoting it."
    if component in ("dxmt", "dxvk"):
        upstream, r = v.split("-r")
        label = f"{upstream} (Peat r{r})"
        name = f"peat-{component}-{v}"
        binary = get(name + ".tar.xz")
        get(name + "-sources.tar")
        get("SHA256SUMS")
        extra = {}
        if component == "dxmt":
            roles = {"dxmt": "d3d11"}
            license_id = "LGPL-2.1-or-later"
        else:
            roles = {"dxvk": "d3d11", "d9vk": "d3d9"}
            license_id = "zlib"
            standard = next(item for item in catalog.index["rendererPackages"].values()
                            if item["standard"] and item["renderer"] == "dxvk")
            if "recipePackages" in standard:
                extra["recipePackages"] = standard["recipePackages"]
        refs = {}
        for role, dll in roles.items():
            dest = "renderers/" + role
            required = [f"{dest}/wine/{arch}-windows/{dll}.dll" for arch in ("x86_64", "i386")]
            if role == "dxmt":
                required.append(dest + "/wine/x86_64-unix/winemetal.so")
            refs[role] = catalog.add(role, binary, dest, dest, version=label,
                                     license=license_id, required=required)
        key = f"{component}-{upstream.removesuffix('-async')}-peat-r{r}"
        catalog.renderer(key, component, label, refs, **extra)
    elif component == "metalvulkan":
        # All five archives must come from the same release.
        files = {
            "wine": (f"metalvulkan-wine-v{v}", "sources/module"),
            "dxvk32": (f"dxvk-v{v}-i386", "sources/dxvk32"),
            "dxvk64": (f"dxvk-v{v}-x86_64", "sources/dxvk64"),
            "vkd3d": (f"vkd3d-proton-v{v}-x86_64", "sources/vkd3d"),
            "driver": (f"moltenvk-v{v}-universal", "renderers/vkd3d/wine/x86_64-unix/metalvulkan"),
        }
        refs = {}
        for suffix, (base, dest) in files.items():
            role = "metalvulkan-" + suffix
            extra = {"order": 1} if suffix == "driver" else {}
            refs[role] = catalog.add(role, get(base + ".tar.zst"), dest, base, version=v, **extra)
        catalog.renderer("metalvulkan-" + v, "vkd3d", v, refs)
    elif component == "d3dmetal":
        # A new redist does not implicitly grant a license or qualify the previous shim.
        get("License.rtf")
        catalog.add("d3dmetal", get(f"gptk-{v}-redist.tar.xz"), "renderers/d3dmetal", "redist/lib",
                    order=1, version=f"D3DMetal-{v}", note="Awaiting license, signature and timestamp shim review.")
        review = ("**Package only.** Check the Apple signatures and license, supply a matching timestamp "
                  "shim and add a renderer entry before offering this release.")
    else:
        if component == "mullion":
            base, subpath, dest = "mullion-v" + v, "v" + v, "renderers/mullion/wine"
        else:
            base = subpath = f"winemetalgl-{v}-x86_64"
            dest = "renderers/winemetalgl"
        ref = catalog.add(component, get(base + ".tar.gz"), dest, subpath, version=v)
        catalog.renderer(component + "-" + v, component, v, {component: ref})
    return review


def metadata(tag, path):
    raw = subprocess.check_output(["gh", "api", "-H", "Accept: application/vnd.github.raw+json",
                                   f"repos/{RUNTIMES}/contents/{path}?ref={tag}"])
    return json.loads(raw)


def engines(c, component, v, tag, get, origin):
    def stage(family, updates, line=None, label=None):
        base, = c.current(family)
        # Keep new WineHQ Wine + FEX candidates in preview until promotion.
        if family == "fex":
            base["channel"] = "preview"
        c.profile(base, line or base["id"].rsplit("-r", 1)[0], label or base["displayName"], updates, origin)

    if component == "metalsharp":
        for base in c.current("metalsharp"):
            arm = base["arch"] == "arm64"
            arch = "arm64" if arm else "x86_64"
            line = "arm64" if arm else "x64"
            label = f"MetalSharp Wine + {'FEX' if arm else 'Rosetta'} · Wine {v}"
            app = "MetalSharp-Wine.app" if arm else "MetalSharp-Wine-x86_64.app"
            pin = c.add("wine", get(f"MetalSharp-Wine-{v}-{arch}.zip"), "engine",
                        kind="engine", version=label, required=[app + "/Contents/MacOS"])
            for license in base["licenses"].values():
                license["applies"] = [f"D3DMetal in MetalSharp Wine {v}"]
            c.profile(base, f"{line}-metalsharp{v}", label, {"wine": pin}, origin)
    elif component == "sikarugir":
        pins = metadata(tag, "components/sikarugir.json")
        number = v.split("-r")[0]
        name = f"WS12WineSikarugir{number}.tar.xz"
        release = github("Sikarugir-App/Engines", "releases/tags/v1.0")
        engine = asset("Sikarugir-App/Engines", release, name)
        if pins["version"] != number or any(pins[k] != engine[k] for k in ("url", "sha256")):
            raise ValueError("Sikarugir Wine does not match the reviewed patch base")
        label = f"Sikarugir Wine + Rosetta · Wine {number}"
        updates = {"wine": c.add("wine", engine, "engine", "wswine.bundle", kind="engine",
                                  version=label, license="LGPL-2.1+")}
        for role, file, subpath, dest in (
            ("winemac", "winemac-focus", "winemac.so", "lib/wine/x86_64-unix/winemac.so"),
            ("wineserver", "wine10-msync", "wineserver", "bin/wineserver"),
            ("ntdll-unix", "wine10-msync", "ntdll.so", "lib/wine/x86_64-unix/ntdll.so"),
        ):
            updates[role] = c.add(role, get(f"{file}-{v}.tar.xz"), "engine/" + dest, subpath,
                                  kind="patch", version=v, license="LGPL-2.1+", order=1)
        stage("sikarugir", updates, f"x64-sikarugir{number}", label)
    elif component in ("crossover", "wine-arm64"):
        arm = component == "wine-arm64"
        number = v.split("-")[0]
        binary = get(tag + ".tar.gz")
        if arm:
            line, label = f"arm64-wine{number}", f"WineHQ Wine + FEX · Wine {number}"
        else:
            url = metadata(tag, "inputs.json")["wine"]["url"]
            m = re.fullmatch(r"https://media\.codeweavers\.com/pub/crossover/source/crossover-sources-(\d+\.\d+\.\d+)\.tar\.gz", url)
            if not m:
                raise ValueError("Review CrossOver source version")
            cx = m[1].removesuffix(".0")
            line, label = f"x64-crossover{cx}", f"CrossOver Wine + Rosetta · CrossOver {cx} · Wine {number}"
        updates = {"wine": c.add("wine", binary, "engine", "engine", kind="engine",
                                  version=label, license="LGPL-2.1+", required=["engine/bin/wine"])}
        if arm:
            updates["frameworks"] = c.add("frameworks", binary, "frameworks", "frameworks",
                                          kind="frameworks", version=v)
        stage("fex" if arm else "crossover", updates, line, label)
    elif component == "runtime":
        name = f"peat-runtime-x86_64-v{v}"
        get(name + "-sources.tar")
        get("SHA256SUMS")
        pin = c.add("runtime", get(name + ".tar.xz"), "frameworks", "frameworks", kind="frameworks",
                    version=f"Peat shared runtime {v} (x86_64)", license="Mixed. See frameworks/licenses.")
        for family in ("crossover", "sikarugir"):
            stage(family, {"runtime": pin})
    elif component == "x87sidecar":
        pin = c.add("x87sidecar", get(tag + ".tar.xz"), "x87sidecar", "x87sidecar",
                    kind="runtime", version=v, license="MIT", required=["x87sidecar/x87sidecar"])
        stage("crossover", {"x87sidecar": pin})
    elif component == "moltenvk-arm64":
        pin = c.add("moltenvk", get(tag + ".tar.gz"), "engine/lib/libMoltenVK.dylib",
                    "lib/libMoltenVK.dylib", kind="runtime", order=1, version=v, license="Apache-2.0")
        stage("fex", {"moltenvk": pin})
    elif component == "renderers-arm64":
        pin = c.add("renderers", get(tag + ".tar.gz"), "renderers", "renderers", version=v,
                    required=["renderers/dxvk", "renderers/vkd3d"])
        stage("fex", {"renderers": pin})
    else:
        raise ValueError("Unknown component")
    return ("**New profiles for review.** Verify signatures, licenses, architecture, minimum macOS and "
            "graphics compatibility on each profile. Update the family selection, built-in graphics "
            "labels and default profile together only when ready to promote.")


def prepare(component, v, release):
    repo = FEEDS[component][0]
    tag = release["tag_name"]
    origin = f"https://github.com/{repo}/releases/tag/{tag}"
    catalog = Catalog()

    def get(name):
        return asset(repo, release, name)

    if component in ("dxmt", "dxvk", "d3dmetal", "metalvulkan", "winemetalgl", "mullion"):
        review = rendering(catalog, component, v, get)
    else:
        review = engines(catalog, component, v, tag, get, origin)
    catalog.save()
    print(f"Add {NAMES[component]} {v} to the Peat catalog\n\n[Published release]({origin})\n")
    print("Verified the size, SHA-256 and archive paths for each new download. "
          "Existing profile IDs, engine choices and standard renderers are preserved.\n")
    print(review)
    print("\nRun \x60swift test --package-path Packages/PeatCatalog\x60 before merging.")


def scan():
    updates, notes, errors = [], [], []
    sources = {}
    for component, (repo, _, _) in FEEDS.items():
        try:
            if repo not in sources:
                sources[repo] = releases(repo)
            candidate = discover(component, sources[repo])
            if candidate:
                revision = candidate[0]
                updates.append({"component": component, "revision": revision})
                notes.append(f"- {NAMES[component]} → {revision}")
            else:
                notes.append(f"- {NAMES[component]} has no new eligible release.")
        except Exception as exc:
            print(f"{component}: {exc}", file=sys.stderr)
            errors.append(component)
            notes.append(f"- {NAMES[component]} could not be checked. See the run log.")
    report = "\n".join(notes) + "\n"
    if "GITHUB_STEP_SUMMARY" in os.environ:
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as summary:
            summary.write(report)
    else:
        sys.stderr.write(report)
    print(json.dumps(updates))
    if errors:
        if os.environ.get("GITHUB_ACTIONS") == "true":
            Path(os.environ["RUNNER_TEMP"], "check-failed").touch()
        else:
            sys.exit(1)


if __name__ == "__main__":
    if len(sys.argv) == 1:
        scan()
    elif len(sys.argv) == 3 and sys.argv[1] in FEEDS:
        key, expected = sys.argv[1:]
        found = discover(key, releases(FEEDS[key][0]))
        if not found or found[0] != expected:
            sys.exit("The release changed since discovery. Run the check again.")
        prepare(key, *found)
    else:
        sys.exit("Usage: check.py [component revision]")
