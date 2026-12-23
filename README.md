<p align="center"><img src="Peat/Resources/AppIcon.png" width="140" alt=""></p>
<h1 align="center">Peat</h1>
<p align="center"><strong>Play Windows games on your Mac.</strong></p>
<p align="center">English · <a href="README.zh-CN.md">简体中文</a></p>

<p align="center">
  <img src="https://img.shields.io/badge/Apple%20silicon-macOS%2027%2B-313131" alt="Apple silicon, macOS 27 or later">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-GPL--3.0-blue" alt="GPL-3.0"></a>
  <a href="https://github.com/MacPeat/Peat/actions/workflows/ci.yml"><img src="https://github.com/MacPeat/Peat/actions/workflows/ci.yml/badge.svg?branch=main" alt="CI on main"></a>
</p>

<p align="center">
  <a href="https://github.com/MacPeat/Peat/releases/latest"><strong>Download from GitHub Releases</strong></a> ·
  <a href="https://macpeat.github.io/peat-website/docs/guide/">Player guide</a> ·
  <a href="https://macpeat.github.io/peat-website/database/">Game compatibility</a>
</p>

<p align="center"><img src=".github/assets/app.png" width="760" alt="Peat’s library showing twelve Steam games in the Games environment with Verified and Community ratings"></p>

Peat brings your Steam, Epic and GOG games together in one native Mac app.
It sets up Wine for you, shows which games other players have tested and
picks a renderer for each game using an [open compatibility database](https://github.com/MacPeat/peat-compatibility).
You can also run standalone Windows programs and launch games from Terminal.
Peat is free and open source.

## Get Peat

Peat requires an **Apple silicon Mac running macOS 27 or later**.

[Installation and updates](https://macpeat.github.io/peat-website/docs/install/) ·
[Import a CrossOver or Highball library](https://macpeat.github.io/peat-website/vs/) ·
[Play OpenXR games with MetalVR](docs/metalvr.md)

<details>
<summary>Build Peat from source with Xcode 27 or later</summary>

```sh
git clone https://github.com/MacPeat/Peat.git
cd Peat
open Peat.xcodeproj
```

Select the **Peat** scheme and **My Mac**, then press **⌘R**. Xcode downloads
the dependencies and opens **Peat Dev**, which keeps its library separate from Peat.
Peat Dev has no automatic updater.

</details>

## Help and contributions

- [Troubleshooting](https://macpeat.github.io/peat-website/docs/troubleshooting/) · [Report a bug](https://github.com/MacPeat/Peat/issues/new?template=bug.yml) · [Share a game result](https://github.com/MacPeat/peat-compatibility/issues/new?template=report.yml)
- **Found a fix?** Read the [recipe guide](docs/recipe.md), [engine manifest guide](docs/engine-manifest.md)
  or [contributor guide](CONTRIBUTING.md). The app and CLI share [PeatKit](Packages/PeatKit)
  and the [runtime catalog](Packages/PeatCatalog). Build scripts and patches live in
  [peat-runtimes](https://github.com/MacPeat/peat-runtimes).

### Build and test from Terminal

<details>
<summary>Build Peat Dev, run the tests and open a temporary library</summary>

From the repository root, run the following commands. In Xcode you can also
press **⌘U** to run the tests.

```sh
xcodebuild -project Peat.xcodeproj -scheme Peat -configuration Debug \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath DerivedData \
  -disableAutomaticPackageResolution build

xcodebuild -project Peat.xcodeproj -scheme Peat -configuration Debug \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath DerivedData \
  -disableAutomaticPackageResolution test
```

The standalone CLI sits beside the app. Set `PEAT_HOME` to try both with
the same temporary library.

```sh
export PEAT_HOME="$(mktemp -d "${TMPDIR:-/tmp}/peat.XXXXXXXX")"
products="$PWD/DerivedData/Build/Products/Debug"
"$products/peat" recipe show steam
open -n --env "PEAT_HOME=$PEAT_HOME" "$products/Peat Dev.app"
```

Quit the app and run `unset PEAT_HOME` to use your usual library again.

</details>

## License and credits

Peat is based on [Highball](https://github.com/gauthierpiarrette/highball)
by Gauthier Piarrette and its contributors. The app, CLI and PeatKit are
licensed under [GPL-3.0](LICENSE). See the [third-party notices](Vendor/README.md)
and [compatibility data licenses](https://github.com/MacPeat/peat-compatibility#data-licenses).

Peat uses [Wine](https://gitlab.winehq.org/wine/wine) builds from
[CodeWeavers’ CrossOver sources](https://www.codeweavers.com/crossover/source),
[Gcenx](https://github.com/Gcenx) and [Sikarugir](https://github.com/Sikarugir-App/Engines),
[MetalSharp Wine](https://github.com/metalsharp/MetalSharp-Wine) and
[Highball Engine](https://github.com/gauthierpiarrette/highball-engine) with
[FEX-Emu](https://github.com/FEX-Emu/FEX). See [engine sources and build credits](Packages/PeatCatalog/README.md#engine-sources).

Thanks to [DXMT](https://github.com/3Shain/dxmt), [DXVK](https://github.com/doitsujin/dxvk),
the other [renderer projects](https://macpeat.github.io/peat-website/docs/credits/#graphics)
and everyone who tests games and shares recipes. D3DMetal requires acceptance of
[Apple’s Game Porting Toolkit](https://developer.apple.com/games/game-porting-toolkit/) license.
