# Contributing to Peat

Open `Peat.xcodeproj` in Xcode 27 or later on macOS 27 Golden Gate. The shared **Peat** scheme builds the app and the standalone `peat` executable. **Product → Test** runs PeatTests, including a test-only executable that simulates Epic and GOG. The app build has no Run Script phases.

The project uses Xcode 27's [JSON project format](https://developer.apple.com/documentation/xcode/updating-your-xcode-project-configuration-file-format). Xcode picks up files in the synchronized app, test and helper source folders. Use project settings or edit `Peat.xcodeproj/project.xcproj` directly. There is no project generator.

Swift targets build in Swift 6 language mode with complete concurrency checking. Keep UI updates on the main actor. Background work should take immutable inputs and return values to the view. PeatKit uses `Synchronization.Mutex` for synchronous state shared with subprocess and socket callbacks.

## Where to make changes

For an introduction to how Wine, renderers, the catalog and Windows environments fit together, read [How Peat’s runtime system works today](docs/runtime-architecture.md).

- `Peat/App` contains the SwiftUI views. The Loch palette, typography and shared controls live in `Peat/App/PeatTheme.swift`. The Highland backdrop and adaptive accent colors live in `Peat/Resources/Assets.xcassets`.
- Edit `Peat/Resources/PeatIcon.icon` in Icon Composer. Xcode compiles it as the system icon for Peat and Peat Dev. Onboarding uses that same icon. Check the peat texture and the P in Default, Dark, Clear and Tinted appearances. Refresh the standalone `AppIcon.icns` and the PNGs in `Peat/Resources`, `.github/assets` and `docs` when the artwork changes. The READMEs and launcher shortcuts use `AppIcon.png`.
- [`Packages/PeatCatalog`](Packages/PeatCatalog) holds installer sources, checksums, renderer releases and engine profiles. Edit it directly in Peat.
- `Packages/PeatKit` contains reusable Swift code and CLI commands. Use [the string catalog](docs/Localization.md) for translations.
- `Config` holds shared Debug and Release settings. Peat Dev and Peat have separate identifiers, preferences, data directories, URL handlers and CLI links.
- `WineLoader` and `Vendor/cabextract` build as native helper targets. Xcode embeds them in `Contents/Helpers`. See [helper provenance](Vendor/README.md).
- [peat-compatibility](https://github.com/MacPeat/peat-compatibility) owns game results and recipes. [peat-runtimes](https://github.com/MacPeat/peat-runtimes) owns runtime and Windows helper builds.
- Keep player instructions in [peat-website](https://github.com/MacPeat/peat-website/tree/main/content). When a feature changes how people use Peat, link the guide update from the app pull request. The READMEs link to the guides and GitHub Releases. Build instructions, specifications and [import verification](docs/crossover-import.md) live here.

## Try a data change

To try one recipe, use **Settings → Recipes** or `peat recipe export <id>`. Edit the JSON and check it with `peat recipe validate <file.json>`. See the [recipe guide](docs/recipe.md) and [v1 schema](schemas/recipe-v1.schema.json). Keep the schema, PeatKit validator and compatibility checks in sync when changing the format.

For a catalog change, edit `Packages/PeatCatalog/catalog.json`, `packages/` or `profiles/`. Run `swift test --package-path Packages/PeatCatalog` and build Peat. The app and its catalog ship together. Keep old package and profile IDs available for existing environments.

For unpublished compatibility changes, clone `peat-compatibility` and drag it into the Xcode project navigator as a [local package override](https://developer.apple.com/documentation/xcode/editing-a-package-dependency-as-a-local-package). Keep the original folder name. Remove the local reference after testing and leave its files on disk. Keep personal paths out of the project and lockfile.

If a recipe needs a new package or profile ID, land the catalog change in Peat first. Then release the compatibility package, update its minimum in `Packages/PeatKit/Package.swift` as needed and review the shared `Package.resolved` diff. Run the tests and bundle checks below.

SwiftPM copies the resource directories. `BundledData` joins profile components and installer steps in memory, checks active and preview routes, and retains descriptive history. Export the same JSON the app consumes with `peat engine manifest [profile]` and `peat recipe show --json <id>`. Use `peat recipe list --kind launcher` to see launcher IDs. See [the engine manifest contract](docs/engine-manifest.md).

### Choose a graphics mode for one game

Set `gameRenderer` on a `"kind": "game"` recipe whose `id` matches the game record. Pick a mode the selected profile supports (`dxmt`, `d3dmetal`, `dxvk`, `vkd3d` or `wined3d`). A one-time launch choice takes precedence, followed by the player's **Mode for this game** setting, then the recipe. A game with `nativeVulkan` set to `true` ignores this field. Reapply the recipe without `gameRenderer` to clear its choice.

The top-level `renderer` suggests an environment default. Omit the `renderer` step for a game-only recipe because that step changes the entire environment.

## Verify a build

Follow the [Terminal instructions](README.md#build-and-test-from-terminal) first. These checks use a different temporary home for each run. Set `PEAT_APP` to an absolute app path to check a different Xcode product.

```sh
Scripts/check-bundle.sh
Scripts/upgrade-smoke.sh
```

`Scripts/firstrun-smoke.sh` downloads the default engine. `Scripts/e2e-install.sh` also boots Wine and tests a real Visual C++ installation. Its optional `--with-dotnet48` flag exercises Winetricks. These networked checks require Rosetta. The main test suite uses local fixtures and skips environment-specific probes when their prerequisites are unavailable.

### GitHub Actions

[CI](.github/workflows/ci.yml) runs `build-test` on every pull request and push to `main`. The [rule for `main`](https://github.com/MacPeat/Peat/rules/30146179) requires this check to pass before merging. The optional [Installation checks workflow](.github/workflows/nightly-e2e.yml) tests a fresh install on pull requests that touch the packaged CLI, its dependencies, the catalog or the install scripts.

Daily and manual runs reuse the build for `Scripts/e2e-canary.sh`, which downloads each component in the default engine profile without using the installer cache and checks its SHA-256. Saturday's run includes .NET Framework 4.8. To run the checks on demand, select **Actions → Installation checks → Run workflow** and enable `dotnet48` if needed.

## Archive

Select **Product → Archive** or run the following command.

```sh
xcodebuild -project Peat.xcodeproj -scheme Peat -configuration Release \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath DerivedData \
  -disableAutomaticPackageResolution -archivePath "$PWD/DerivedData/Peat.xcarchive" archive
PEAT_APP="$PWD/DerivedData/Peat.xcarchive/Products/Applications/Peat.app" Scripts/check-bundle.sh
```

The archive contains one application. Local builds use **Sign to Run Locally**. They have no team ID, so hardened library validation would prevent loading Sparkle. These archives are for development only.

For a manual Developer ID archive in Xcode, copy `Config/Signing.xcconfig.example` to the ignored `Config/Signing.xcconfig`, configure your team and the matching WineLoader profile, and keep hardened runtime enabled. The native arm64 engine requires Apple's cross-architecture entitlement on that helper. The archive command above does not submit or publish anything.

Release builds use Sparkle. Peat Dev disables the updater. [Peat/Info.plist](Peat/Info.plist) contains the public key and the stable feed URL. Sparkle asks about automatic updates on the second launch. Users can change their choice in **Settings → General → Peat updates**.

Xcode uses the [shared package lockfile in CI](https://developer.apple.com/documentation/xcode/building-swift-packages-or-apps-that-use-them-in-continuous-integration-workflows). See Apple's [build configuration files](https://developer.apple.com/documentation/xcode/adding-a-build-configuration-file-to-your-project) and [distribution guide](https://developer.apple.com/documentation/xcode/distributing-your-app-for-beta-testing-and-releases).

## Publish a notarized release

1. Set `MARKETING_VERSION` in [Config/Base.xcconfig](Config/Base.xcconfig) to the next `major.minor.patch` version. In Xcode, edit **Config → Base.xcconfig** so Peat Dev, Peat and WineLoader all inherit the change. Run `Scripts/release-version.sh` to print the version.
2. Merge that change and any `docs/release-notes/<version>.md` into `main`. Leave `v<version>` free for the workflow to create.
3. Open [Publish notarized release](https://github.com/MacPeat/Peat/actions/workflows/release.yml) and choose **Run workflow** on `main`. This publishes the release on a [GitHub-hosted Xcode 27 runner](https://docs.github.com/en/actions/reference/runners/github-hosted-runners). No version input is needed.

The equivalent Terminal command is `gh workflow run release.yml --repo MacPeat/Peat --ref main`.

Both paths require the current GitHub `main` commit, an unused tag and a version newer than the latest Sparkle update. The local backup uses the last published build number plus one. Actions uses its run number or that same minimum, whichever is higher. Xcode’s `MARKETING_VERSION` remains the user-facing version.

### Local backup

Run `Scripts/release.sh verify` for a clean, ad hoc archive and bundle check. It builds the current commit in a temporary directory, ignores uncommitted changes and uses no release credentials. Running the script without arguments also selects `verify`.

If GitHub's Mac runners are unavailable, cancel any pending release for this version first. On an Apple silicon Mac with Xcode 27, install the matching Developer ID Application identity and WineLoader provisioning profile in Xcode. Sign in to GitHub CLI with publish access. The login Keychain must contain the existing `MacPeat` Sparkle key. If multiple WineLoader profiles are installed, set `PEAT_WINELOADER_UUID` to select one.

Apple’s [notarization profile](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow) is a named Keychain entry for `notarytool`. The first interactive local publish offers to create it. To set it up in advance, run `xcrun notarytool store-credentials MacPeat` in Terminal and follow Apple’s prompts. Use an App Store Connect API key or your Apple ID, team ID and an app-specific password. To reuse a saved profile, set `PEAT_NOTARY_PROFILE` to its name. GitHub Actions uses its own secrets.

From an up-to-date `main` checkout, run `Scripts/release.sh publish` to **sign, notarize and publish**. This command uses your Mac directly. It shares the release checks and uploads below with GitHub Actions. macOS may ask for Keychain access when Sparkle signs and verifies the update.

### GitHub setup

In [Settings → Environments → release](https://github.com/MacPeat/Peat/settings/environments), allow deployments only from the `main` branch. Add these **environment secrets**. Use the same Apple Developer team throughout.

| Secret | Value |
| --- | --- |
| `DEVELOPER_ID_P12` | Base64 of the Developer ID Application certificate and private key exported together from Keychain Access as a password-protected `.p12` |
| `P12_PASSWORD` | Password used for that export |
| `WINELOADER_PROFILE` | Base64 of a Developer ID provisioning profile for `de.himbeles.Peat.WineLoader` with Apple's `com.apple.developer.cross-architecture-support` entitlement |
| `NOTARY_KEY` | Complete text of the App Store Connect API key (`.p8`), including both header and footer |
| `NOTARY_KEY_ID` | API key ID |
| `NOTARY_ISSUER_ID` | Issuer ID for a team API key. Omit for an individual key. |
| `SPARKLE_PRIVATE_KEY` | The unmodified text exported by Sparkle's `generate_keys -x` for the `MacPeat` account. Only the appcast step uses it. |

These macOS commands upload the three files directly to GitHub. Replace the filenames with your own paths. Enter the password and IDs in the environment settings.

```sh
base64 -i DeveloperID.p12 | gh secret set DEVELOPER_ID_P12 --repo MacPeat/Peat --env release
base64 -i WineLoader.provisionprofile | gh secret set WINELOADER_PROFILE --repo MacPeat/Peat --env release
gh secret set NOTARY_KEY --repo MacPeat/Peat --env release < AuthKey.p8
```

### Sparkle signing key

The private key is in the maintainer's login Keychain under the `MacPeat` account. Keep an encrypted backup separate from GitHub. All releases must use the same key unless you plan a [key rotation](https://sparkle-project.org/documentation/). Never commit the exported key or print it in a build log.

After building Peat with `-derivedDataPath DerivedData`, use the pinned Sparkle tools to restore the GitHub secret from that Keychain if necessary. This checks the public key before uploading the private key.

```sh
(
  set -eu
  umask 077
  keys=DerivedData/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_keys
  test "$("$keys" --account MacPeat -p)" = "$(plutil -extract SUPublicEDKey raw -o - Peat/Info.plist)"
  private=$(mktemp -d)
  trap 'rm -f "$private/ed-key" && rmdir "$private"' EXIT
  "$keys" --account MacPeat -x "$private/ed-key"
  gh secret set SPARKLE_PRIVATE_KEY --repo MacPeat/Peat --env release < "$private/ed-key"
)
```

### What gets published

Xcode archives and exports the signed app. The workflow verifies the helper signatures and WineLoader entitlement, then [submits the app to Apple](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow). After acceptance it staples the ticket to `Peat.app`, rebuilds the ZIP and checks the extracted app with Gatekeeper.

[Sparkle](https://sparkle-project.org/documentation/publishing/) signs the final ZIP and the stable feed. The workflow checks both signatures, the download URL, the version and the build number before publishing `Peat-<version>.zip`, `Peat-<version>.zip.sha256` and `appcast.xml` together on [GitHub Releases](https://github.com/MacPeat/Peat/releases). Keep `appcast.xml` on every release marked **Latest**. Edits after generation invalidate the feed signature.

Write player-facing notes in `docs/release-notes/<version>.md` before publishing. GitHub displays the notes and Sparkle embeds them in the signed feed. If the file is absent or empty, GitHub generates notes for the release page only.
