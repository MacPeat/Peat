# Library import verification

See the [player guide](https://macpeat.github.io/peat-website/vs/) for import instructions.

## Automated checks

[CrossOver tests](../Tests/PeatTests/CrossOverLibraryImportTests.swift) and [Highball tests](../Tests/PeatTests/HighballLibraryImportTests.swift) use disposable fixtures. The [importer](../Packages/PeatKit/Sources/PeatKit/LibraryImport.swift) stages Windows data and local settings before publishing, rechecks identities and rejects late conflicts.

## Checks with Wine

In disposable CrossOver 26.3 bottles, a Windows command read the same test file in `%APPDATA%` in CrossOver, in Peat and back in CrossOver. This covered Windows 10 with APFS cloning and Windows 11 with a full copy, plus live links for both. The copies left the original registry and tracked Windows files unchanged. Peat uses a relative alias to `users/crossover` when Wine would otherwise create a new profile for the Mac login. Existing profiles are preserved.

In a disposable Highball environment, switching a link from Wine 10 to Wine 11 replaced `kernel32.dll` and `ntdll.dll` and changed the shared registry. Highball’s Wine executable, engine selection and settings file stayed byte-identical. Its original engine could launch a Windows command again. The independent copy remained unchanged. These checks cover Windows setup and profile access. Game and launcher compatibility varies by title.
