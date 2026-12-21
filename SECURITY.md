# Reporting a security issue in Peat

Use [Peat's security page](https://github.com/MacPeat/Peat/security) to contact the maintainers privately when reporting is available. If that option is unavailable, request a private channel without posting exploit details. Include the affected build, macOS version, relevant engine profile and a minimal reproduction. Remove account data, keys and tokens from logs.

## What to trust

Peat runs Windows programs with Wine outside the macOS App Sandbox. A bottle separates configuration and installed files. Programs can still access files and devices available to your macOS account. Only run software you trust.

- Peat ships [catalog data](Packages/PeatCatalog) from the same commit as the app. The [Xcode lockfile](Peat.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved) pins the external compatibility data. Review changes to the catalog, lockfile and any custom manifests.
- The installer checks engine component hashes before extraction. A checksum confirms a match to the selected manifest. The source of that manifest matters.
- Some third-party installers use rolling URLs without a fixed checksum. These are marked explicitly in the [installer catalog](Packages/PeatCatalog/packages/installers.json).
- Store sign-ins and saved credentials are sensitive. Check logs and compatibility reports before sharing them publicly. [Discord sharing](docs/discord-presence.md) is optional.

## Local recipes

Importing saves a reviewed JSON file in the current Peat home. Applying it can run Windows installers or Winetricks, change files and registry values, or affect future launches. Review the actual steps and installer sources before applying. The CLI runs a file or a saved local copy when explicitly requested, without a confirmation dialog.

The [recipe format](docs/recipe.md) uses bundled installer IDs. A recipe cannot supply its own download URL or checksum. Built-ins remain available independently of local copies. Reapplying one cannot reverse arbitrary changes made by another installer.

## Custom engine manifests

One [engine manifest](docs/engine-manifest.md) can install Wine and shared renderers. Both can run native Mac code with your account’s access. Peat verifies the archive hashes supplied by the manifest author. It does not authenticate the publisher. Engine setup removes quarantine attributes and these packages do not get Gatekeeper’s usual downloaded-app check. Verify the developer and download locations independently before enabling imports.

The **Allow custom engine manifests** switch in **Settings → Engines** covers both kinds of imports and starts off, including after an upgrade from engine-only permission. Disabling it cancels pending imports and leaves installed builds available. In the CLI, `peat engine install <manifest> --trust` authorizes one import. Existing local v0 engine files still work without the flag. Choose HTTPS for manifests and archives.

## Highball libraries

Only import a library you trust. Both modes include Windows programs, launch arguments, environment variables, registry entries and saved launcher sign-ins. Peat reads the source to prepare the review, installs missing Wine builds from Peat’s catalog and keeps its store account files separate. The importer leaves Highball’s Mac tools, engines and app tokens in place.

An APFS copy isolates changes inside the copied Windows environment. Existing links to external drives and Mac folders still point to those files. A live link shares the entire Windows prefix, including changes to sessions, updates and uninstalls. Quit the other app before using a linked environment.

## Builds and updates

Local builds and archives use ad hoc signing. No automatic update feed is configured in this repository. A distribution build requires its own signing credentials, notarization and a matching provisioning profile for the cross-architecture Wine loader. See [the archive instructions](CONTRIBUTING.md#archive).
