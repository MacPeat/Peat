<p align="center"><img src="Peat/Resources/AppIcon.png" width="140" alt=""></p>
<h1 align="center">Peat</h1>
<p align="center"><strong>Play Windows games on your Mac.</strong></p>
<p align="center">English · <a href="README.zh-CN.md">简体中文</a></p>

<p align="center">
  <img src="https://img.shields.io/badge/Apple%20silicon-macOS%2027%2B-313131" alt="Apple silicon, macOS 27 or later">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-GPL--3.0-blue" alt="GPL-3.0"></a>
  <a href="https://github.com/MacPeat/Peat/actions/workflows/ci.yml"><img src="https://github.com/MacPeat/Peat/actions/workflows/ci.yml/badge.svg?branch=main" alt="CI on main"></a>
</p>

<p align="center"><img src=".github/assets/app.png" width="760" alt="Peat’s library showing twelve Steam games in the Games environment with Verified and Community ratings"></p>

Peat brings your Steam, Epic and GOG games together in one native Mac app.
It sets up Wine for you, shows which games other players have tested and
picks a renderer for each game using an [open compatibility database](https://github.com/MacPeat/peat-compatibility).
You can also run standalone Windows programs and launch games from Terminal.
Peat is free and open source.

## Get Peat

You'll need an **Apple silicon Mac running macOS 27 or later**. Download the
Peat ZIP from [Releases](https://github.com/MacPeat/Peat/releases/latest),
unzip it and move **Peat.app** to Applications.

Choose **Peat → Check for Updates…** to check for a new version. Manage
automatic checks and downloads in **Settings → General → Peat updates**.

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

## Will my game run?

[Look up your game](https://github.com/MacPeat/peat-compatibility/tree/main/db/games)
before a big download. Peat distinguishes verified runs from community reports
and flags games that Wine can't run. Open a game's entry to see where the result
came from, which settings worked and what might go wrong.

- [Portal 2](https://github.com/MacPeat/peat-compatibility/blob/main/db/games/portal-2.json)
  has a verified run with DXVK. Its [recipe](https://github.com/MacPeat/peat-compatibility/blob/main/recipes/games/portal-2.json)
  keeps HDR lighting on while fixing a freeze when maps load.
- [Cyberpunk 2077](https://github.com/MacPeat/peat-compatibility/blob/main/db/games/cyberpunk-2077.json)
  has community reports across several Mac models, along with a native Mac version.
- [Valorant](https://github.com/MacPeat/peat-compatibility/blob/main/db/games/valorant.json)
  requires a Windows kernel anti-cheat driver that Wine can't run.

## Getting started

1. Click **Get started**. Peat downloads Wine and creates a Windows environment
   called **Games**. The default engine uses Rosetta. Setup installs it if needed.
2. Open **＋ Add Games** and choose where your games come from.
3. Install a game, select its cover in the library and click **Play**.

| Where your games are | How to add them |
| --- | --- |
| **Steam** | Install Steam, sign in and download a game as usual. The first launch can take several minutes while Steam unpacks its client. |
| **Epic Games** | Choose **Connect Epic account…** to install games directly with Legendary, or install the Windows **Epic Games Launcher**. If the launcher reports **DP-07**, use the direct connection. |
| **GOG** | Choose **Connect GOG account…** and sign in through your browser. You can install games directly from your library without GOG Galaxy. |
| **Other launchers** | Peat has [setup recipes](https://github.com/MacPeat/peat-compatibility/tree/main/recipes/launchers) for Rockstar, EA app, Battle.net and Ubisoft Connect. If a launcher says **Blocked**, click it to see why. |
| **A Windows installer or program** | Press **⌘O** to choose an environment and a file, or drop an `.exe`, `.msi` or `.bat` onto the window. |

Use **Launchers** to reopen a client, or **⇧⌘S** to open Steam. If you have
several copies of a game, look under its cover for the environment name or
**Mac version**. You can search by environment name, too.

## How Peat runs your games

Each **environment** has its own Windows drive, programs and settings.
If you want to try a different Wine build, duplicate the environment in
**Settings → Environments** first. Peat starts with Wine from CrossOver.
You can also use Sikarugir or choose MetalSharp with Rosetta or FEX.

A **recipe** tells Peat how to set up a game or launcher. It can install a
dependency, apply a fix or recommend a renderer. You can inspect and export
recipes in **Settings → Recipes**.

The **renderer** translates the game's graphics calls for your Mac.
Leave it on **Automatic** and Portal 2 can use DXVK while another game in
the same environment uses D3DMetal. To try a different renderer for one title,
open **Game settings → Renderer**. Pick a renderer by name or open **Choose
version…** at the bottom of the dropdown and select a build under its renderer.
You can do this directly from **Automatic**. Manage Wine, DXMT, DXVK and
D3DMetal downloads in **Settings → Engines**.
**Shared renderers** groups versions by renderer, with the current release
first. A **Previous build** can still be **In use**. Choose **Remove…** on an
**Unused** version to free space. Peat warns you if it can’t download it again.

<details>
<summary><strong>Using Peat from Terminal</strong></summary>

In **Settings → Troubleshooting**, click **Install Command-Line Tool**.
Choose **Add to Terminal PATH…** if needed, then open a new Terminal window.
Use `peat-dev` in place of `peat` for Peat Dev.

```sh
peat library --installed
peat recipe show portal-2
peat play steam:620
```

The last command starts the Steam copy of Portal 2 if it's installed.
Use the ID from `peat library` to play a different game. Add `--wait` to
keep the command running until the game quits.

</details>

## Help and contributions

- **Stuck on a launch?** Open **Settings → Troubleshooting** to find the logs.
  Choose **Peat → Report a Problem…** to review a prefilled report or
  [open a bug report](https://github.com/MacPeat/Peat/issues/new?template=bug.yml) on GitHub.
- **Tried a game?** [Share your result](https://github.com/MacPeat/peat-compatibility/issues/new?template=report.yml)
  or run `peat report Games "Portal 2" --rating 4` with your environment, game and rating.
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
