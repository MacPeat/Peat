# Engine manifest

An **Engine Manifest** can install Wine engines, shared renderers or both from one file. [Version 1](../schemas/engine-manifest-v1.schema.json) contains `schemaVersion: 1` and two lists, `engines` and `renderers`. You can omit either list. Include at least one entry and give every build a distinct ID, ignoring case.

Each `engines` entry uses the existing [Wine engine format](#wine-engine-entries). Each `renderers` entry describes one [shared renderer version](#shared-renderer-entries). Both use the same component fields for archive URLs, SHA-256 checksums and extraction. A Wine engine and a renderer in the same file remain independent downloads. Peat checks compatibility using the actual Wine archive hash and CPU architecture.

Existing single-engine v0 documents, including Highball builds with embedded renderer components, open in the same importer. Those components stay inside the legacy engine. For new modular Wine builds, put the renderer in the top-level `renderers` list.

## Import from Settings

1. In **Settings → Engines**, enable **Allow custom engine manifests**. This permission starts off and covers both engines and renderers. Choose **Import Engine Manifest…** there or from the **File** menu.
2. Choose a JSON file or paste a direct HTTPS URL. Peat reads up to 1 MiB. A web manifest may only use remote archives. Local manifests can also use absolute `file:///` URLs. Legacy engine files still support HTTP.
3. Review the ID, architecture, component sources and checksums. For a renderer, also check compatible Wine builds. In a combined document, check the items to install. A reserved ID or already installed build stays visible and cannot be overwritten.
4. Only confirm if you trust the publisher. These packages can run native code with access to your files. SHA-256 checks the bytes against the manifest. Peat does not authenticate the publisher. See the [security notes](../SECURITY.md#custom-engine-manifests).
5. Select the new engine in **Settings → Environments → Engine**. For a renderer, open **Choose Version** in the game’s **Renderer** menu or under **Renderer Versions** in a compatible environment. A mode with only a custom build appears in the main menu. Imported builds always need an explicit selection. Turning imports off leaves installed versions available.

Peat installs exactly the entries reviewed. Each entry is staged and published separately. If a later entry fails, earlier completed installations remain available. Open the same file again to select the remaining entries. Imports leave the default engine, existing environment choices, game overrides and license decisions unchanged.

## CLI

Export a combined v1 document, a renderer by itself or several entries by repeating either option. The single-profile form `peat engine manifest <profile>` still emits v0. Validation reads the document without downloading components.

```sh
peat engine manifest --engine x64-crossover26.3-r39 --renderer dxvk-1.10.3-peat-r1 > combined.json
peat engine validate combined.json
peat engine manifest --renderer d3dmetal-4.0b4 > renderer.json
```

Exported catalog IDs are reserved. Give your own builds unique IDs and update their versions, hashes, sources and compatibility. The [DXMT example](examples/renderer-dxmt.json) has a separate ID and uses the same pinned archive as the catalog. Review the file before running the install command.

```sh
peat engine validate docs/examples/renderer-dxmt.json
peat engine install docs/examples/renderer-dxmt.json --trust
peat renderer list --engine x64-crossover26.3-r39
```

`--trust` applies to one CLI import. A v1 file or remote import requires it. Use `--only <id>` to select an entry, and repeat the option for more entries. Without `--only` the CLI checks all IDs before starting. The app’s permission is unchanged. For a catalog download, use `peat engine install --profile <id>` or `peat renderer install <id>`.

Pin the example for an environment named `Games` or restore the recommended version with one of these commands. The graphics mode stays unchanged.

```sh
peat renderer select Games dxmt example-dxmt-a444716
peat renderer select Games dxmt standard
```

## Review updates

Peat shows available updates in the menus for the installed versions. Open **Review Update…** to see the old and new versions and which games will change. Cancel leaves everything in place.

| To update | Where to start | What changes |
| --- | --- | --- |
| One game | **Game settings → Renderer** | **Update This Game** changes the renderer version for this Windows installation. The same game in another environment keeps its version. Automatic mode stays automatic. |
| A renderer in one environment | **Settings → Environments → Renderer Versions** | Open the renderer’s menu. The review lists affected games and exceptions. Confirm to update the default and eligible games using this renderer. Other renderers and the engine stay on their current versions. |
| An engine | **Engine** in the game or environment settings | **Update Engine** applies to the whole environment. The review shows the revision, renderer changes, downloads and whether Windows setup will run again. The previous engine stays installed. |

Use **Choose Version** to switch to a specific compatible build, including an earlier one. A manual change to the environment default leaves distinct game versions in place. To rejoin the default, open **Game settings → Renderer → Choose Version → Use Environment Default**.

**Keep This Version** is a separate choice. In the engine menu it keeps the Wine build, support libraries and renderer versions together for the entire environment. In a renderer menu it applies to that renderer in the indicated game or environment. Clearing the checkmark allows future offers and leaves the current versions in place. A game can still have its own checkmark when you clear the environment’s.

**Settings → Engines → Renderer Downloads** lets you download files ahead of time. A download alone leaves existing version choices in place.

Use the CLI to list assignments and available engine revisions, pin an environment or resume offers. The last command creates a new environment pinned to an installed build.

```sh
peat bottle list
peat bottle set Games engine-pin on
peat bottle set Games engine-pin off
peat bottle create Arcade --engine x64-crossover26.3-r40 --pin-engine
```

In `bottle.json`, `engineVersionPinned` controls offers for the whole revision. `resolvedRendererPackages` records the accepted defaults, and `rendererPackages` holds exact versions the user chose to keep. Existing environments record installed defaults on first load. The optional `gameGraphics` dictionary uses library IDs within this environment and a stable UUID for manually added programs. A game can have a mode override and a version per renderer. A `selected` version remains eligible for updates, while a `pinned` one stays in place. Older title-wide choices in `library.json` remain the fallback until a copy gets its own settings.

## Remove a shared renderer version

Open **Settings → Engines → Renderer Downloads**. Each renderer lists the current release first. Installed versions have their own rows marked **In use** or **Unused**. **Previous build** marks a release that Peat has superseded, even if its version number is higher. A previous build can still be in use.

Choose **Remove…** on an **Unused** version to free space. To reinstall a downloadable version, choose **Download** or open **Other versions…** on the current release.

From Terminal, find the exact ID with `peat renderer list`, then use `peat renderer remove <id>`. For a custom or retired version, read the warning and repeat the command with `--yes` to confirm. You need the original manifest and archives to import a custom build again. Peat cannot download retired versions.

Peat checks environment and game settings, including pinned versions, and refuses to remove a version in use. Removing a version leaves Wine, other versions, cached downloads, licenses and game settings in place. Peat stops offering that release until you install it again. Setting up a new Wine environment can install the standard versions it needs.

## Shared renderer entries

| Field | Meaning |
| --- | --- |
| `id` | Stable release ID, up to 128 ASCII characters. Start with a letter or digit and use letters, digits, periods, underscores and hyphens. Catalog IDs, installed IDs, game and environment pins, `standard`, `licenses` and `imported` are reserved, ignoring case. |
| `renderer` | One of `dxmt`, `dxvk`, `d3dmetal`, `mullion`, `vkd3d` (MetalVulkan) or `winemetalgl`. |
| `version` | Short version shown in the menu. Use a new ID for every distinct build. |
| `arch` | Wine process architecture, `x86_64` or `arm64`. |
| `wineSHA256` | List of distinct, complete lowercase Wine archive digests. Copy `components.wine.sha256` from `peat engine manifest <profile>` for each supported build. Both architecture and checksum must match. |
| `components` | Map of component roles to required renderer archives. Each uses the engine component fields `kind`, `url`, `sha256` and `extract`. Optional metadata includes `size` in bytes, `license`, `version`, `note` and `order`. |

Every archive must have `kind: "renderer"` and a full lowercase SHA-256 digest. Use HTTPS with no embedded credentials. Only a local manifest can use absolute `file:///` archive URLs. A manifest is limited to 1 MiB. Peat uses the exact document reviewed in the app, even if the original URL changes.

### Renderer archive layout

For a single overlay, use the renderer name as the component key. `extract.into` must point to `renderers/<role>/wine` for the Wine subtree or `renderers/<role>` for a directory containing `wine/`. Use either `extract.subpath` or `extract.strip` to select a directory inside the archive. Peat checks for a renderer DLL in `wine/x86_64-windows/` or `wine/aarch64-windows/`, according to the architecture. Archive links must stay inside the selected subtree.

* Peat’s [standalone DXVK](https://github.com/MacPeat/peat-runtimes/releases/tag/dxvk-1.10.3-async-r1) uses one checksummed archive with separate `dxvk` and `d9vk` subdirectories. Legacy manifests may also carry `d9vk-modern`. The catalog supplies that historical DLL only on request from the opt-in RaceRoom recipe.
* D3DMetal requires `d3dmetal` and `d3dmetal-tsshim`. New releases use Apple’s signed `redist/lib` layout, including the license and acknowledgements. Export `d3dmetal-4.0b4` for the exact structure.
* MetalVulkan supports a complete `vkd3d` overlay or the five-part layout exported by `peat engine manifest --renderer metalvulkan-14.0`.
* WineMetalGL supports a ready-to-use overlay or the `module` layout exported by `peat engine manifest --renderer winemetalgl-4.9.1`.

Peat checks archive digests and the staged layout, then publishes each overlay with its copy of the engine manifest under `$PEAT_HOME/renderers/imported/<id>/`. It never runs archive installer scripts. A custom build cannot set itself as a standard release, replace another ID, or modify an engine or Windows prefix during import.

## Wine engine entries

An **engine** installs an architecture-specific Wine runtime, support libraries, patches and tools. Each environment chooses an engine and graphics mode independently. Its optional `rendererPackages` map pins specific release IDs by mode. A game can override the mode.

The optional `runtimeFamily` field selects the adapter in `PeatRuntimes`. `PeatResolver` checks the CPU architecture and the Wine checksum against [catalog renderer records](../Packages/PeatCatalog/catalog.json) before choosing a shared package. Peat uses the recorded version for an existing environment and proposes the compatible standard version when it changes.

| Family | Layout and selection |
| --- | --- |
| `wine` | The engine owns Wine and its support files. Standard renderers are prepared separately on environment creation. Choose an optional overlay during setup, in the graphics menu, in Settings → Engines or via `peat renderer install`. |
| `metalSharp` | Peat extracts the upstream ZIP intact, verifies the app signature and uses `Contents/MacOS/wine` and `wineserver`. The signed launcher owns its loader. `GRAPHICS_BACKEND` selects an included backend. Its `dxmt` value activates Mullion. |
| `highball` or missing | Legacy manifests may include renderer components. Peat looks under `renderers/<name>` before `frameworks/renderer/<name>` inside that engine. |

## Engine choices and version labels

The catalog’s `engineFamilies` array drives the creation, switch and download menus. Each entry points to one current profile per CPU architecture. `profiles` order determines the initial CPU option. When switching, Peat prefers the architecture in use. Preview visibility and the macOS minimum still apply. The environment stores the exact profile ID.

An engine or renderer that depends on a retired archive in `installedOnlyArchives` stays selectable while installed. Peat preserves its pins and excludes it from new downloads and CLI exports. Use `peat engine list --bundled` for downloadable profiles and `peat engine list` for local installations.

`builtInGraphics` gives the version labels for a family’s current profiles. A renderer shared between Wine installations gets its version from `rendererPackages`. Both setup and launch resolve compatibility against the Wine checksum and architecture. Choosing a backend during creation records an explicit preference. An optional download must finish before Peat creates the environment or changes an existing preference.

Peat installs renderer releases side by side. A renderer update stages one compatible release, checks that the reviewed choices are still current and saves them together. It leaves Wine and the Windows prefix untouched. A later engine update can bring eligible games back onto the new default while preserving versions marked **Keep This Version**.

D3DMetal 4.0 beta 4 comes from a [mirror of Apple’s GPTK redistributable](https://github.com/SELCORE/silver-palace-launcher/releases/tag/d3dmetal-4.0b4). Peat checks the catalog SHA-256, verifies Apple’s signatures on the two frameworks and shared library, and keeps `License.rtf` and `Acknowledgements.rtf` with the overlay. The x86_64 Direct3D 12 export table matches the existing timestamp shim.

## Wine engine contract and identity

The [v0 JSON schema](../schemas/engine-manifest-v0.schema.json) describes each Wine entry and legacy single-engine files. The `$schema` field is an optional editor hint. Peat does not fetch it. Both the app and CLI enforce `EngineManifest.validate()` before installation. JSON decoding stays permissive so older installed manifests remain readable.

CI resolves the [local profiles](../Packages/PeatCatalog/profiles) and runs the same Swift validation on each resulting manifest and on the [contract examples](../Tests/Fixtures/engine-manifest-validation.json). The schema is a reference for editors. The existing v0 schema identifier remains stable for compatibility.

Required fields are `id`, `displayName`, `arch`, `minMacOS` and `components`:

| Field | Contract |
| --- | --- |
| `id` | Starts with an ASCII letter or digit; remaining characters are letters, digits, `.`, `_` or `-`. Labels the complete assembly. |
| `displayName` | Nonblank human-readable name. |
| `arch` | `x86_64` or `arm64`, describing Wine's Unix side. Bottles switch only within one architecture. |
| `minMacOS` | One to three numeric components, such as `14`, `14.0` or `26.5.1`, each representable as a Swift `Int`. Installation separately checks this Mac's version. |
| `components` | A map of safe component names to component definitions, including a required `wine` entry. |

`wine` must have `kind: "engine"`, must not be optional, and must have
`extract.into: "engine"`. Renderer components are accepted only in the legacy
layout. A standalone renderer has its own catalog entry and installer.

A catalog repair can replace a damaged installation. A custom import needs a unique ID. The conventional `-rN` suffix identifies revisions and is optional for custom IDs.

## Components and assembly

Each component requires `kind`, `url` and `sha256`. Supported kinds are `engine`,
`frameworks`, `runtime`, `renderer`, `patch` and `tool`. Sources may be third-party
HTTP/HTTPS URLs with a host or absolute local `file://` URLs with an empty host or
`localhost`. Checksums must be 64 hexadecimal characters (either case); downloaded
and local bytes are verified against them. Optional `size` is a nonnegative byte
count used for progress, not an independent integrity check.

`extract.into` is a directory or a single-file destination relative to the engine
root. `extract.subpath` selects a source within the archive; the legacy `strip`
field serves the same purpose, with `subpath` taking precedence when both exist.
All three paths must be nonempty, relative, and contain no backslash, NUL or `..`
segment. Without `extract`, a component is copied as an executable plain file into
`tools/`. The installer may replace a single file but refuses to replace an
already populated directory with another directory component.

Components install in deterministic order: required before optional, then ascending
`order` (default `0`), then name. `optional` defaults to false. Optional components
with `acceptance` download only when that license ID was explicitly accepted;
other optional components follow the installer's `includeOptional` setting.
A manifest's `acceptedLicenses` never grants consent: installation records requested
acceptances and those already accepted locally. D3DMetal also retains its runtime
license gate.

The installed root is `engines/<id>/`, normally containing:

```text
manifest.json         Installed manifest and locally recorded license acceptances
engine/bin/           Wine and wineserver
engine/lib/wine/      Architecture-specific Unix and PE builtins
frameworks/           Supporting host libraries and frameworks, when supplied
renderers/<name>/     Legacy Highball overlays only
tools/                Plain-file tools, when supplied
```

Components can add other subdirectories, such as `x87sidecar/`. The shared graphics store lives at `renderers/<release-id>/<role>/wine` under the
Peat home. Wine overlays use `WINEDLLPATH_PREPEND`. A D3DMetal release includes
its matching timestamp shim. Choosing another version leaves the Wine install,
other environments and the Windows prefix untouched. Peat keeps the licence
acceptance in the shared store for new profiles. Existing Highball installations
retain their local acceptance records.

## Runtime settings and descriptive metadata

`baseEnv` supplies process environment values; `${frameworks}` and `${renderers}`
expand to installed paths. `appDefaults` supplies per-executable Wine registry
string values. `rendererAppDefaults` supplies the same executable/value maps keyed
by renderer mode; its values override `appDefaults` for that launch. For example,
Wine 11 uses it to give `steamwebhelper.exe` `--in-process-gpu` under D3DMetal
and DXMT. Switching modes updates the registry and removes values supplied only
by another mode. `direct3D9: "wined3d"` keeps Direct3D 9 with Wine in automatic
renderer modes. `requires` includes `rosetta2` when needed. `channel` controls
catalog visibility (`beta` or `preview`, omitted for everyone). `refreshesPrefix` on
a changed component requests prefix setup again even when the Wine checksum has
not changed.

`license`, `version`, `note`, `notes` and `licenses` provide attribution, descriptions
and license text. `acceptedLicenses` is installed state. `layout`, `provides`,
`verified`, `alternatives`, component `env` and `replacesTemplateRenderer` are
informational fields ignored by the current Swift model. In particular, `layout`
can contain globs and prose: it is not a machine-checked file inventory. Use
top-level `baseEnv` for environment values that should affect execution.

Unknown fields remain accepted for v0 compatibility; acceptance does not imply
support for new behavior. Fields outside the Swift model are not preserved when
the installer saves its manifest. The schema checks JSON structure, while Swift
also checks parsed URL semantics and that version components fit `Int`.

## Installation checks and their limits

For **MetalSharp Wine + FEX** and **MetalSharp Wine + Rosetta**, Peat verifies the signed application with `codesign` and checks
for `Contents/Info.plist`, the Wine launcher, wineserver and `Contents/lib/wine`.
The supplied app keeps its loader and signature on both architectures.

The optional [Mullion + MetalVR](metalvr.md) mode requires the installed
application bundle’s own `Contents/MacOS/metalvrd`, 64-bit Windows OpenXR
manifest and DLL under `Contents/lib/metalvr/x86_64-windows`, and matching
Mullion libraries. Peat uses the same `dxmt` backend as Mullion with
`MULLION_METALVR=1` for texture sharing. The shared renderer manifest
format excludes this mode because it needs the engine’s native server.

For modular Wine and legacy Highball, installation checks `engine/bin/wine`,
`engine/bin/wineserver`, 64-bit `kernel32.dll` and `ntdll.dll`, 32-bit
`kernel32.dll`, and Unix `ntdll.so`. Intel libraries use `x86_64-windows` and
`x86_64-unix`; arm64 uses `aarch64-windows` and `aarch64-unix`, with
`i386-windows` shared by both. Arm64 also requires `xtajit64.dll`, `xtajit.dll`,
`libarm64ecfex.so` and `libwow64fex.so`, and Peat's signed Wine loader. An
incomplete staging tree is discarded before an existing engine is replaced.

These checks establish a minimum expected layout and archive integrity. They do
not execute Wine, verify every dependency or certify game compatibility.
`verified` records human evidence rather than conferring runtime certification.

## Check a manifest

Run these tests without downloading Wine archives.

```sh
xcodebuild -project Peat.xcodeproj -scheme Peat -destination 'platform=macOS,arch=arm64' \
  -disableAutomaticPackageResolution -only-testing:PeatTests/EngineManifestValidationTests \
  -only-testing:PeatTests/BundledEngineTests test
```

Use `peat engine manifest` to print the resolved default manifest. Pass a profile ID to inspect a particular revision. An engine's `minMacOS` describes the runtime independently of Peat's macOS 27 deployment target.
