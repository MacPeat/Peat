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

Peat leaves Highball's settings and data alone. To test with a completely empty home, set `PEAT_HOME` to a fresh directory in the scheme’s **Run → Arguments → Environment Variables** or use the commands below. This override leaves the saved home unchanged.

## Choose an engine

In **New environment**, choose **Change…** to see installed engines and available downloads. For an existing environment, use **Environment settings → Advanced → Engine** and review the change before applying it. Every program in that environment uses the selected engine. Switching between Rosetta and native Apple silicon opens the form for a separate environment. Games, saves, settings and Steam sign-in stay in the original environment.

[Wine 11.0 from CrossOver 26.3](https://github.com/MacPeat/peat-runtimes/releases/tag/engine-wine-11.0-20261216T055418Z) is available as r36 with D3DMetal 4.0 beta 3 and r37 with D3DMetal 3. Both use the same Wine and x87sidecar downloads. These profiles are in the catalog and work with custom imports off.

The optional **Age of Empires IV** fix uses r36. For an isolated test, create a new environment with that profile and install the Steam game there. Applying the fix sets `HB_AOE4=1` and requests D3DMetal for that title. A mode you select in the game’s settings takes priority. D3DMetal still requires accepting Apple’s licence.

### Test a custom engine

Custom imports are off by default. In **Settings → Engine → Custom engines**, turn on **Allow custom engine imports** and read the trust warning. Only continue if you trust the developer. A custom engine runs native code with access to your files. Peat does not authenticate the publisher or provide Gatekeeper’s usual downloaded-app check.

Choose **Install from file…** for a local [manifest](docs/engine-manifest.md) or **Install from URL…** for a direct JSON link. Review the engine ID, architecture and component sources before you confirm. Each build needs a unique ID. Installing it leaves existing environments and the default engine alone. Select it when creating an environment or in **Environment settings → Advanced → Engine**. Turning imports off blocks new imports and leaves installed engines available.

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

Use `"$products/peat" engine install` for a headless first run. Omit the home override for normal use with `unset PEAT_HOME`. If you install the CLI from Settings, the link points to the app so it can also use its bundled tools.

## Project repositories

| Repository | Contents |
| --- | --- |
| [Peat](https://github.com/MacPeat/Peat) | Xcode project, SwiftUI app, CLI, shared PeatKit package and tests |
| [peat-compatibility](https://github.com/MacPeat/peat-compatibility) | Game, launcher and tweak recipes, compatibility evidence and play reports |
| [peat-catalog](https://github.com/MacPeat/peat-catalog) | Package URLs, checksums and runtime profiles |
| [peat-runtimes](https://github.com/MacPeat/peat-runtimes) | Runtime builders, patches, renderer workflows and Windows helper sources |

The shared [package](Packages/PeatKit/Package.swift) resolves recipes and profiles from SwiftPM resources. The [Xcode lockfile](Peat.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved) records the exact revisions. Use [the contributor guide](CONTRIBUTING.md) for local overrides, advancing dependencies, running integration checks and archiving.

## Distribution and credits

The default archive uses local signing. Peat has no published release or active update feed. A distribution build requires a Developer ID, a provisioning profile for the native Wine loader and notarization.

Peat is based on Highball by Gauthier Piarrette and its contributors. The app and CLI are [GPL-3.0](LICENSE). See [third-party components](Vendor/README.md) and [compatibility data licenses](https://github.com/MacPeat/peat-compatibility#data-licenses). Wine, DXMT, DXVK, Gcenx, Sikarugir, CodeWeavers and the wider Wine community make this work possible. Apple's Game Porting Toolkit components are downloaded separately after license acceptance.
