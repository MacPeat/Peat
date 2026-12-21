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

## 导入 Highball 游戏库

退出 Highball 及其 Windows 程序。在欢迎界面或“文件”菜单中选择“导入 Highball 游戏库…”。如果 Peat 未找到游戏库，请选择包含 `bottles` 的文件夹。确认环境名称和 Wine 版本。Peat 会保留已有的环境和偏好设置，跳过已导入的环境，并从自己的目录中下载缺少的引擎。

- **APFS 副本**需要两个游戏库位于同一个本地 APFS 宗卷上。各环境独立，文件在修改前共享磁盘空间。Mac 文件夹和外部游戏库仍然共享。
- **实时链接**会共享 Windows 文件和注册表。更新、卸载和启动器登录会影响两个应用。请保留 Highball 文件夹，每次只使用一个应用。“设置 → 环境 → 操作 → 移除链接…”只移除 Peat 的链接和本地设置。

请仅导入受信任的游戏库。两种方式都会导入游戏、程序、配方、Windows 启动器的登录状态和游玩记录。部分启动器可能需要重新登录。Peat 的引擎、渲染器设置及 Epic 和 GOG 商店账户保持独立。

## 选择引擎

“新建环境”默认选择 CrossOver 26.3（Wine 11 r38），也可选择 Sikarugir 或 MetalSharp。已有环境保留原来的引擎。选择 MetalSharp 后，可以在“CPU 转译”中选择 FEX 或 Rosetta。独立的 FEX 引擎只在启用预览时显示。已导入的自定义引擎使用自己的名称。

“渲染器”菜单仅列出当前引擎可用的渲染器，并显示版本号或构建编号。选择“自动”时，Peat 优先使用游戏的推荐设置。创建环境时才会下载所选的可选组件。也可以在环境或游戏的“渲染器”菜单中直接下载其他兼容组件。

在“游戏设置 → 渲染器”中选择的渲染器只对该游戏生效。选择“配方”或“自动”即可清除手动设置。要更改整个环境的默认渲染器，请前往“设置 → 环境 → 渲染器”。

在“设置 → 环境”顶部选择环境，在概览中直接选择引擎和渲染器，或打开“Windows 组件”“程序与启动器”和“高级设置”。“操作”菜单可用于在访达中显示 Windows 驱动器、测试控制器、复制或修复环境、停止所有进程及删除所选环境。

若要移动全部 Peat 数据，请前往“设置 → 通用 → 存储”。设置了 `PEAT_HOME` 时，本次会话的存储位置为只读。

主菜单中的每个引擎和渲染器只显示一次。有多个兼容版本时，打开“选择版本…”即可查看推荐版本、已安装版本和下载大小。

| 位置 | 作用范围 |
| --- | --- |
| 设置 → 引擎 | 仅下载所选版本，现有环境和游戏的设置保持不变。 |
| 设置 → 环境 → 引擎 | 查看切换对整个环境的影响并确认。选择旧构建会将其固定，更新时仍会保留。 |
| 设置 → 环境 → 渲染器 | 设置共享版本。使用“自动”时也能固定 D3DMetal 版本，不影响使用 DXMT 的游戏。 |
| 游戏设置 → 渲染器 | 仅为此游戏选择版本。选择“配方”或“自动”可清除单独设置的渲染器和版本。 |

“推荐”会跟随当前引擎和 CPU 的兼容版本。游戏单独指定的版本优先于环境的共享版本。引擎的 r38 等编号表示构建修订版，组件更新时 Wine 本身的版本可能保持不变。切换 CPU 架构需新建环境，原有游戏、存档和登录信息保留在原环境中。

在“设置 → 引擎”中可以分别下载 Wine 引擎和共享渲染器。Sikarugir Wine 10 r32 和 CrossOver Wine 11 r38 共用图形组件。新环境默认使用 DXMT，选择 D3DMetal 时使用 4.0 beta 4，需先接受 Apple 的许可协议。使用标准版的环境会并行安装新版本，锁定到 beta 3 的环境仍使用 beta 3。还可以下载实验性的 Mullion、MetalVulkan 和 WineMetalGL。旧版 Highball 引擎保留原来的渲染器。

[MetalSharp Wine 17](https://github.com/metalsharp/MetalSharp-Wine/releases/tag/v17.0) 提供原生 ARM（FEX）和 Intel（Rosetta）两种版本。两者都使用已签名应用内置的图形后端，默认使用 Mullion。可以在环境设置中选择图形模式，也可以为单个游戏单独指定。

《帝国时代 IV》的可选配方仍指向先前测试的 r36。新环境可选择 r38，沿用相同的 Wine 和 x87sidecar。此配方仅为该游戏请求 D3DMetal、通过 Rosetta 向游戏报告 AVX 支持并设置 `HB_AOE4=1`。环境的 AVX 开关可以保持关闭。单独为该游戏选择的图形模式优先。

通过“文件 → 导入引擎清单…”选择本地 JSON 文件或输入 HTTPS 链接。一个清单可以包含 Wine 引擎、共享渲染器，或同时包含两者。仍支持原有的 Highball 引擎清单。可以只勾选需要安装的项目。

导入默认关闭。在“设置 → 引擎 → 自定义导入”中管理权限。只从可信来源安装原生代码。安装前请核对组件来源、校验值和兼容的 Wine 构建。Peat 不会验证发布者身份。安装不会更改当前设置。要使用新版本，请在“设置 → 环境 → 引擎”中选择引擎，或在兼容的环境或游戏中打开“渲染器 → 选择版本…”。

参见[引擎清单指南](docs/engine-manifest.md)、[仅含渲染器的示例](docs/examples/renderer-dxmt.json)和 [v1 架构](schemas/engine-manifest-v1.schema.json)。

## 试用本地配方

在**设置 → 配方**中导出内置配方，或选择**文件 → 导入配方…**来检查 JSON 文件。保存本地覆盖版本会保留内置版本，不会立即执行配方。在本地副本旁选择**检查…**，再选择要应用的环境，即可单独试用。需要时可从内置配方所在行恢复内置版本。

请参阅[配方指南](docs/recipe.md)、[示例文件](docs/examples/local-note.json)和 [v1 格式定义](schemas/recipe-v1.schema.json)。

## 数据和贡献

[兼容性仓库](https://github.com/MacPeat/peat-compatibility) 维护游戏测试结果和安装配方。本仓库的 [PeatCatalog 本地 Swift 包](Packages/PeatCatalog) 提供软件包、校验值和引擎配置。[运行时仓库](https://github.com/MacPeat/peat-runtimes) 维护构建流程及补丁。

详见 [贡献指南](CONTRIBUTING.md) 和 [本地化说明](docs/Localization.md)。应用及命令行工具采用 [GPL-3.0](LICENSE)。本地归档仅供测试。维护者可通过 GitHub Actions [发布经 Apple 公证的版本](CONTRIBUTING.md#publish-a-notarized-release)。
