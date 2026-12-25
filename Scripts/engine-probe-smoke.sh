#!/bin/zsh
# Engine probes: small Windows programs that measure one Wine-on-macOS fact an engine patch
# exists for, run through the CLI in an environment on the newest Wine 11 engine this build
# ships. A rebuilt engine that quietly loses a patch, or a patch that breaks something a game
# reads, fails here in seconds, where a game would fail an hour into a test.
#
# lasterr (patches 0011 and 0016, engine x64-crossover26.3-r11 and later): after DeleteFileW on
# a missing file, GetLastError(), TEB->LastErrorValue and %gs:0x68 must all read 2, and 1234
# after SetLastError(1234). Before 0011, %gs:0x68 on macOS was libc's TSD slot and held a heap
# pointer, which MSVC-built code (Unity's Mono) read as the error: The Last Flame's Start did
# nothing (highball#99). Then after a display call, a window and a message to it, GetLastError()
# must still be an error code, never a pointer: 0011 as shipped in r11 to r14 wrote the error
# back a second time on every user-mode callback return, and the Rockstar Games Launcher
# installer refused to install on those engines (highball-db#272; fixed by 0016 in r15). The gate
# passed on r12 for two weeks because the probe made no display call. Now it does.
#
# The probe runs on the newest x64-crossover26.3 profile bundled in Peat: the engine is
# installed when it is missing, in a throwaway environment named after it, so what is probed is
# what ships, not whatever environment happens to exist. The probe source is spike/lasterr/
# lasterr.c; it is built here with mingw when the binary is missing.
#
# Exit 0 when every probe passes, 1 on a wrong value, 3 (skipped) when mingw is absent or the
# engine cannot be installed. Needs no screen and no sign-in.
set -u
source Scripts/test-app.sh || exit 1
HB="$CLI"
OUT=private/engine-probe; mkdir -p "$OUT"
PROBE=spike/lasterr/lasterr.exe
if [ ! -x "$PROBE" ] && [ ! -f "$PROBE" ]; then
  command -v x86_64-w64-mingw32-gcc >/dev/null || { echo "engine-probe: no mingw to build $PROBE"; exit 3; }
  x86_64-w64-mingw32-gcc -O1 -o "$PROBE" spike/lasterr/lasterr.c || { echo "engine-probe: build of $PROBE failed"; exit 1; }
fi
# Install the bundled profile directly. A custom import cannot reuse a catalog ID.
engine_id=$("$HB" engine list --bundled | grep -E '^x64-crossover26\.3-r[0-9]+$' | sort -V | tail -1)
[[ -n "$engine_id" ]] || { echo "engine-probe: no CrossOver profile in the catalog"; exit 1; }
rev=${engine_id##*-r}
[ "$rev" -ge 11 ] 2>/dev/null || { echo "engine-probe: $engine_id predates patch 0011 (lasterr not applicable)"; exit 3; }
if ! $HB engine list 2>/dev/null | cut -f1 | grep -qx "$engine_id"; then
  echo "engine-probe: installing $engine_id from the bundled catalog"
  "$HB" engine install --profile "$engine_id" > "$OUT/install.txt" 2>&1 || { tail -3 "$OUT/install.txt"; echo "engine-probe: could not install $engine_id"; exit 3; }
fi
bottle="probe-$engine_id"
# One probe environment per shipped revision; the ones for earlier revisions go.
while IFS=$'\t' read -r name rest; do
  case "$name" in probe-x64-crossover26.3-r*) [ "$name" = "$bottle" ] || $HB bottle delete "$name" >/dev/null 2>&1 ;; esac
done < <($HB bottle list 2>/dev/null)
if ! $HB bottle list 2>/dev/null | cut -f1 | grep -qx "$bottle"; then
  echo "engine-probe: creating $bottle (the Windows setup takes about 90 s)"
  $HB bottle create "$bottle" --engine "$engine_id" --renderer dxmt > "$OUT/create.txt" 2>&1 || { tail -3 "$OUT/create.txt"; echo "engine-probe: could not create $bottle"; exit 1; }
fi
$HB run "$bottle" "$PWD/$PROBE" --verbose > "$OUT/lasterr.txt" 2>&1
grep -E "^(DeleteFileW|after )" "$OUT/lasterr.txt"
log="$OUT/lasterr.txt"
grep -Eq 'DeleteFileW ok=0 GetLastError=2 \(0x[0-9a-f]+\) TEB->LastErrorValue=2 %gs:0x68=2([^0-9]|$)' "$log" ||
  { echo "Unexpected DeleteFileW result on $engine_id"; exit 1; }
grep -Eq 'after SetLastError\(1234\): GetLastError=1234 %gs:0x68=1234([^0-9]|$)' "$log" ||
  { echo "Unexpected SetLastError result on $engine_id"; exit 1; }
for callback in GetSystemMetrics CreateWindowExW SendMessageW; do
  value=$(sed -nE "s/.*after $callback: GetLastError=([0-9]+).*/\\1/p" "$log" | tail -1)
  [ -n "$value" ] && [ "$value" -le 65535 ] ||
    { echo "Missing or invalid GetLastError after $callback on $engine_id"; exit 1; }
done
echo "Engine probe passed on $engine_id"
