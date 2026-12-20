# Contributing to Peat

Open `Peat.xcodeproj` in Xcode 27 or later on macOS 27 Golden Gate. The shared **Peat** scheme builds the app and the standalone `peat` executable. **Product → Test** runs PeatTests, including a test-only executable that simulates Epic and GOG. The app build has no Run Script phases.

The project uses Xcode 27's [JSON project format](https://developer.apple.com/documentation/xcode/updating-your-xcode-project-configuration-file-format). Xcode picks up files in the synchronized app, test and helper source folders. Use project settings or edit `Peat.xcodeproj/project.xcproj` directly. There is no project generator.

Swift targets build in Swift 6 language mode with complete concurrency checking. Keep UI updates on the main actor. Background work should take immutable inputs and return values to the view. PeatKit uses `Synchronization.Mutex` for synchronous state shared with subprocess and socket callbacks.

## Where to make changes

- `Peat/App` contains the SwiftUI views. Edit the ruby palette in `Peat/Resources/Assets.xcassets` and `Peat/App/PeatTheme.swift`. The layered icon lives in `AppIcon.icon`. The PNG is the in-app image.
- `Packages/PeatKit` contains reusable Swift code and CLI commands. Use [the string catalog](docs/Localization.md) for translations.
- `Config` holds shared Debug and Release settings. Peat Dev and Peat have separate identifiers, preferences, data directories, URL handlers and CLI links.
- `WineLoader` and `Vendor/cabextract` build as native helper targets. Xcode embeds them in `Contents/Helpers`. See [helper provenance](Vendor/README.md).
- [peat-compatibility](https://github.com/MacPeat/peat-compatibility) owns game results and recipes. [peat-catalog](https://github.com/MacPeat/peat-catalog) owns installer packages and engine profiles. [peat-runtimes](https://github.com/MacPeat/peat-runtimes) owns runtime and Windows helper builds.

## Try a data change

To test unpublished changes, clone only the package you need. Drag its local folder into the Xcode project navigator as a [local package override](https://developer.apple.com/documentation/xcode/editing-a-package-dependency-as-a-local-package). Keep the original folder name. Remove the local reference after testing and leave its files on disk. Keep personal paths out of the project and lockfile.

To publish a coordinated change, release new catalog IDs first, then the compatibility package referencing them. In Xcode update the affected dependency versions, review the shared `Package.resolved` diff, and run both tests and the bundle checks below. Update the version requirements in `Packages/PeatKit/Package.swift` when the minimum compatible release changes. Leave previous IDs available for older clients.

SwiftPM copies the resource directories. `BundledData` joins profile components and installer steps in memory, checks active and preview routes, and retains descriptive history. Export the same JSON the app consumes with `peat engine manifest [profile]` and `peat recipe show --json <id>`. Use `peat recipe list --kind launcher` to see launcher IDs. See [the engine manifest contract](docs/engine-manifest.md).

### Choose a graphics mode for one game

Set `gameRenderer` on a `"kind": "game"` recipe whose `id` matches the game record. Pick a mode the selected profile supports (`dxmt`, `d3dmetal`, `dxvk`, `vkd3d` or `wined3d`). A one-time launch choice takes precedence, followed by the player's **Mode for this game** setting, then the recipe. A game with `nativeVulkan` set to `true` ignores this field. Reapply the recipe without `gameRenderer` to clear its choice.

The top-level `renderer` suggests an environment default. Omit the `renderer` step for a game-only fix because that step changes the entire environment.

## Verify a build

Follow the [Terminal instructions](README.md#build-and-test-from-terminal) first. These checks use a different temporary home for each run. Set `PEAT_APP` to an absolute app path to check a different Xcode product.

```sh
Scripts/check-bundle.sh
Scripts/upgrade-smoke.sh
```

`Scripts/firstrun-smoke.sh` downloads the default engine. `Scripts/e2e-install.sh` also boots Wine and tests a real Visual C++ installation. Its optional `--with-dotnet48` flag exercises Winetricks. These networked checks require Rosetta. The main test suite uses local fixtures and skips environment-specific probes when their prerequisites are unavailable.

## Archive

Select **Product → Archive** or run the following command.

```sh
xcodebuild -project Peat.xcodeproj -scheme Peat -configuration Release \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath DerivedData \
  -disableAutomaticPackageResolution -archivePath "$PWD/DerivedData/Peat.xcarchive" archive
PEAT_APP="$PWD/DerivedData/Peat.xcarchive/Products/Applications/Peat.app" Scripts/check-bundle.sh
```

The archive contains one application. Local builds use **Sign to Run Locally**. They have no team ID, so hardened library validation would prevent loading Sparkle. These archives are for development only.

For a Developer ID archive, copy `Config/Signing.xcconfig.example` to the ignored `Config/Signing.xcconfig`, configure your team and the matching WineLoader profile, and keep hardened runtime enabled. The native arm64 engine requires Apple's cross-architecture entitlement on that helper. Local builds omit the restricted entitlement. Check the actual signatures and entitlements in the archive and use Xcode Organizer for Developer ID distribution and notarization. The build never submits or publishes anything.

Sparkle stays inactive until a Release build supplies Peat's own HTTPS `SUFeedURL` and `SUPublicEDKey`. Keep private keys and provisioning credentials out of Git.

Xcode uses the [shared package lockfile in CI](https://developer.apple.com/documentation/xcode/building-swift-packages-or-apps-that-use-them-in-continuous-integration-workflows). See Apple's [build configuration files](https://developer.apple.com/documentation/xcode/adding-a-build-configuration-file-to-your-project) and [distribution guide](https://developer.apple.com/documentation/xcode/distributing-your-app-for-beta-testing-and-releases).
