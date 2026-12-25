#!/bin/bash
# Check the actual Xcode product, including loading Sparkle and the resource bundles.
set -euo pipefail
source "$(dirname "$0")/test-app.sh"
cd "$WORK"
codesign --verify --deep --strict --verbose=1 "$APP"
id=$(plutil -extract CFBundleIdentifier raw -o - "$INFO")
case "$SCHEME" in
  peat-dev) test "$id" = de.himbeles.Peat.dev ;;
  peat)
    test "$id" = de.himbeles.Peat
    test "$(plutil -extract SUFeedURL raw -o - "$INFO")" = "https://github.com/MacPeat/Peat/releases/latest/download/appcast.xml"
    test "$(plutil -extract SUPublicEDKey raw -o - "$INFO" | base64 --decode | wc -c)" -eq 32
    test "$(plutil -extract SURequireSignedFeed raw -o - "$INFO")" = true
    test "$(plutil -extract SUVerifyUpdateBeforeExtraction raw -o - "$INFO")" = true
    ;;
esac
HELPERS="$APP/Contents/Helpers"
RESOURCES="$APP/Contents/Resources"
LOADER="$HELPERS/WineLoader.app"
WINE="$LOADER/Contents/MacOS/wine"
test "$(plutil -extract CFBundleIdentifier raw -o - "$LOADER/Contents/Info.plist")" = "$id.WineLoader"
version=$("$ROOT/Scripts/release-version.sh")
for plist in "$INFO" "$LOADER/Contents/Info.plist"; do
  actual=$(plutil -extract CFBundleShortVersionString raw -o - "$plist")
  [[ "$actual" == "$version" ]] || {
    echo "$plist has version $actual, expected MARKETING_VERSION $version from Config/Base.xcconfig." >&2
    exit 1
  }
  test "$(plutil -extract LSMinimumSystemVersion raw -o - "$plist")" = 27.0
done
test -x "$WINE"
otool -l "$WINE" > loader.txt
grep -A3 'segname __PAGEZERO' loader.txt | grep 'vmsize 0x0000000170000000'
grep -A6 'cmd LC_BUILD_VERSION' loader.txt | grep 'minos 27.0'
grep -A6 'cmd LC_BUILD_VERSION' loader.txt | grep 'sdk 11.0'
grep 'sectname __info_plist' loader.txt
# ntdll finds the low-memory layout through dlsym. Check the final export
# table because a Release link can discard the symbol even with the right layout.
xcrun dyld_info -exports "$WINE" > loader-exports.txt
grep -Eq '[[:space:]]_wine_main_preload_info$' loader-exports.txt || {
  echo "WineLoader is missing the wine_main_preload_info export" >&2
  exit 1
}
"$HELPERS/cabextract" --version | grep '1\.11'
test "$("$RESOURCES/tools/lipo" -archs "$WINE")" = arm64
test "$(plutil -extract CFBundleIconName raw -o - "$INFO")" = PeatIcon
for file in PeatIcon.icns AppIcon.png Assets.car COPYING d3dmetal-license.txt; do
  test -s "$RESOURCES/$file"
done
for file in EpicGamesLauncher.exe highball-discord-bridge.exe; do
  cmp "$RESOURCES/$file" "$ROOT/Vendor/Windows/$file"
done
"$CLI" config | grep -F "$PEAT_HOME (PEAT_HOME)"
if "$CLI" config home > config.log 2>&1; then exit 1; fi
grep -qF 'Unset PEAT_HOME' config.log
"$CLI" engine list --bundled > engines
test "$(head -1 engines)" = "$ENGINE_ID"
# The CLI is a symlink outside the app. Repair a manifest-only native engine
# and check that it links this build's loader even if another Peat is installed.
native=$(grep -E '^arm64-wine[0-9.]+-r[0-9]+$' engines | tail -1)
fixture="$PEAT_HOME/engines/$native"
mkdir -p "$fixture"
"$CLI" engine manifest "$native" > "$fixture/manifest.json"
"$CLI" engine list > installed.txt
test "$fixture/engine/lib/wine/aarch64-unix/wine" -ef "$WINE" || {
  echo "The linked CLI did not select this app's WineLoader" >&2
  exit 1
}
"$CLI" recipe list > recipes
for recipe in steam battle-net diablo-iv vcrun2022 dotnet48; do
  grep -Fx "$recipe" recipes
  "$CLI" recipe show --json "$recipe" > "$recipe.json"
  test "$(plutil -extract id raw -o - "$recipe.json")" = "$recipe"
done
echo "$NAME passed with $(wc -l < engines | tr -d ' ') engines and $(wc -l < recipes | tr -d ' ') recipes."
