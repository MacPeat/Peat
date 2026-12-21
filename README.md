<img src="Peat/Resources/AppIcon.png" alt="" width="96">

# Peat

Peat is a SwiftUI launcher for Windows games on Apple silicon. It uses Wine, a shared library of game recipes, and a catalog of runtime components. Peat is a fork of [Highball](https://github.com/gauthierpiarrette/highball).

[简体中文](README.zh-CN.md) · [Contributing](CONTRIBUTING.md) · [Report a game result](https://github.com/MacPeat/peat-compatibility/issues/new?template=report.yml)

## Run Peat

Use **macOS 27 Golden Gate or later** on Apple silicon with **Xcode 27 or later**. Clone this repository and open `Peat.xcodeproj`. Select the **Peat** scheme and **My Mac**, then press **⌘R**. Use **⌘U** to run the test suite.

Peat uses Swift 6 with complete concurrency checking. Xcode resolves the pinned Swift packages on the first build. One checkout is sufficient. No preparation script, Python installation or Wine build is required. The first time you choose **Get started**, Peat downloads the selected runtime. The default Intel engine needs Rosetta.

| Configuration | Product | Bundle identifier | Application Support folder | URL scheme and installed CLI |
| --- | --- | --- | --- | --- |
| Debug | Peat Dev.app | `de.himbeles.Peat.dev` | `~/Library/Application Support/Peat Dev` | `peat-dev` |
| Release | Peat.app | `de.himbeles.Peat` | `~/Library/Application Support/Peat` | `peat` |

Peat starts with its own data folder. To test with a completely empty home, set `PEAT_HOME` to a fresh directory in the scheme’s **Run → Arguments → Environment Variables** or use the commands below. This override leaves the saved home unchanged.

## Import a Highball library

Quit Highball and its Windows programs. Choose **Import Highball Library…** on the welcome screen or under **File**. If Peat cannot find the library, select the folder containing `bottles`. Review environment names and Wine builds. Peat keeps existing environments and preferences, skips previous imports and downloads missing builds from its catalog.

| Choose | What changes |
| --- | --- |
| **APFS Copy** | Creates an independent copy of each Windows environment on the same local APFS volume. Files share disk space until changed. Mac folders and external game libraries remain shared. |
| **Live Link** | Both apps use the same Windows files and registry. Updates, uninstalls and launcher sign-ins affect both. Keep the Highball folder in place and use one app at a time. **Settings → Environments → Actions → Remove Link…** removes Peat’s link and local settings only. |

Only import a library you trust. Both modes bring over installed games, programs, recipes, Windows launcher sessions and play history. A launcher may ask you to sign in again. Peat keeps its own engine and renderer preferences and separate Epic and GOG store accounts.

## Open a launcher or add games

Use **Launchers** to open an installed client. If a client is installed in several environments, choose the environment from its submenu. **Launchers → Steam** also lists Steam for Mac when installed.

Use **＋ Add Games** to install a launcher or connect an Epic or GOG account. Peat asks where to install a game when several environments are available. For a standalone **Windows program**, click **Choose a file…** or press **⌘O**. Choose or create an environment, then select the executable. If you drop a program on the window, choose its environment in the Run dialog.

For Epic, **Connect Epic account…** installs games directly through Legendary. **Epic Games Launcher** installs the optional Windows client in the environment you choose. If the client closes after an update, reopen it from **Launchers**. If it reports **DP-07** when installing a game, use the direct Legendary connection.

Each installed copy has its own entry in the library. Look below the cover for the environment name or Mac version. Click the launcher button on a cover or beside **Play** to open that copy’s client. **Open in Steam** asks Steam to show the game’s library page. If Peat manages a store directly and no client is installed, the store button filters the library instead. Game settings stay open on the game page.

## Choose an engine

**New environment** starts with **CrossOver 26.3 (Wine 11 r38)**. You can also choose **Sikarugir** or **MetalSharp**. Existing environments keep their assigned engine. MetalSharp offers **FEX** and **Rosetta** under **CPU translation**. The standalone WineHQ engine named **FEX** appears when its preview is enabled. Imported engines appear under their own names.

The **Renderer** menu shows compatible versions for the chosen engine. **Automatic** follows each game’s recommendation and shows the fallback for other games. Peat downloads any selected optional package when you create the environment.

In **Settings → Environments**, choose the environment at the top. **Engine** and **Renderer** are on the overview. Open **Windows Components**, **Programs & Launchers** or **Advanced Settings** for more options. **Actions** includes showing the Windows drive in Finder, testing controllers, duplicating, repairing, stopping processes and deleting the selected environment.

Use **Settings → General → Storage** to move all Peat data. When `PEAT_HOME` is set, the location is read-only for that session.

### Choose a version

The main menus show one entry per engine or renderer. **Choose version…** appears when there are compatible alternatives. The list shows the recommended version, installed versions and download sizes.

| Where | What changes |
| --- | --- |
| **Settings → Engines** | Use **Download versions…** to get an older build. Existing environments and games keep their selections. |
| **Settings → Environments → Engine** | Choose a build and review the switch for the whole environment. Choosing an older build pins it across updates. |
| **Settings → Environments → Renderer** | Set the shared version. With **Automatic**, you can pin D3DMetal while games that use DXMT keep using it. |
| **Game settings → Renderer** | Override the renderer or version for one game. Choose **Recipe** or **Automatic** to clear both and follow the environment’s versions again. |

**Recommended** follows the catalog for that engine and CPU. An explicit game version takes precedence over the shared version. For example, you can run one game with D3DMetal 4.0 beta 3 and keep the rest on beta 4. If the selected package becomes unavailable, Peat asks you to download it or change the selection.

Engine revisions such as **r38** identify a build of a Wine release. A new revision can change components without changing Wine itself. Switching between FEX and Rosetta creates a separate environment. Games, saves, settings and Steam sign-in stay in the original environment.

## Download Wine and graphics

**Settings → Engines** manages downloads in two lists, **Wine engines** and **Shared renderers**. The **Default** badges mark the engine and fallback renderer for new environments. Downloading a build leaves existing environments on their selected versions. You can also download a compatible package from the **Renderer** menu in an environment or game. The selection takes effect after a successful download.

| Engine | Graphics |
| --- | --- |
| Sikarugir Wine 10 and [CrossOver 26.3 with Wine 11](https://github.com/MacPeat/peat-runtimes/releases/tag/engine-wine-11.0-20261216T055418Z) | New environments share DXMT, DXVK and D3DMetal 4.0 beta 4. DXMT is the initial mode. |
| [MetalSharp Wine 17](https://github.com/metalsharp/MetalSharp-Wine/releases/tag/v17.0) | Choose native ARM with FEX or Intel with Rosetta. Each signed app includes its own [graphics backends](https://github.com/metalsharp/MetalSharp-Wine/blob/v17.0/docs/USAGE.md#graphics-lanes). Mullion is the initial mode. MetalSharp includes D3DMetal 4.0 beta 4 on macOS 27. |
| Older Highball profiles | The original engine-local renderers remain available for compatibility and rollback. |

For modular Wine, the optional [Mullion](https://github.com/dttdrv/mullion/releases/tag/v0.5.1), [MetalVulkan](https://github.com/metalsharp/MetalVulkan/releases/tag/v14.0) and [WineMetalGL](https://github.com/metalsharp/WineMetalGL/releases/tag/winemetalgl-4.9.1) overlays are experimental. MetalVulkan combines VKD3D-Proton and DXVK. Peat verifies the archives and prepares the overlays in `$PEAT_HOME/renderers`. It never runs the installers inside these archives. Peat matches the CPU architecture and Wine checksum when offering renderer versions.

D3DMetal requires acceptance of Apple’s license. Peat installs [4.0 beta 4](Packages/PeatCatalog/packages/d3dmetal.json) alongside older shared versions when an environment follows the standard. Environments pinned to beta 3 keep using it. In the CLI, run `peat renderer install d3dmetal-4.0b4` to install the package independently.

The optional **Age of Empires IV** recipe names the tested r36 profile. New environments can use the same Wine and x87sidecar build through r38 with the shared D3DMetal package. The recipe requests D3DMetal, advertises AVX through Rosetta and sets `HB_AOE4=1` for this game only. You can leave the environment’s AVX switch off. Your per-game graphics mode takes priority.

### Import engines and renderers

Choose **File → Import Engine Manifest…** to open a local JSON file or a direct HTTPS link. One manifest can contain Wine builds, shared renderers or both. Existing Highball engine manifests still work. In a combined file, select only the items you want to install.

Imports start off. Manage them in **Settings → Engines → Allow custom engine manifests**. Only allow native code from a developer you trust. Check the sources and compatible Wine builds before installing. Peat verifies archive hashes and does not authenticate the publisher.

Installation leaves your games and environments unchanged. Select a Wine build in **Settings → Environments → Engine** or pick a custom version in **Renderer → Choose version…**. See the [engine manifest guide](docs/engine-manifest.md), [renderer-only example](docs/examples/renderer-dxmt.json) and [v1 schema](schemas/engine-manifest-v1.schema.json).

## Try a recipe

Choose **File → Import Recipe…** to review a JSON file. In **Settings → Recipes** you can also export built-in recipes. Saving a local override keeps the original available. Use **Review…** on the local copy to apply it to one environment. You can restore the built-in version from its own row.

See the [recipe guide](docs/recipe.md) for a [sample file](docs/examples/local-note.json), the [v1 schema](schemas/recipe-v1.schema.json), and CLI commands to validate and export recipes.

## Build and test from Terminal

Run these commands from the directory containing `Peat.xcodeproj`.

```sh
xcodebuild -project Peat.xcodeproj -scheme Peat -configuration Debug \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath DerivedData \
  -disableAutomaticPackageResolution build

xcodebuild -project Peat.xcodeproj -scheme Peat -configuration Debug \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath DerivedData \
  -disableAutomaticPackageResolution test
```

The standalone CLI is built beside the app. These commands create a fresh home, inspect the packaged data, and launch the development app using that same home.

```sh
export PEAT_HOME="$(mktemp -d "${TMPDIR:-/tmp}/peat.XXXXXXXX")"
products="$PWD/DerivedData/Build/Products/Debug"
"$products/peat" config
"$products/peat" engine list --bundled
"$products/peat" recipe show steam
open -n --env "PEAT_HOME=$PEAT_HOME" "$products/Peat Dev.app"
```

The CLI also supports independent downloads. These commands show the FEX build’s included modes and install the optional standalone Mullion renderer for modular Wine.

```sh
"$products/peat" renderer list --engine arm64-metalsharp17.0-r1
"$products/peat" renderer install mullion-0.5.1
"$products/peat" renderer list --engine x64-crossover26.3-r38
```

Use `"$products/peat" engine install --profile arm64-metalsharp17.0-r1` to download MetalSharp Wine with FEX, or `x64-metalsharp17.0-r1` for Rosetta. Use `"$products/peat" engine install` for the recommended modular Wine. Omit the home override for normal use with `unset PEAT_HOME`. If you install the CLI from Settings, the link points to the app so it can also use its bundled tools.

## Project repositories

| Repository | Contents |
| --- | --- |
| [Peat](https://github.com/MacPeat/Peat) | SwiftUI app, CLI, PeatKit, [local catalog](Packages/PeatCatalog) and tests |
| [peat-compatibility](https://github.com/MacPeat/peat-compatibility) | Game, launcher and tweak recipes, compatibility evidence and play reports |
| [peat-runtimes](https://github.com/MacPeat/peat-runtimes) | Runtime builders, patches, renderer workflows and Windows helper sources |

[PeatKit](Packages/PeatKit/Package.swift) resolves recipes against the installer sources, checksums and runtime profiles in `Packages/PeatCatalog`. The [Xcode lockfile](Peat.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved) pins external dependencies, including the compatibility data. Use [the contributor guide](CONTRIBUTING.md) for local overrides, advancing dependencies, running integration checks and archiving.

## Distribution and credits

Local archives use **Sign to Run Locally**. Maintainers can [publish a notarized build](CONTRIBUTING.md#publish-a-notarized-release) from GitHub Actions. Each release includes a ZIP of `Peat.app` and its SHA-256 checksum. Automatic updates remain disabled.

Peat is based on Highball by Gauthier Piarrette and its contributors. The app and CLI are [GPL-3.0](LICENSE). See [third-party components](Vendor/README.md) and [compatibility data licenses](https://github.com/MacPeat/peat-compatibility#data-licenses). Wine, DXMT, DXVK, Gcenx, Sikarugir, CodeWeavers and the wider Wine community make this work possible. Apple's Game Porting Toolkit components are downloaded separately after license acceptance.
