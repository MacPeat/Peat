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

## 数据和贡献

[兼容性仓库](https://github.com/MacPeat/peat-compatibility) 维护游戏测试结果和安装配方。[目录仓库](https://github.com/MacPeat/peat-catalog) 提供软件包、校验值和引擎配置。[运行时仓库](https://github.com/MacPeat/peat-runtimes) 维护构建流程及补丁。

详见 [贡献指南](CONTRIBUTING.md) 和 [本地化说明](docs/Localization.md)。应用及命令行工具采用 [GPL-3.0](LICENSE)。Peat 尚未发布正式版本，本地归档仅供测试。
