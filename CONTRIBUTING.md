# Contributing to Peat

## Choose a repository

- Report a game in [peat-compatibility](https://github.com/MacPeat/peat-compatibility/issues/new?template=report.yml). Include the engine, graphics mode and what you tried. A report can name a custom build.
- Send recipe edits to [peat-compatibility](https://github.com/MacPeat/peat-compatibility). Reference packages by ID and record the conditions of your test.
- Send new package sources and versioned runtime profiles to [peat-catalog](https://github.com/MacPeat/peat-catalog). Send Wine and renderer patches to [peat-runtimes](https://github.com/MacPeat/peat-runtimes).
- Work on Swift, the engine contract and the build integration here. Follow the [code of conduct](CODE_OF_CONDUCT.md). The code is GPL-3.0 and curated compatibility data is CC0.

The standalone Wine 10 fixes, x86_64 MoltenVK build, audio library and graphics shims are in [peat-runtimes/components](https://github.com/MacPeat/peat-runtimes/tree/main/components). Older profile notes refer to paths in that directory. The Wine loader, app helpers and engine smoke tests stay in Peat because they ship with or test the application.

## Work with data

Start with the [single-checkout build](README.md#build-from-a-single-checkout). To test unpublished changes, clone both data repositories next to this checkout and run these commands from the Peat directory.

```sh
git clone https://github.com/MacPeat/peat-catalog.git ../peat-catalog
git clone https://github.com/MacPeat/peat-compatibility.git ../peat-compatibility
python3 Scripts/prepare-data.py --local
swift test
.build/debug/highball recipe show steam
```

`--local` reads both working trees. `PEAT_LOCAL_DATA=1 Scripts/make-app.sh debug` bundles them. `Scripts/dev.sh` watches both siblings when present. Run `python3 Scripts/prepare-data.py` without flags to return to the pinned inputs.

## Promote a change

1. Publish new package or profile IDs in the catalog first. Keep the existing IDs available for older clients.
2. Update recipes that need the new IDs. Validate the active references in the compatibility repository, including any preview routes.
3. Set the appropriate commit IDs in [DataSources.json](DataSources.json). Run `python3 Scripts/prepare-data.py`. If a profile intentionally changed, use `--refresh-profiles` and review the resulting snapshots in `spike/`. Review removals by hand so a rollback profile cannot disappear silently.
4. Include the pin changes and any updated snapshots in one app PR. Run the following checks and include the results.

```sh
python3 Scripts/prepare-data.py
python3 -m unittest discover -s Scripts -p 'test_peat_data.py'
python3 Scripts/validate-engine-manifests.py
swift build
swift test
```

The manifest validator uses `jsonschema==4.25.1`. The [engine contract](docs/engine-manifest.md) and its [v0 schema](schemas/engine-manifest-v0.schema.json) live here alongside the Swift implementation.

**Automated verification** (`highball verify`): tests only games *you already installed*, one at a
time, exactly as a player launching them would — via Steam's own documented `-applaunch` flag. It
never touches the store, never installs anything, and skips anti-cheat titles by default. Keep it
that way: batch auto-installing or store automation is out of scope by policy, not oversight.
