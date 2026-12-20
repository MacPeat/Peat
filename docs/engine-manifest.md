# Engine manifest v0

An **engine** installs an architecture-specific Wine runtime, support libraries, patches and tools. Each environment chooses an engine and graphics mode independently. Its optional `rendererPackages` map pins specific release IDs by mode. A game can override the mode.

The optional `runtimeFamily` field selects the adapter in `PeatRuntimes`. `PeatResolver` checks the CPU architecture and the Wine checksum against [catalog renderer records](../Packages/PeatCatalog/catalog.json) before choosing a shared package. The standard version applies when the environment has no pin.

| Family | Layout and selection |
| --- | --- |
| `wine` | The engine owns Wine and its support files. Standard renderers are prepared separately on environment creation. Choose an optional overlay during setup, in the graphics menu, in Settings → Engine or via `peat renderer install`. |
| `metalSharp` | Peat extracts the upstream ZIP intact, verifies the app signature and uses `Contents/MacOS/wine` and `wineserver`. The signed launcher owns its loader. `GRAPHICS_BACKEND` selects an included backend. Its `dxmt` value activates Mullion. |
| `highball` or missing | Legacy manifests may include renderer components. Peat looks under `renderers/<name>` before `frameworks/renderer/<name>` inside that engine. |

## Engine choices and version labels

The catalog’s `engineFamilies` array drives the creation, switch and download menus. Each entry points to one current profile per CPU architecture. `profiles` order determines the initial CPU option. When switching, Peat prefers the architecture in use. Preview visibility and the macOS minimum still apply. The actual environment continues to store the exact profile ID. Historical IDs remain available for restoring a missing engine and for CLI use.

`builtInGraphics` gives the version labels for a family’s current profiles. A renderer shared between Wine installations gets its version from `rendererPackages`. Both setup and launch resolve compatibility against the Wine checksum and architecture. Choosing a backend during creation records an explicit preference. An optional download must finish before Peat creates the environment or changes an existing preference.

The app checks for a newer standard when a compatible shared backend is already installed. An environment with an exact pin continues using the pinned package. Peat installs the new version alongside existing versions and leaves Wine and the Windows prefix untouched.

D3DMetal 4.0 beta 4 comes from a [mirror of Apple’s GPTK redistributable](https://github.com/SELCORE/silver-palace-launcher/releases/tag/d3dmetal-4.0b4). Peat checks the catalog SHA-256, verifies Apple’s signatures on the two frameworks and shared library, and keeps `License.rtf` and `Acknowledgements.rtf` with the overlay. The x86_64 Direct3D 12 export table matches the existing timestamp shim.

## Contract and identity

The repository-owned [v0 JSON Schema](../schemas/engine-manifest-v0.schema.json)
describes the format. `$schema` in a manifest is an optional editor annotation;
Peat does not fetch it or require a format-version field. Both the app and CLI
enforce `EngineManifest.validate()` before any installation side effects. JSON
decoding itself remains permissive so older installed manifests stay readable.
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

The app and CLI installer retain replacement behavior for repairs. Authors
should publish a new ID when changing the assembly; IDs are labels, not content
hashes, and replacement does not enforce immutability. The conventional `-rN`
suffix is used for line/revision comparisons; it is not required for custom IDs
and does not itself prove compatibility.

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

For MetalSharp, Peat verifies the signed application with `codesign` and checks
for `Contents/Info.plist`, the Wine launcher, wineserver and `Contents/lib/wine`.
The supplied app keeps its loader and signature on both architectures.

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

## Import from Settings

Peat accepts local JSON files and direct HTTP or HTTPS manifest URLs up to 1 MiB. Prefer HTTPS. A web manifest may refer only to remote archives. A local manifest can also refer to absolute local `file://` URLs. Keep the archives available for repairs. URLs containing a username or password are rejected.

Choose **File → Import Engine Manifest…** to select a JSON file. If custom imports are off, Peat shows the same trust warning as **Settings → Engine**. Only enable imports for a publisher you trust. For a link, use **Install from URL…** in the Engine tab.

The review shows the architecture, macOS requirement and download sources. Peat installs the exact manifest reviewed, verifies component digests and keeps licence decisions local. It refuses to replace an installed engine, take an ID reserved by the catalog or reuse the ID of an engine assigned to an environment. A new build needs a new ID. Choose the installed engine explicitly for an environment.

A matching hash establishes that the downloaded bytes match the manifest. An untrusted manifest can supply hashes for untrusted software. See [the security notes](../SECURITY.md#custom-engines).
