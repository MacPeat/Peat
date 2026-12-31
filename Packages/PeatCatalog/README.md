# Peat Catalog

[Peat](../../README.md) uses this local Swift package to assemble Wine engines and resolve installer downloads. A **package** describes a component or installer. A **profile** selects a set of components and defines how they work together.

| Where | What belongs here |
| --- | --- |
| [catalog.json](catalog.json) | Engine families, default profile, built-in graphics versions, shared renderer releases and format |
| [packages/](packages/) | Wine, renderers, runtime libraries, patches and tools |
| [packages/installers.json](packages/installers.json) | Installer sources referenced by compatibility recipes |
| [profiles/](profiles/) | Versioned engine configurations for Intel and Apple silicon |

For game settings, recipes and play reports, see [Peat Compatibility](https://github.com/MacPeat/peat-compatibility). Build sources and patches live in [Peat Runtimes](https://github.com/MacPeat/peat-runtimes).

## Reviewing published updates

[Check catalog releases](../../.github/workflows/track-catalog.yml) runs every four hours. The [checker](../../.github/updates/check.py) reads published GitHub releases, verifies the size, SHA-256 and archive paths for new downloads and opens a draft PR for each update. Peat keeps its own copy of the catalog so app and CLI releases ship with the same tested package set.

| Published by | What the PR proposes |
| --- | --- |
| [Peat Runtimes](https://github.com/MacPeat/peat-runtimes) | Standalone DXMT or DXVK with both Wine architectures, the shared Wine libraries, CrossOver Wine + Rosetta, Sikarugir Wine + Rosetta with matching fixes, x87sidecar, WineHQ Wine + FEX, native renderers and MoltenVK |
| MetalSharp | MetalSharp Wine + FEX and MetalSharp Wine + Rosetta together, all five MetalVulkan archives together, or a WineMetalGL release |
| Mullion | The standalone Wine overlay |
| SELCORE | A D3DMetal redistributable for review. Verify Apple signatures, the license and the matching timestamp shim before adding a renderer entry. |

Review the draft and run `swift test --package-path Packages/PeatCatalog`. Try the download on the supported engines. New standalone renderers start as optional versions. New engine profiles keep the existing family selection. Update the selection, built-in graphics labels and default together when promoting a tested build. Keep earlier records for existing installations.

The workflow ignores development artifacts and prereleases, except for dedicated D3DMetal redistributable tags. It leaves existing PRs and maintainer edits alone. Closing a draft skips that revision. No release or merge happens automatically.

For a preview, use **Run workflow** with the proposal option off. Locally, run `python3 -B .github/updates/check.py` from Peat’s root with GitHub CLI authenticated. Append the component and revision from the scan to reproduce a draft in a clean checkout. Run `python3 -B -m unittest discover -s .github/updates` for offline tests.

## Engine sources

The catalog assembles [Wine](https://gitlab.winehq.org/wine/wine) builds and components from several projects. [Peat Runtimes](https://github.com/MacPeat/peat-runtimes) is a fork of Gauthier Piarrette’s [Highball Engine](https://github.com/gauthierpiarrette/highball-engine).

| Peat profile | Origin | Build used by Peat |
| --- | --- | --- |
| CrossOver Wine + Rosetta · 26.3 r40 | [CodeWeavers’ CrossOver sources](https://www.codeweavers.com/crossover/source), [26.3.0 source archive](https://media.codeweavers.com/pub/crossover/source/crossover-sources-26.3.0.tar.gz) | [Peat Wine 11.0](https://github.com/MacPeat/peat-runtimes/releases/tag/engine-wine-11.0-20261225T151953Z-peat) · [patches](https://github.com/MacPeat/peat-runtimes/tree/engine-wine-11.0-20261225T151953Z-peat/patches) · [shared x87sidecar](https://github.com/MacPeat/peat-runtimes/releases/tag/engine-wine-11.0-20261216T055418Z) |
| Sikarugir Wine + Rosetta · 10.0_6 r33 | [Gcenx](https://github.com/Gcenx) and [Sikarugir](https://github.com/Sikarugir-App/Sikarugir) · [Wine tree](https://github.com/Sikarugir-App/wine) · [original engine release](https://github.com/Sikarugir-App/Engines/releases/tag/v1.0) | [Highball’s unchanged mirror](https://github.com/gauthierpiarrette/highball-engine/releases/tag/inputs-sikarugir-v1.0) plus [Highball components](https://github.com/MacPeat/peat-runtimes/tree/main/components) |
| MetalSharp Wine + FEX and MetalSharp Wine + Rosetta · 17.0 r1 | [MetalSharp Wine v17.0 source](https://github.com/metalsharp/MetalSharp-Wine/tree/v17.0) · [WineForge and other contributors](https://github.com/metalsharp/MetalSharp-Wine/blob/v17.0/docs/PROVENANCE.md) | [Signed applications](https://github.com/metalsharp/MetalSharp-Wine/releases/tag/v17.0) with [their own component notices](https://github.com/metalsharp/MetalSharp-Wine/blob/v17.0/docs/LICENSES.md) |
| WineHQ Wine + FEX r7 | [WineHQ Wine 11.18](https://dl.winehq.org/wine/source/11.x/wine-11.18.tar.xz) and [FEX-Emu 2610](https://github.com/FEX-Emu/FEX/tree/14c92681f4d62cf84d901460e0358de09c8847a7) | [WineHQ Wine + FEX](https://github.com/MacPeat/peat-runtimes/releases/tag/engine-arm64-wine-11.18-20261225T143549Z-peat) · [Wine patches](https://github.com/MacPeat/peat-runtimes/tree/engine-arm64-wine-11.18-20261225T143549Z-peat/patches-arm64) · [FEX patches](https://github.com/MacPeat/peat-runtimes/tree/engine-arm64-wine-11.18-20261225T143549Z-peat/fex/patches) |
| WineHQ Wine + FEX · KosmicKrisp preview r6 | Same Wine and translator build as r7. Uses Mesa and the Khronos Vulkan loader. | [Peat graphics archive](https://github.com/MacPeat/peat-runtimes/releases/tag/kosmickrisp-arm64-20261225T141826Z-peat) · [source pins and patches](https://github.com/MacPeat/peat-runtimes/tree/kosmickrisp-arm64-20261225T141826Z-peat/kosmickrisp-arm64) |

CrossOver Wine + Rosetta r40 and Sikarugir Wine + Rosetta r33 share the same [Peat runtime v1](https://github.com/MacPeat/peat-runtimes/releases/tag/shared-runtime-x86_64-v1). Peat caches the archive once and installs its libraries into each engine. The [build](https://github.com/MacPeat/peat-runtimes/tree/shared-runtime-x86_64-v1/shared-runtime) supplies both FFmpeg versions required by the Wine builds.

Peat builds [standalone DXVK 1.10.3-async r1](https://github.com/MacPeat/peat-runtimes/releases/tag/dxvk-1.10.3-async-r1) from [Gcenx’s macOS DXVK](https://github.com/Gcenx/DXVK-macOS) for Direct3D 10 and 11 and [Sikarugir’s D9VK](https://github.com/Sikarugir-App/d9vk) for Direct3D 9. Both engines use the same 32-bit and 64-bit DLLs with their own MoltenVK and DXGI. See the [source pins, patches and build instructions](https://github.com/MacPeat/peat-runtimes/tree/dxvk-1.10.3-async-r1/shared-dxvk).

Peat keeps the [Sikarugir Template](https://github.com/Sikarugir-App/Template) 1.0.11 checksum under `installedOnlyArchives` for existing installations and pins. Profiles and renderer packages that used it stay available locally. Fresh installs follow the [maintainer’s request to build independently](https://github.com/Sikarugir-App/Template/releases/tag/v1.0). When the exact Wine build is unavailable during a Highball import, the review shows the current build of the same family.

CrossOver Wine + Rosetta and Sikarugir Wine + Rosetta share one DXMT download at [331c552](https://github.com/gauthierpiarrette/dxmt/commit/331c5528130ac11ea72897c234235d603a9c2f44) from [Highball’s fork](https://github.com/gauthierpiarrette/dxmt) of [3Shain’s DXMT](https://github.com/3Shain/dxmt). Users of CrossOver Wine + Rosetta can still choose [a444716](https://github.com/gauthierpiarrette/dxmt/commit/a44471614f7cf4817e4eee717993eb19e35184b9) under Other versions. See [runtime component notices](https://github.com/MacPeat/peat-runtimes/blob/main/NOTICE.md) for graphics libraries, tools and licenses.

## Engine selection

`engineFamilies` in [catalog.json](catalog.json) defines the ordered list for setup and switching. Each family offers one current profile per CPU architecture. Peat applies the profile's channel and macOS requirements before displaying each Wine distribution and CPU translator together. **WineHQ Wine + FEX** r7 is available by default. Its earlier revisions and the KosmicKrisp variant remain in preview.

For a new Wine build, update the family's `profiles`, `version` and `builtInGraphics` together. The release checker stages WineHQ Wine + FEX candidates with `"channel": "preview"`. Remove that field when promoting a tested profile to the standard menu. Keep the earlier profile files for existing installations and recipes. Peat recognizes earlier revisions of a current profile line automatically. List retired lines under `legacyLines` to associate them with their successor.

Built-in graphics names describe the referenced profiles only. MetalSharp Wine + FEX and MetalSharp Wine + Rosetta 17.0 use [its pinned Mullion commit](https://github.com/metalsharp/MetalSharp-Wine/tree/v17.0/src), [MetalVulkan and DXVK](https://github.com/metalsharp/MetalSharp-Wine/blob/v17.0/docs/FEATURES.md), [D3DMetal 4.0 beta 4 on macOS 27 and WineMetalGL 4.9.1](https://github.com/metalsharp/MetalSharp-Wine/blob/v17.0/docs/CHANGES.md). A short commit identifies builds without a numbered release.

The catalog also includes [MetalSharp Wine 18.0.1](https://github.com/metalsharp/MetalSharp-Wine/releases/tag/v18.0.1) for explicit installation with [FEX](profiles/arm64-metalsharp18.0.1-r1.json) or [Rosetta](profiles/x64-metalsharp18.0.1-r1.json). Both profiles use their own signed applications. The MetalSharp family still selects 17.0.

## Wine and graphics

In catalog format 2, profiles select Wine, support libraries, patches and tools. Graphics packages in [the index](catalog.json) name the Wine archives and architecture they support. Each package can be downloaded independently and shared across environments. A standard package is the preferred version of its mode. A game or environment chooses the mode separately.

| Runtime | Graphics |
| --- | --- |
| [CrossOver Wine + Rosetta r40](profiles/x64-crossover26.3-r40.json), the default | Shared DXMT, DXVK and D3DMetal 4. Uses the [Wine build](https://github.com/MacPeat/peat-runtimes/releases/tag/engine-wine-11.0-20261225T151953Z-peat) with the existing [x87sidecar](https://github.com/MacPeat/peat-runtimes/releases/tag/engine-wine-11.0-20261216T055418Z). |
| [Sikarugir Wine + Rosetta r33](profiles/x64-sikarugir10.0_6-r33.json) | Same shared graphics options. Both engines also support Mullion, MetalVulkan and WineMetalGL |
| [MetalSharp Wine + FEX](profiles/arm64-metalsharp17.0-r1.json) and [MetalSharp Wine + Rosetta](profiles/x64-metalsharp17.0-r1.json) | The signed [upstream applications](https://github.com/metalsharp/MetalSharp-Wine/releases/tag/v17.0) include Mullion, MetalVulkan, DXVK, D3DMetal 4 and WineD3D |
| [WineHQ Wine + FEX r7](profiles/arm64-wine11.18-r7.json) and [WineHQ Wine + FEX · KosmicKrisp r6](profiles/arm64-kk-wine11.18-r6.json) | Wine 11.18 and FEX 2610 with DXVK and VKD3D-Proton. The standard r7 build uses MoltenVK. The KosmicKrisp preview uses Mesa. |
| Existing Highball profiles without a runtime family | Original engine-local layout, including D3DMetal 3 where specified |

Sikarugir Wine + Rosetta and CrossOver Wine + Rosetta use **D3DMetal 4.0 beta 4** by default for the Apple backend. [Apple’s GPTK redistributable](https://developer.apple.com/games/game-porting-toolkit/) comes from a [standalone mirror by SELCORE](https://github.com/SELCORE/silver-palace-launcher/releases/tag/d3dmetal-4.0b4). The x86_64 Direct3D 12 export names and ordinals match the existing timestamp shim. Beta 3 remains available for pinned environments and historical profiles.

[MetalVulkan 14.1](https://github.com/metalsharp/MetalVulkan/releases/tag/v14.1) and [14.0](https://github.com/metalsharp/MetalVulkan/releases/tag/v14.0) are optional for CrossOver Wine + Rosetta and Sikarugir Wine + Rosetta. Each release groups five matching archives for 32-bit and 64-bit DXVK, VKD3D-Proton, the Wine module and the MoltenVK driver. Selecting a version switches all five together. Standard setup keeps DXMT as the default and offers standalone DXVK independently.

Peat can install [Mullion 0.5.1](https://github.com/dttdrv/mullion/releases/tag/v0.5.1) and either [WineMetalGL 4.10.0](https://github.com/metalsharp/WineMetalGL/releases/tag/winemetalgl-4.10.0) or [4.9.1](https://github.com/metalsharp/WineMetalGL/releases/tag/winemetalgl-4.9.1) independently. WineMetalGL launches expose the selected release’s 32-bit and 64-bit modules through Wine’s search path. Switching renderers leaves the bottle’s system DLLs untouched. These overlays are experimental. A package entry declares compatibility for selection and does not imply a verified game result.

For a new renderer build, add checksummed components and a new renderer package ID. Change the standard flag for the compatible Wine builds. Keep older version IDs addressable for pinned environments. No Wine revision is required.

The optional RaceRoom recipe uses a [historical Direct3D 9 build](https://github.com/gauthierpiarrette/highball-engine/releases/tag/d9vk-dxvk-macos-3.1-20260916). Its `recipePackages` entry lets Peat fetch that exact DLL when the built-in recipe is applied. It stays outside standard downloads and Wine’s shared search path.

## How a profile works

For example, [CrossOver Wine + Rosetta r35](profiles/x64-crossover26.3-r35.json) selects the key `ee1609f037b7` in [packages/wine.json](packages/wine.json). Each entry in the profile's `packages` map selects a record in the file named after that component. The full SHA-256 inside the record verifies the archive. The first 12 characters give it a short key within that file. A numeric suffix distinguishes records with different metadata for identical bytes.

Peat expands the references into the `components` field of a [v0 engine manifest](../../docs/engine-manifest.md). An existing engine ID can appear in a bottle or a saved report. Publish a new profile ID when the assembly changes and keep old records available for rollback.

Installer keys are stable names such as `steam` and `vcrun2022-x64`. Six inherited vendor installers have mutable URLs with no published pin in the source recipes. They are explicitly marked `rolling` and have a null checksum. Review their origins separately. A fixed download with a checksum is preferred for new packages. Engine components always require a checksum.

## Check a change

Peat Catalog is a Swift package. The `PeatCatalog` library exposes the catalog index, packages and profiles via `CatalogResources`. SwiftPM copies the JSON directories into the resource bundle and preserves their names. The launcher resolves references in Swift, so consuming this package requires neither Python nor a Wine build.

From the Peat repository root, run the package checks offline on macOS 27 or later with Xcode 27. The package uses Swift 6 language mode with full concurrency checking.

```sh
swift test --package-path Packages/PeatCatalog
```

Run the Peat scheme to check the app and CLI against the edited files. The app commit selects the catalog. Only remote dependencies appear in Xcode’s `Package.resolved`.

## Sources and licenses

The initial profiles and component records were extracted from [Highball at ed0b0a0](https://github.com/gauthierpiarrette/highball/tree/ed0b0a0d21efb53666861749161e22e09cd916dc/spike) and retain the original authors' notes, credits and license information. The installer records come from the [CC0 recipes at f224eb4](https://github.com/gauthierpiarrette/highball-db/tree/f224eb465bd09e966343715e84edc2fb2f8ebe49/recipes).

This package includes the catalog data from version 3.3.0 (commit `9789bcc082a8c62cb770d184ed8d7b35916964f6`). See [LICENSE](../../LICENSE) for GPL-3.0. The downloads described here retain their own licenses.
