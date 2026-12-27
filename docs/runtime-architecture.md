# How Peat’s runtime system works today

The most important thing to understand is that **Peat ships with the instructions for assembling its engines. The actual engines and graphics components are downloaded separately.**

This allows Peat to support several Wine versions, share components between them, update individual pieces and keep older configurations working.

There are several layers involved. Let's start with what actually runs on a player's Mac and work backwards to how we maintain it.

## 1. What makes up a Windows environment?

When someone creates a Windows environment in Peat, three main things come together.

| Concept | What it does | Example |
|---|---|---|
| **Environment** | Contains the virtual Windows installation, registry, installed applications and settings. Internally called a *bottle*. | A Steam environment |
| **Wine engine** | Provides the Windows compatibility layer and everything Wine needs to operate on macOS. | CrossOver Wine + Rosetta |
| **Renderer** | Handles graphics translation so Windows games can use the Mac's graphics capabilities. | DXMT, DXVK, D3DMetal |

Engine names pair the Wine distribution with the CPU translator. **MetalSharp Wine + FEX** and **MetalSharp Wine + Rosetta** are separate choices. The version picker stays within the selected combination.

An environment remembers which engine it uses and which renderer it prefers. Individual games can also have their own renderer settings.

Multiple environments can use the same installed engine. Multiple engines can use the same installed renderer.

This is why downloading a new engine, changing an environment's engine and changing a game's renderer are three separate operations.

## 2. Where everything lives

There are three main repositories involved.

| Repository | Responsibility |
|---|---|
| [peat-runtimes](https://github.com/MacPeat/peat-runtimes) | Building Wine, support libraries, graphics components and patches |
| [Peat](https://github.com/MacPeat/Peat) | Maintaining the catalog, deciding which components work together, downloading them and running games |
| [peat-compatibility](https://github.com/MacPeat/peat-compatibility) | Game-specific [recipes](recipe.md), compatibility information and play reports |

The catalog used to have its own repository, `peat-catalog`. That repository is now retired. The active catalog lives directly inside the Peat repository.

The relationship looks like this.

```text
peat-runtimes                Other component publishers
      │                                  │
      └──────── Published downloads ─────┘
                         │
                         ▼
                 Peat Catalog
          Which files belong together?
          Which versions are available?
          Which versions are recommended?
                         │
                         ▼
                    Peat app ◄──── peat-compatibility
                         │            Game recipes
                         ▼
              Player's installation
```

Let's look at each of these layers in more detail.

## 3. What `peat-runtimes` does

This repository is responsible for producing downloadable software components.

Wine itself comes from upstream projects. Peat uses different Wine distributions and applies additional fixes where necessary.

For example, **CrossOver Wine + Rosetta** uses Wine built from CodeWeavers' published CrossOver sources, with additional patches.

### What goes into a build?

There are three main ingredients.

- **Source references** identify the exact upstream versions or commits to use, including download locations and checksums.
- **Patches** contain modifications that address compatibility problems or add functionality.
- **Build scripts and workflows** describe how to compile, assemble and test the resulting software.

These are organised around individual components.

| Component | Purpose | Build configuration |
|---|---|---|
| CrossOver Wine + Rosetta | Wine 11 compatibility layer | `inputs.json`, `patches/` |
| Shared runtime | Support libraries for Wine | `shared-runtime/` |
| DXMT | Direct3D translation to Metal | `shared-dxmt/` |
| DXVK and D9VK | Direct3D translation through Vulkan | `shared-dxvk/` |
| x87sidecar | Helper for older Intel floating-point instructions | `x87sidecar/` |
| WineHQ Wine + FEX | Apple silicon Wine and processor translation | `inputs-arm64.json`, `fex/` |
| Sikarugir Wine + Rosetta | Additional fixes for Wine 10 | `components/` |

Each has its own build requirements and corresponding automation.

### Building and publishing

A build workflow produces files that can be downloaded and tested. These temporary outputs are called *artifacts* in GitHub Actions.

A tested build can then be published as a versioned GitHub Release.

For example, the current shared runtime is published as [shared-runtime-x86_64-v1](https://github.com/MacPeat/peat-runtimes/releases/tag/shared-runtime-x86_64-v1).

Its downloadable archive contains libraries such as FFmpeg, GStreamer, FreeType and SDL that Wine expects to find on the Mac.

**Publishing this release alone changes nothing for Peat users.** Peat still needs to know about the new files, where to install them and which engines should use them.

That is the catalog's responsibility.

## 4. How the catalog works

The catalog lives in [Packages/PeatCatalog](../Packages/PeatCatalog/README.md) inside Peat.

It consists primarily of JSON files organised into three main areas.

```text
PeatCatalog/
├── catalog.json
├── packages/
│   ├── wine.json
│   ├── runtime.json
│   ├── dxmt.json
│   ├── dxvk.json
│   ├── x87sidecar.json
│   └── ...
└── profiles/
    ├── x64-crossover26.3-r40.json
    ├── x64-sikarugir10.0_6-r33.json
    ├── arm64-metalsharp17.0-r1.json
    └── ...
```

These represent three different levels of information.

### A. Packages — What can we download?

A package describes an individual component and how to install it.

For example, the current shared runtime has an entry in [`packages/runtime.json`](../Packages/PeatCatalog/packages/runtime.json).

Simplified slightly, it looks like this.

```json
"2719268fdd01": {
  "version": "Peat shared runtime 1 (x86_64)",
  "url": "https://github.com/.../peat-runtime-x86_64-v1.tar.xz",
  "sha256": "2719268fdd015a3721bda0ab9c64833e...",
  "size": 24297268,
  "extract": {
    "subpath": "frameworks",
    "into": "frameworks"
  }
}
```

This tells Peat how to download and install the package.

- Where to download the archive.
- How large it should be.
- How to verify its contents using a checksum.
- Which part of the archive to extract.
- Where to place it inside the engine.

The identifier `2719268fdd01` comes from the first twelve characters of the archive's SHA-256 checksum. Peat uses these short identifiers to reference packages throughout the catalog.

The full checksum verifies the downloaded file.

### B. Profiles — Which components form an engine?

A profile describes one specific engine configuration.

For example, the current **CrossOver Wine + Rosetta** profile is [x64-crossover26.3-r40.json](../Packages/PeatCatalog/profiles/x64-crossover26.3-r40.json).

Its component selection looks like this.

```json
"packages": {
  "moltenvk": "662d7c064ad5",
  "runtime": "2719268fdd01",
  "wine": "489dad889343",
  "winetricks": "f35c29737ca0",
  "nvapi-stub": "cbda8aeee87e",
  "audiobuf": "617b8feb3651-2",
  "x87sidecar": "fb439f6eeeb8"
}
```

Each entry points to a record in the corresponding package file.

For instance, `wine` refers to an entry in [`packages/wine.json`](../Packages/PeatCatalog/packages/wine.json), while `runtime` refers to an entry in [`packages/runtime.json`](../Packages/PeatCatalog/packages/runtime.json).

The profile also describes how the engine runs.

- Minimum macOS version.
- CPU architecture and Rosetta requirements.
- Environment variables.
- Application-specific defaults.
- Information about how Wine and graphics are organised.

Together, these describe a complete, reproducible engine installation.

### What does r40 mean?

The profile `x64-crossover26.3-r40` combines several independent versions.

| Version | Meaning |
|---|---|
| `x64` | The engine's processor architecture |
| `26.3` | The CrossOver source release |
| `11.0` | The underlying Wine version |
| `r40` | Peat's revision of this particular engine configuration |

Peat can increment the profile revision while keeping the exact same Wine binary.

When Peat introduced the shared runtime, **CrossOver Wine + Rosetta** and **Sikarugir Wine + Rosetta** both received new revisions. Compare the package identifiers below to see how the support libraries changed. The subsequent r40 release for **CrossOver Wine + Rosetta** also changed the Wine build.

<details>
<summary>Before the shared runtime</summary>

```text
CrossOver Wine + Rosetta r38 ──┬──► Wine 11.0           7ba27a50b555
                               │
                               ├──► Shared libraries    9fa15479e7ff-3
                               │    Template 1.0.11
                               │
Sikarugir Wine + Rosetta r32 ──┴──► Wine 10.0           9da7ee0cbf38
```

</details>

<details open>
<summary>First profiles with the shared runtime</summary>

```text
CrossOver Wine + Rosetta r39 ──┬──► Wine 11.0           7ba27a50b555
                               │
                               ├──► Shared libraries    2719268fdd01
                               │    Peat runtime v1
                               │
Sikarugir Wine + Rosetta r33 ──┴──► Wine 10.0           9da7ee0cbf38
```

</details>

Both engines now use the same support archive. Peat can cache that download once and extract its libraries into each engine installation.

This also illustrates why the word **runtime** can be confusing. We use it broadly for the entire collection of software needed to run Windows games, while the catalog also has a specific package called `runtime` containing just the shared support libraries.

### C. The catalog index — What should Peat offer?

The central [catalog.json](../Packages/PeatCatalog/catalog.json) file brings everything together.

It defines what Peat offers to players.

- Which engine families appear in the interface.
- Which profiles are current for each family.
- Which engine is the default.
- Which graphics components are available.
- Which graphics releases are compatible with which Wine builds.
- Which older downloads are retained exclusively for existing installations.

For example, the default **CrossOver Wine + Rosetta** uses profile `x64-crossover26.3-r40`.

Earlier profiles remain in the catalog because existing environments, recipes and saved configurations can still reference them.

The index determines what Peat recommends today.

## 5. How renderers fit into this

Graphics are one of the more complicated parts because Peat supports different ways of packaging them.

### CrossOver Wine + Rosetta and Sikarugir Wine + Rosetta

These use modular graphics packages. Peat can install and update their renderers independently of Wine.

A renderer entry in `catalog.json` looks approximately like this.

```json
"dxmt-331c552": {
  "renderer": "dxmt",
  "version": "331c552",
  "arch": "x86_64",
  "wine": [
    "9da7ee0cbf38",
    "7ba27a50b555",
    "489dad889343"
  ],
  "packages": {
    "dxmt": "89e731b81cc1"
  },
  "standard": true
}
```

There are several concepts here.

**Renderer type** is the graphics technology the player selects, such as DXMT.

**Renderer version** identifies a particular build of that technology.

**Compatibility** specifies which exact Wine archives and processor architectures can use that release.

**Standard** identifies the normally recommended build of that renderer for compatible engines.

When a compatible DXMT build becomes available, the player can review it for a single game or an environment. They can also choose an older version and keep using it.

An important detail is that `standard` applies within a renderer type. Recommending a newer DXVK release does not switch a player from DXMT to DXVK.

### Engines with their own graphics components

**MetalSharp Wine + FEX** and **MetalSharp Wine + Rosetta** include their graphics components inside the signed Wine applications.

**WineHQ Wine + FEX** r7 installs its graphics components alongside the engine. Its MoltenVK configuration is available to everyone. The KosmicKrisp variant remains in preview.

Peat therefore has to understand several runtime layouts.

| Engine | Graphics organisation |
|---|---|
| CrossOver Wine + Rosetta | Independently installed shared renderers |
| Sikarugir Wine + Rosetta | Independently installed shared renderers |
| MetalSharp Wine + FEX | Graphics included in the signed Wine application |
| MetalSharp Wine + Rosetta | Graphics included in the signed Wine application |
| WineHQ Wine + FEX | Graphics components installed with the engine |
| Historical Highball engines | Original engine-specific layouts |

The Swift code in [`RuntimeAdapter`](../Packages/PeatKit/Sources/PeatRuntimes/RuntimeAdapter.swift) is responsible for understanding these differences.

## 6. How Peat turns the catalog into a working installation

The catalog is bundled with the application through Swift Package Manager. The app and command-line interface consume the same catalog data.

When Peat starts, it reads the catalog and resolves the package references.

```text
Profile
   │
   ├── Wine package reference ──────► Download information
   ├── Runtime package reference ───► Download information
   └── Other package references ────► Download information
                  │
                  ▼
           Engine manifest
                  │
                  ▼
        Download and verification
                  │
                  ▼
          Installed engine
```

A [**manifest**](engine-manifest.md) is the expanded description of an engine. It contains the actual component information needed for installation, with the short catalog references resolved.

Several parts of Peat's Swift code participate in this.

| Swift component | Responsibility |
|---|---|
| `BundledData` | Reads the catalog, resolves references and validates the resulting data |
| `RuntimeAdapter` | Understands how each type of runtime is organised |
| `RendererResolver` | Determines which renderer releases are compatible and which version to use |
| `PackageStore` | Downloads, caches and verifies archives |
| `EngineStore` | Assembles and manages installed engines |
| `RendererStore` | Installs and manages shared graphics packages |
| `BottleStore` | Creates and manages Windows environments |

These live under [Packages/PeatKit/Sources](../Packages/PeatKit/Sources).

On the player's Mac, the resulting data is organised approximately like this.

```text
Peat/
├── downloads/     Cached component archives
├── engines/       Assembled Wine installations
├── renderers/     Independently installed renderers
├── bottles/       Windows environments and applications
└── logs/
```

This separation is what allows someone to install another Wine engine without reinstalling their games.

## 7. How a new component reaches users

There are currently **two distinct update processes**, each with its own automation.

### Stage 1 — Updating the component sources

This happens in `peat-runtimes`.

Scheduled workflows check upstream projects for new Wine sources, DXVK releases and x87sidecar updates.

The automation can open a draft pull request containing updated source references.

A maintainer then reviews the changes, resolves patch conflicts, builds the component, tests it and publishes a release.

The result is a new downloadable component.

### Stage 2 — Updating Peat's catalog

This happens in `Peat`.

Every four hours, the [catalog update workflow](../.github/workflows/track-catalog.yml) checks supported GitHub Releases.

The [catalog checker](../.github/updates/check.py) understands the release naming conventions and expected archive structures for each supported component.

The checker can perform these steps automatically.

- Identify new eligible releases.
- Retrieve download URLs, sizes and checksums.
- Download and inspect the archives.
- Create package records.
- Create new engine profiles or optional renderer entries.
- Open a draft pull request for review.

Adding a build to the catalog and making it the recommended build are separate decisions.

### Stage 3 — Promotion

Promotion is the maintainer's decision to make a tested build the current recommendation.

For an engine, this involves updating the family’s current profile, version information and built-in graphics labels. The checker stages **WineHQ Wine + FEX** candidates in preview. Remove the profile’s `channel` field when promoting a tested build. Changing the default engine is a separate choice.

For a renderer, it involves updating which compatible release is marked as standard.

Earlier records are preserved.

Once the catalog changes have been reviewed, merged and included in a new Peat release, users receive the updated catalog with that application version.

There is currently no independently updated online catalog that continuously changes the available engines in an installed copy of Peat.

## 8. What happens to existing environments?

Peat distinguishes between several types of updates.

**A component update using the same Wine build**

Peat offers **Review Update…** for eligible environments. The review shows which games and components will change and whether Windows setup needs to run again. The player confirms before Peat switches the environment.

**A different Wine build**

Peat installs the new engine separately. Existing environments remain on their assigned Wine build until the player chooses to switch.

**A compatible renderer update**

Peat can download a newer standard release alongside an existing renderer. Players can review and apply the update to one game or to an environment and the games following its default.

**An exact version pin**

**Keep This Version** preserves the selected engine and its renderer versions for the environment. A game can also keep its own renderer version. Turning off the setting makes updates visible again without installing them.

**A retired component**

Peat can list an archive’s checksum in `installedOnlyArchives`. Existing installations can continue using it, while new installations are prevented from downloading it.

These distinctions explain much of the historical information retained in the catalog.

---

**The fundamental model behind Peat today**

- **Components** are the individual pieces of software we build or obtain.
- **Packages** describe how to download and install those pieces.
- **Profiles** define reproducible engine configurations.
- **The catalog** defines availability, compatibility and recommendations.
- **Manifests** provide the resolved installation instructions.
- **Environments** hold the player's actual Windows installations and selections.
- **Recipes** apply game-specific requirements and configuration.
