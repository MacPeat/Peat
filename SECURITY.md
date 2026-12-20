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

## Custom engines

Settings imports are disabled by default. An imported engine contains native Mac code that runs with your account’s access. Peat checks the component hashes supplied by the manifest author, removes quarantine attributes during engine setup and does not verify the author’s identity. You do not get Gatekeeper’s usual downloaded-app check for these components. Verify the developer and download locations independently before enabling imports. Prefer HTTPS.

The Settings switch only controls new imports from the graphical interface. The terminal command `peat engine install <manifest>` remains an explicit installation path. Switching imports off leaves any engines already installed on disk. Switch away from an unwanted engine in each environment, then remove the unused engine in **Settings → Engine**.

## Builds and updates

Local builds and archives use ad hoc signing. No automatic update feed is configured in this repository. A distribution build requires its own signing credentials, notarization and a matching provisioning profile for the cross-architecture Wine loader. See [the archive instructions](CONTRIBUTING.md#archive).
