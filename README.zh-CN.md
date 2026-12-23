<p align="center"><img src="Peat/Resources/AppIcon.png" width="140" alt=""></p>
<h1 align="center">Peat</h1>
<p align="center"><strong>在 Mac 上畅玩 Windows 游戏。</strong></p>
<p align="center"><a href="README.md">English</a> · 简体中文</p>

<p align="center">
  <img src="https://img.shields.io/badge/Apple%20silicon-macOS%2027%2B-313131" alt="Apple 芯片，macOS 27 或更高版本">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-GPL--3.0-blue" alt="GPL-3.0"></a>
  <a href="https://github.com/MacPeat/Peat/actions/workflows/ci.yml"><img src="https://github.com/MacPeat/Peat/actions/workflows/ci.yml/badge.svg?branch=main" alt="main 分支的持续集成状态"></a>
</p>

<p align="center">
  <a href="https://github.com/MacPeat/Peat/releases/latest"><strong>从 GitHub Releases 下载 Peat</strong></a> ·
  <a href="https://macpeat.github.io/peat-website/docs/guide-zh-cn/">使用指南</a> ·
  <a href="https://macpeat.github.io/peat-website/database/">游戏兼容性</a>
</p>

<p align="center"><img src=".github/assets/app.png" width="760" alt="Peat 游戏库中的十二款 Steam 游戏，封面下方显示所在环境和兼容性评级"></p>

Peat 是一款免费开源的原生 Mac 应用，让你在同一个游戏库里管理 Steam、Epic 和 GOG 游戏。Peat 会帮你配置 Wine，显示其他玩家的测试结果，并根据[开放的兼容性数据库](https://github.com/MacPeat/peat-compatibility)为每款游戏选择渲染器。你也可以运行独立的 Windows 程序，或从终端启动游戏。

## 获取 Peat

Peat 需要搭载 **Apple 芯片**、运行 **macOS 27 或更高版本**的 Mac。

[安装与更新](https://macpeat.github.io/peat-website/docs/guide-zh-cn/#install) ·
[导入 CrossOver 或 Highball 游戏库](https://macpeat.github.io/peat-website/docs/guide-zh-cn/#import) ·
[使用 MetalVR 运行 OpenXR 游戏](docs/metalvr.md)

<details>
<summary>使用 Xcode 27 或更高版本从源码构建 Peat</summary>

```sh
git clone https://github.com/MacPeat/Peat.git
cd Peat
open Peat.xcodeproj
```

在 Xcode 中选择 **Peat** 方案和 **My Mac**，按 **⌘R**。Xcode 会下载依赖并启动 **Peat Dev**。开发版和正式版各自使用独立的游戏库。Peat Dev 不提供自动更新。

</details>

## 获取帮助与参与贡献

- [故障排除](https://macpeat.github.io/peat-website/docs/guide-zh-cn/#help) · [报告问题](https://github.com/MacPeat/Peat/issues/new?template=bug.yml) · [分享游戏测试结果](https://github.com/MacPeat/peat-compatibility/issues/new?template=report.yml)
- **找到了解决办法？** 请参阅[配方指南](docs/recipe.md)、[引擎清单指南](docs/engine-manifest.md)、[贡献指南](CONTRIBUTING.md)和[本地化说明](docs/Localization.md)。应用和命令行工具共用 [PeatKit](Packages/PeatKit) 和[运行时目录](Packages/PeatCatalog)。构建脚本和补丁位于 [peat-runtimes](https://github.com/MacPeat/peat-runtimes)。

### 从终端构建和测试

<details>
<summary>构建 Peat Dev、运行测试并打开临时游戏库</summary>

在仓库根目录运行以下命令。你也可以在 Xcode 中按 **⌘U** 运行测试。

```sh
xcodebuild -project Peat.xcodeproj -scheme Peat -configuration Debug \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath DerivedData \
  -disableAutomaticPackageResolution build

xcodebuild -project Peat.xcodeproj -scheme Peat -configuration Debug \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath DerivedData \
  -disableAutomaticPackageResolution test
```

独立命令行工具与应用在同一目录下。设置 `PEAT_HOME` 即可让两者使用同一个临时游戏库。

```sh
export PEAT_HOME="$(mktemp -d "${TMPDIR:-/tmp}/peat.XXXXXXXX")"
products="$PWD/DerivedData/Build/Products/Debug"
"$products/peat" recipe show steam
open -n --env "PEAT_HOME=$PEAT_HOME" "$products/Peat Dev.app"
```

退出应用并运行 `unset PEAT_HOME`，下次启动时就会使用原来的游戏库。

</details>

## 许可与致谢

Peat 基于 Gauthier Piarrette 和其他贡献者开发的 [Highball](https://github.com/gauthierpiarrette/highball)。应用、命令行工具及 PeatKit 采用 [GPL-3.0](LICENSE) 许可。另请参阅[第三方组件声明](Vendor/README.md)和[兼容性数据许可](https://github.com/MacPeat/peat-compatibility#data-licenses)。

Peat 的 [Wine](https://gitlab.winehq.org/wine/wine) 引擎包括基于 [CodeWeavers 的 CrossOver 源码](https://www.codeweavers.com/crossover/source)构建的版本、[Gcenx](https://github.com/Gcenx) 维护的 [Sikarugir](https://github.com/Sikarugir-App/Engines)、[MetalSharp Wine](https://github.com/metalsharp/MetalSharp-Wine)，以及 [Highball Engine](https://github.com/gauthierpiarrette/highball-engine) 集成 [FEX-Emu](https://github.com/FEX-Emu/FEX) 的版本。详见[引擎源码与构建来源](Packages/PeatCatalog/README.md#engine-sources)。

感谢 [DXMT](https://github.com/3Shain/dxmt)、[DXVK](https://github.com/doitsujin/dxvk)、[其他渲染器项目](https://macpeat.github.io/peat-website/docs/credits/#graphics)，以及每一位测试游戏、分享配置方案的玩家。使用 D3DMetal 需要接受 [Apple 的 Game Porting Toolkit](https://developer.apple.com/games/game-porting-toolkit/) 许可协议。
