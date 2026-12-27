# Peat recipes

A recipe is one JSON object. The [v1 schema](../schemas/recipe-v1.schema.json) describes shareable files, including the files in [peat-compatibility](https://github.com/MacPeat/peat-compatibility/tree/main/recipes). Peat resolves package and profile IDs against [the catalog in the app](../Packages/PeatCatalog). You can test [this example](examples/local-note.json) without installing any software.

## Renderer and engine versions

The recipe’s `gameRenderer` names a renderer, such as `d3dmetal`. Peat resolves its version against the selected engine. **Game settings → Renderer → Choose version…** overrides the version for that game. Choosing **Recipe** clears the override and restores the recipe’s renderer with the environment’s version. Engines with built-in graphics supply their own renderer versions.

For a 64-bit OpenXR game, `"gameRenderer": "metalvr"` selects [Mullion + MetalVR](metalvr.md) on **MetalSharp Wine + FEX** or **MetalSharp Wine + Rosetta**. The player starts the headset server separately. Applying the recipe never pairs a headset.

A recipe can request an engine build. A later revision of the same line can satisfy that request if it provides the required components. For example, the Age of Empires IV recipe names **CrossOver Wine + Rosetta** r36, and r38 supplies its graphics components through shared packages.

A recipe verified on a preview can use a compatible standard successor without enabling previews. For example, Microsoft Flight Simulator 2024 names **WineHQ Wine + FEX** r6. Peat offers r7 for a new setup and keeps an environment that already satisfies the original requirement.

## Try a local recipe

1. Open **Settings → Recipes**. Find the built-in recipe, open its **…** menu and choose **Export Recipe…**.
2. Edit the JSON. Keep the ID and kind to try a local version of that recipe. For Age of Empires IV, keep `age-of-empires-iv-anniversary-edition` and `game`.
3. Choose **File → Import Recipe…** or use **Import Recipe…** in the Recipes tab. Review the engine, required tweaks, steps, installer sources and JSON. When an ID matches, expand **Built-in JSON** to compare. Confirm that you trust the source and choose **Save Local Override**.
4. Choose **Review…** on the local copy. Pick an environment, check the selected route and choose **Apply Local Recipe**. This action can run installers, change files and update settings. An engine requirement must be satisfied by the environment you select.
5. To return to the shipped version, choose **Restore Built-In…** on the built-in row. Pick the same environment and choose **Apply Built-In**.

Importing or replacing a file runs no steps. Each environment keeps its applied revision until you apply a different one. Play never runs local files automatically. Restoring a recipe replaces the scoped variables and the recipe’s graphics choice. It cannot undo installations, registry edits or file changes. Removing the saved copy only deletes `$PEAT_HOME/recipes/<id>.json`. You can still restore the built-in recipe from its own row.

## Terminal

Use the `peat` executable built beside the app. Use the same Peat home in both. The [build instructions](../README.md#build-and-test-from-terminal) show how to isolate a test home.

```sh
id=age-of-empires-iv-anniversary-edition
peat recipe export "$id" > aoe4.json
peat recipe validate aoe4.json
peat recipe show aoe4.json
peat recipe list --local
```

`export` prints editable v1 JSON with installer package IDs. `show --json` prints the resolved execution plan, including installer URLs and checksums. `validate` only reads a file. `list`, `show`, `export` and `apply` use the built-in version of an ID by default. Pass `--local` to select an imported copy.

These examples **run** a recipe in an existing environment named `Games`. Choose the command for the version you want.

```sh
peat recipe apply Games ./aoe4.json   # reviewed file, without saving a copy
peat recipe apply Games "$id" --local # saved local recipe
peat recipe apply Games "$id"         # built-in recipe
```

## Authoring v1

| Field | Meaning |
| --- | --- |
| `schemaVersion` | Required integer `1`. An optional `$schema` helps editors and is never fetched by Peat. |
| `id` | Stable lowercase identifier of up to 128 characters. Use letters, digits, dots, underscores and hyphens, beginning with a letter or digit. |
| `kind` | `game`, `launcher` or `tweak`. A local override must keep the original kind. Use the compatibility entry ID for per-game settings. |
| `title`, `steps` | A nonempty title and 1–256 ordered steps. Use one of the step types below. |
| `requires` | Unique built-in launcher or tweak IDs. Missing tweaks run first. Launchers record where a game comes from. A dependency never selects a local file. |
| `engine`, `minMemoryGB` | Optional profile ID and memory guidance. An optional `previewRoute` supplies its own engine and steps for a game on that engine line. |
| `renderer`, `gameRenderer` | Environment default and game-only request, respectively. A player's explicit per-game choice wins. A route with `gameRenderer` cannot also include a `renderer` step. |
| `optIn`, `blocked`, `flaky` | Optional installation and availability metadata. Local imports always require explicit application. |
| `installedMarkers`, `knownIssues`, `lastVerified` | Optional installation evidence and compatibility history. Historical engine IDs can name retired builds. |

| Step type | Fields |
| --- | --- |
| `installer` | `package` from [installers.json](../Packages/PeatCatalog/packages/installers.json). Optional `arguments`, `label`, `slow`, `okExitCodes`, `note` and legacy `msi` annotation. The catalog controls the URL and checksum. |
| `winetricks` | `verbs` and optional `slow`. Use verb names without command-line flags. |
| `registry` | `key` starting with `HKCU\` or `HKLM\`, `name`, `data` and optional `valueType` (`REG_DWORD` or `REG_SZ`). |
| `environment` | `name`, `value` and optional `note`. Game recipes scope variables to the matching game. Peat reserves process and loader variables. |
| `renderer`, `sync`, `winver` | A field with the same name as the step changes that setting for the whole environment. |
| `file` | Relative `path` and text `contents`. `${user}` expands to the Mac short user name. |
| `copy` | Engine-relative `from` and drive C-relative `to`, with optional `asNative`. |
| `pin` | A `pin` object containing a UUID `id`, `name`, relative `path`, `arguments`, `environment` and optional `renderer`. |
| `dlloverride`, `framecap` | A string or integer `value`, respectively. |
| `dxvkconfig` | `exe` and a string-to-string `options` object. |
| `note` | A `text` instruction logged after the recipe runs. |

Peat rejects unknown fields, unsupported versions and files over 1 MiB. Local file, copy and pin destinations must stay under the selected environment’s drive C and cannot traverse symbolic links. A file that uses an unversioned older format is normalized on import. Older resolved installer steps are accepted only when they match an installer in the current catalog. New v1 files must use `package`.

Review the [security notes](../SECURITY.md) before applying files from other people. Schema validation cannot establish trust in an installer or predict a command’s effects.
