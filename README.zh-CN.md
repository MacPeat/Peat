<p align="center"><img src="Peat/Resources/AppIcon.png" width="140" alt=""></p>
<h1 align="center">Peat</h1>
<p align="center"><strong>在 Mac 上畅玩 Windows 游戏。</strong></p>
<p align="center"><a href="README.md">English</a> · 简体中文</p>

<p align="center">
  <img src="https://img.shields.io/badge/Apple%20silicon-macOS%2027%2B-313131" alt="Apple 芯片，macOS 27 或更高版本">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-GPL--3.0-blue" alt="GPL-3.0"></a>
  <a href="https://github.com/MacPeat/Peat/actions/workflows/ci.yml"><img src="https://github.com/MacPeat/Peat/actions/workflows/ci.yml/badge.svg?branch=main" alt="main 分支的持续集成状态"></a>
</p>

<p align="center"><img src=".github/assets/app.png" width="760" alt="Peat 游戏库中的十二款 Steam 游戏，封面下方显示所在环境和兼容性评级"></p>

Peat 是一款免费开源的原生 Mac 应用，让你在同一个游戏库里管理 Steam、Epic 和 GOG 游戏。Peat 会帮你配置 Wine，显示其他玩家的测试结果，并根据[开放的兼容性数据库](https://github.com/MacPeat/peat-compatibility)为每款游戏选择渲染器。你也可以运行独立的 Windows 程序，或从终端启动游戏。

## 获取 Peat

你需要一台搭载 **Apple 芯片**、运行 **macOS 27 或更高版本**的 Mac。请从[发布页面](https://github.com/MacPeat/Peat/releases/latest)下载 Peat 的 ZIP 文件，解压后将 **Peat.app** 移到“应用程序”文件夹。

选择 **Peat → 检查更新…** 来查看是否有新版本。在 **设置 → 通用 → Peat 更新** 中可以管理自动检查和下载。

<details>
<summary>使用 Xcode 27 或更高版本从源码构建 Peat</summary>

```sh
git clone https://github.com/MacPeat/Peat.git
cd Peat
open Peat.xcodeproj
```

在 Xcode 中选择 **Peat** 方案和 **My Mac**，按 **⌘R**。Xcode 会下载依赖并启动 **Peat Dev**。开发版和正式版各自使用独立的游戏库。Peat Dev 不提供自动更新。

</details>

## 我的游戏能玩吗？

下载大型游戏前，先[查一下兼容性](https://github.com/MacPeat/peat-compatibility/tree/main/db/games)。Peat 会区分已验证的测试结果和社区报告，也会标出 Wine 无法运行的游戏。打开游戏条目就能看到结果来源、推荐设置和已知问题。

- [《传送门 2》](https://github.com/MacPeat/peat-compatibility/blob/main/db/games/portal-2.json)已通过 DXVK 实测。它的[配方](https://github.com/MacPeat/peat-compatibility/blob/main/recipes/games/portal-2.json)能在保留 HDR 光照的同时解决加载地图时卡死的问题。
- [《赛博朋克 2077》](https://github.com/MacPeat/peat-compatibility/blob/main/db/games/cyberpunk-2077.json)有来自多款 Mac 的社区测试报告，也提供原生 Mac 版。
- [《无畏契约》](https://github.com/MacPeat/peat-compatibility/blob/main/db/games/valorant.json)依赖 Windows 内核级反作弊驱动，Wine 无法运行该驱动。

## 开始游戏

1. 点击 **开始使用**。Peat 会下载 Wine 并创建名为 **Games** 的 Windows 环境。默认引擎需要 Rosetta，首次设置时会按需安装。
2. 打开 **＋ 添加游戏**，选择游戏来源。
3. 安装游戏后，在游戏库中选择封面，点击 **开始游戏**。

| 游戏来源 | 添加方法 |
| --- | --- |
| **Steam** | 安装并登录 Steam，像往常一样下载游戏。首次启动时，Steam 需要几分钟来解压客户端。 |
| **Epic Games** | 选择 **连接 Epic 账户…**，通过 Legendary 直接安装游戏，也可以安装 Windows 版 **Epic Games Launcher**。如果启动器报错 **DP-07**，请改用账户直连。 |
| **GOG** | 选择 **连接 GOG 账户…**，在浏览器中登录。你可以直接从游戏库安装游戏，无需 GOG Galaxy。 |
| **其他启动器** | Peat 提供 Rockstar、EA app、Battle.net 和 Ubisoft Connect 的[安装配方](https://github.com/MacPeat/peat-compatibility/tree/main/recipes/launchers)。如果启动器显示 **无法运行**，点击即可查看原因。 |
| **Windows 安装包或程序** | 按 **⌘O** 选择环境和文件，或将 `.exe`、`.msi` 或 `.bat` 文件拖到窗口中。 |

通过 **启动器** 菜单重新打开客户端，或按 **⇧⌘S** 打开 Steam。同一款游戏安装了多个版本时，封面下方会显示环境名称或 **Mac 版**。你也可以按环境名称搜索。

## Peat 如何运行游戏

每个 **环境** 都有独立的 Windows 驱动器、程序和设置。想试试其他 Wine 版本时，可以先在 **设置 → 环境** 中复制现有环境。Peat 默认使用基于 CrossOver 的 Wine，也可选择 Sikarugir，或搭配 Rosetta 或 FEX 使用 MetalSharp。

**配方** 告诉 Peat 如何配置游戏或启动器，比如安装依赖、应用修复或推荐渲染器。你可以在 **设置 → 配方** 中查看和导出配方。

**渲染器** 负责将游戏的图形指令转换成 Mac 能处理的形式。选择 **自动** 后，同一个环境中的《传送门 2》可以使用 DXVK，另一款游戏则可以使用 D3DMetal。要为单款游戏更换渲染器，请打开 **游戏设置 → 渲染器**，按名称选择渲染器。即使当前设置为 **自动**，也可以直接打开下拉菜单底部的 **选择版本…**，在对应的渲染器名称下选择版本。在 **设置 → 引擎** 中管理 Wine、DXMT、DXVK 和 D3DMetal 的下载。

**共享渲染器** 按渲染器类型分组，每组先列出当前版本。标为 **旧版** 的渲染器也可能仍在使用。点击 **未使用** 版本旁的 **移除…** 即可释放空间。如果无法重新下载该版本，Peat 会在移除前提醒你。

<details>
<summary><strong>在终端里使用 Peat</strong></summary>

打开 **设置 → 故障排除**，点击 **安装命令行工具**。如有需要，选择 **添加到终端 PATH…**，然后打开新的终端窗口。使用 Peat Dev 时，请将命令中的 `peat` 换成 `peat-dev`。

```sh
peat library --installed
peat recipe show portal-2
peat play steam:620
```

如果已经安装 Steam 版《传送门 2》，最后一条命令会启动游戏。要启动其他游戏，请使用 `peat library` 列出的 ID。加上 `--wait` 即可等到游戏退出后再返回终端。

</details>

## 获取帮助与参与贡献

- **启动遇到问题？** 在 **设置 → 故障排除** 中查看日志。选择 **Peat → 报告问题…** 可在提交前检查预填的内容，也可以直接在 GitHub 上[报告问题](https://github.com/MacPeat/Peat/issues/new?template=bug.yml)。
- **试过一款游戏？** [分享测试结果](https://github.com/MacPeat/peat-compatibility/issues/new?template=report.yml)，或运行 `peat report Games "Portal 2" --rating 4`，替换成你的环境名、游戏名和评分。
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
