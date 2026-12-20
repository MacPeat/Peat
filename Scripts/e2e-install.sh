#!/bin/bash
# Exercise the packaged default engine, Wine, and real installer recipes.
# Usage: PEAT_APP="/path/to/Peat Dev.app" Scripts/e2e-install.sh [--with-dotnet48]
set -euo pipefail
source "$(dirname "$0")/test-app.sh"
WITH_DOTNET=0
case "$*" in
  --with-dotnet48) WITH_DOTNET=1 ;;
  "") ;;
  *) echo "Use --with-dotnet48 for the optional .NET check." >&2; exit 2 ;;
esac
step() { echo; echo "=== $1"; }
step "environment"
df -h / | tail -1
echo "PEAT_HOME=$PEAT_HOME"
# Only CI supplies a persistent cache. The test owns its fresh home.
if [ -n "${PEAT_TEST_CACHE:-}" ]; then
  mkdir -p "$PEAT_TEST_CACHE/downloads"
  ln -s "$PEAT_TEST_CACHE/downloads" "$PEAT_HOME/downloads"
  export XDG_CACHE_HOME="$PEAT_TEST_CACHE/xdg-cache"
  mkdir -p "$XDG_CACHE_HOME"
fi
ENGINE="$PEAT_HOME/engines/$ENGINE_ID"
B="$PEAT_HOME/bottles/e2e"
cleanup() {
  if [ -x "$ENGINE/engine/bin/wineserver" ]; then
    WINEPREFIX="$B" "$ENGINE/engine/bin/wineserver" -k 2>/dev/null || true
  fi
  rm -rf "$WORK"
}
trap cleanup EXIT
echo "engine id: $ENGINE_ID"

step "engine install from the bundled manifest (winetricks fetched live, never cached)"
rm -f "$PEAT_HOME/downloads/winetricks"   # a cached copy would hide upstream drift
"$CLI" engine install | tr '\r' '\n'
listing=$("$CLI" engine list)
echo "$listing"
echo "$listing" | grep -q "^$ENGINE_ID" || { echo "engine not listed after install"; exit 1; }
test ! -e "$ENGINE/renderers" && test ! -e "$ENGINE/frameworks/renderer" || {
  echo "Wine install included engine-local renderers"; exit 1; }
if echo "$listing" | grep -q "dxvk"; then
  echo "DXVK available before its separate install"; exit 1
fi

step "shared DXVK install for the default Wine runtime"
dxvk=$("$CLI" renderer list --engine "$ENGINE_ID" | awk -F '\t' '$2 == "dxvk" && $4 == "available (standard)" {print $1}')
test -n "$dxvk" || { echo "missing standard DXVK package for $ENGINE_ID"; exit 1; }
"$CLI" renderer install "$dxvk"
test -d "$PEAT_HOME/renderers/$dxvk/dxvk/wine"
"$CLI" engine list | grep "^$ENGINE_ID" | grep -q "dxvk" || { echo "shared DXVK missing from listing"; exit 1; }
rm -f "$PEAT_HOME/downloads/winetricks"   # and keep it out of the CI cache save

step "symlink audit (the 0.7.9 staging bug: absolute targets orphaned by the rename)"
abs=0; broken=0
while IFS= read -r -d '' l; do
  t=$(readlink "$l")
  case "$t" in /*) echo "ABSOLUTE: $l -> $t"; abs=1 ;; esac
  if [ ! -e "$l" ]; then echo "BROKEN: $l -> $t"; broken=1; fi
done < <(find "$ENGINE" -type l -print0)
[ "$abs" -eq 0 ] || { echo "absolute symlink targets found"; exit 1; }
[ "$broken" -eq 0 ] || { echo "broken symlinks found"; exit 1; }
n=$(find "$ENGINE/engine/lib" -maxdepth 1 -type l | wc -l | tr -d ' ')
[ "$n" -gt 0 ] || { echo "engine/lib has zero runtime links — linkRuntime no-op?"; exit 1; }
echo "symlinks ok: $n runtime links, none broken, none absolute"

step "bottle create (wineboot)"
"$CLI" bottle create e2e
"$CLI" renderer list --engine "$ENGINE_ID" | grep -E '^d3dmetal-4\.0b4[[:space:]].*installed \(standard\)' || {
  echo "the environment did not prepare shared D3DMetal 4.0 beta 4"; exit 1; }
GPTK="$PEAT_HOME/renderers/d3dmetal-4.0b4/d3dmetal"
test -f "$GPTK/License.rtf" && test -f "$GPTK/Acknowledgements.rtf" || {
  echo "missing GPTK notices"; exit 1; }
test ! -e "$PEAT_HOME/renderers/d3dmetal-4.0b3" || { echo "unexpected beta 3 download"; exit 1; }

# The 32-bit half is built by a 32-bit rundll32; when that fails, wineboot still exits 0 and
# the bottle can't run any 32-bit installer — which is most of them (issue #37). The runner
# label lies about the point release ("macos-26" was 26.5.2 while users broke on 26.6.2), so
# assert the real thing here and record the OS version this run actually proves.
sw="$(sw_vers -productVersion) ($(sw_vers -buildVersion))"
echo "tested on macOS $sw"
test -f "$B/drive_c/windows/syswow64/kernel32.dll" || {
  echo "no 32-bit Windows support in a fresh bottle on macOS $sw — every installer would fail"; exit 1; }
echo "wow64 ok: $(ls "$B/drive_c/windows/syswow64" | wc -l | tr -d ' ') files in syswow64"

step "bare wine smoke — runtime must resolve through engine/lib with NO DYLD vars (the SIP/winetricks path)"
# Kill the create-step's wineserver first: it runs WITH the bottle's msync env, and a
# bare env-less wine against a live msync server dies on the sync-mode mismatch
# ("Server is running with WINEMSYNC but this process is not") — silently under -all.
"$CLI" bottle kill e2e || true
sleep 3
st=0
out=$(WINEPREFIX="$B" WINEDEBUG=err+all "$ENGINE/engine/bin/wine" cmd.exe /c echo e2e-ok 2>&1) || st=$?
echo "$out" | grep -q 'e2e-ok' || { echo "smoke marker missing; output:"; echo "$out"; exit 1; }
if echo "$out" | grep -qi 'Library not loaded'; then echo "broken engine/lib runtime links"; exit 1; fi
[ "$st" -eq 0 ] || { echo "wine smoke exited $st"; exit 1; }
echo "wine smoke ok"

step "vcrun2022 recipe from the app"
"$CLI" recipe apply e2e vcrun2022
test -f "$B/drive_c/windows/system32/vcruntime140.dll" || { echo "vcruntime140 (x64) missing"; exit 1; }
test -f "$B/drive_c/windows/syswow64/vcruntime140.dll" || { echo "vcruntime140 (x86) missing"; exit 1; }
# NOTE: 'peat run' exits with the status Wine reports for the program, and reg query exits 1
# when the key is missing. `|| true` keeps set -e from aborting before the checks below print its output.
out=$("$CLI" run e2e reg --verbose -- query 'HKLM\SOFTWARE\Microsoft\VisualStudio\14.0\VC\Runtimes\X64' /v Installed) || true
echo "$out" | grep -qE 'Installed[[:space:]]+REG_DWORD[[:space:]]+0x1' || { echo "VC++ x64 marker missing:"; echo "$out"; exit 1; }
echo "$out" | grep -q 'exit=0' || { echo "reg query wine process failed:"; echo "$out"; exit 1; }
echo "vcrun2022 ok"

if [ "$WITH_DOTNET" -eq 1 ]; then
  step "dotnet48 recipe (winetricks through bash — the #16 chain; 5-40 min depending on cache)"
  "$CLI" recipe apply e2e dotnet48
  # 0x80eb1 = 528049 = .NET Framework 4.8's release id (update if the recipe ever targets a newer 4.x).
  out=$("$CLI" run e2e reg --verbose -- query 'HKLM\SOFTWARE\Microsoft\NET Framework Setup\NDP\v4\Full' /v Release) || true
  echo "$out" | grep -qi '0x80eb1' || { echo ".NET 4.8 marker (528049) missing:"; echo "$out"; exit 1; }
  echo "dotnet48 ok"
fi

step "teardown"
"$CLI" bottle kill e2e || true
# Deleting is an assertion, not cleanup. This ran nightly with `|| true` throughout issue #38,
# where every delete failed and left a half-destroyed bottle behind, and CI never noticed.
"$CLI" bottle delete e2e
[ -e "$PEAT_HOME/bottles/e2e" ] && { echo "delete left bottles/e2e behind:"; ls -la "$PEAT_HOME/bottles/e2e"; exit 1; }
# The name must be reusable, and nothing may be stranded in the trash.
leftovers=$(ls -A "$PEAT_HOME/.trash" 2>/dev/null || true)
[ -n "$leftovers" ] && { echo "delete stranded files in .trash: $leftovers"; exit 1; }
echo "bottle delete ok"
echo
echo "E2E PASSED"
