<img src="Peat/Resources/AppIcon.png" alt="" width="96">

# Peat

Peat 是一款适用于 Apple 芯片 Mac 的 Windows 游戏启动器，基于 [Highball](https://github.com/gauthierpiarrette/highball) 开发。图形界面和命令行工具共用 PeatKit。

## 构建和运行

请使用 **macOS 27 Golden Gate 或更高版本**及 **Xcode 27 或更高版本**。克隆此仓库后，打开 `Peat.xcodeproj`，选择 **Peat** 方案和 **My Mac**。按 **⌘R** 运行，按 **⌘U** 测试。项目使用 Swift 6 语言模式和完整的并发检查。首次构建时 Xcode 会解析锁定的依赖。无需安装 Python、克隆其他仓库或自行编译 Wine。

```sh
xcodebuild -project Peat.xcodeproj -scheme Peat -configuration Debug \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath DerivedData \
  -disableAutomaticPackageResolution build
export PEAT_HOME="$(mktemp -d "${TMPDIR:-/tmp}/peat.XXXXXXXX")"
DerivedData/Build/Products/Debug/peat recipe show steam
open -n --env "PEAT_HOME=$PEAT_HOME" "DerivedData/Build/Products/Debug/Peat Dev.app"
```

调试版 **Peat Dev**（`de.himbeles.Peat.dev`）和正式版 **Peat**（`de.himbeles.Peat`） 各自使用 `~/Library/Application Support/` 下的同名目录。`PEAT_HOME` 可临时指定独立测试目录。运行 `unset PEAT_HOME` 后再启动即可恢复默认路径。默认的 Intel 引擎需要 Rosetta。

## 选择引擎

在“新建环境”中选择 Sikarugir、CrossOver 或 MetalSharp。选择 MetalSharp 后，可以在“CPU 转译”中选择 FEX 或 Rosetta。独立的 FEX 引擎只在启用预览时显示。已导入的自定义引擎使用自己的名称。

“渲染器”菜单仅列出当前引擎可用的渲染器，并显示版本号或构建编号。选择“自动”时，Peat 优先使用游戏的推荐设置。创建环境时才会下载所选的可选组件。也可以在环境或游戏的“渲染器”菜单中直接下载其他兼容组件。

在“游戏设置 → 渲染器”中选择的渲染器只对该游戏生效。选择“游戏修复方案”或“自动”即可清除手动设置。要更改整个环境的默认渲染器，请前往“设置 → 环境 → 渲染器”。

通过环境设置或游戏“高级”页面上的“更改…”切换引擎。旧环境保留原来的引擎版本。切换 CPU 架构需新建环境，原有游戏、存档和登录信息保留在原环境中。

在“设置 → 引擎”中可以分别下载 Wine 引擎和共享渲染器。Sikarugir Wine 10 r32 和 CrossOver Wine 11 r38 共用图形组件。新环境默认使用 DXMT，选择 D3DMetal 时使用 4.0 beta 4，需先接受 Apple 的许可协议。使用标准版的环境会并行安装新版本，锁定到 beta 3 的环境仍使用 beta 3。还可以下载实验性的 Mullion、MetalVulkan 和 WineMetalGL。旧版 Highball 引擎保留原来的渲染器。

[MetalSharp Wine 17](https://github.com/metalsharp/MetalSharp-Wine/releases/tag/v17.0) 提供原生 ARM（FEX）和 Intel（Rosetta）两种版本。两者都使用已签名应用内置的图形后端，默认使用 Mullion。可以在环境设置中选择图形模式，也可以为单个游戏单独指定。

《帝国时代 IV》的可选修复仍指向先前测试的 r36。新环境可选择 r38，沿用相同的 Wine 和 x87sidecar。此修复仅为该游戏请求 D3DMetal、通过 Rosetta 向游戏报告 AVX 支持并设置 `HB_AOE4=1`。环境的 AVX 开关可以保持关闭。单独为该游戏选择的图形模式优先。

通过“文件 → 导入引擎清单…”选择本地 JSON 文件。自定义引擎导入默认关闭，首次导入前请先阅读警告。也可在“设置 → 引擎 → 自定义引擎”中启用导入并使用清单网址。自定义引擎会运行可访问文件的原生代码。Peat 不会验证发布者，也不会执行 Gatekeeper 通常对下载的应用进行的检查。请仅从可信来源导入，并在安装前核对清单和组件来源。安装后需要手动为环境选择引擎。关闭导入不会删除已安装的引擎。

## 试用本地配方

在**设置 → 配方**中导出内置配方，或选择**文件 → 导入配方…**来检查 JSON 文件。保存本地覆盖版本会保留内置版本，不会立即执行配方。在本地副本旁选择**检查…**，再选择要应用的环境，即可单独试用。需要时可从内置配方所在行恢复内置版本。

请参阅[配方指南](docs/recipe.md)、[示例文件](docs/examples/local-note.json)和 [v1 格式定义](schemas/recipe-v1.schema.json)。

## 数据和贡献

[兼容性仓库](https://github.com/MacPeat/peat-compatibility) 维护游戏测试结果和安装配方。本仓库的 [PeatCatalog 本地 Swift 包](Packages/PeatCatalog) 提供软件包、校验值和引擎配置。[运行时仓库](https://github.com/MacPeat/peat-runtimes) 维护构建流程及补丁。

详见 [贡献指南](CONTRIBUTING.md) 和 [本地化说明](docs/Localization.md)。应用及命令行工具采用 [GPL-3.0](LICENSE)。本地归档仅供测试。维护者可通过 GitHub Actions [发布经 Apple 公证的版本](CONTRIBUTING.md#publish-a-notarized-release)。
