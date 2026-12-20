# Localizing Peat

Open [Localizable.xcstrings](../Packages/PeatKit/Sources/PeatKit/Resources/Localizable.xcstrings) in Xcode. English templates are stable keys. Add manual entries for new `L()` or `L10n.format()` templates, with symbol generation off. Xcode compiles the catalog into PeatKit's resource bundle. Keep argument types, newline counts and literal percent signs intact. You can use positional placeholders when word order changes.

The app reads `PeatLanguage` from its own defaults and falls back to the system preference order. Try `-PeatLanguage zh-Hans`, `-PeatLanguage fr` or `-PeatLanguage en` in the scheme’s Run arguments. Uncheck the argument to restore normal selection. Untranslated keys use English.

Run **Product → Test** to check the compiled translations, argument positions and language selection. The French translations came from [Highball](https://github.com/gauthierpiarrette/highball). The original Simplified Chinese translations came from [Usagi53Q/highball-zh](https://github.com/Usagi53Q/highball-zh/tree/15cb7503ce04da5ede9e4785b553fdcc5952bb82) under GPL-3.0.

## 简体中文维护

请用 Xcode 编辑上方的字符串目录，保留英文键，选择手动管理，并关闭符号生成。格式占位符和换行符须与原文一致。按 **⌘U** 检查译文。可在运行参数中添加 `-PeatLanguage zh-Hans` 预览简体中文，取消勾选后恢复系统语言。
