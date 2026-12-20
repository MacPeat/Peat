#!/bin/bash
# Recreate a 0.8-style install and confirm Peat still sees the existing bottle.
set -euo pipefail
source "$(dirname "$0")/test-app.sh"
H="$PEAT_HOME"
mkdir -p "$H/bottles/CS/drive_c/windows"
STEAM="$H/bottles/CS/drive_c/Program Files (x86)/Steam"
mkdir -p "$STEAM/steamapps/common/Counter-Strike Source"
: > "$STEAM/steam.exe"
cat > "$STEAM/steamapps/appmanifest_240.acf" <<'ACF'
"AppState"
{
	"appid"		"240"
	"name"		"Counter-Strike: Source"
	"installdir"		"Counter-Strike Source"
	"StateFlags"		"4"
	"SizeOnDisk"		"5000000000"
}
ACF
# The shape 0.8.0 writes (every key), kept in sync with UpgradeInstallTests.bottleJSON_0_8.
cat > "$H/bottles/CS/bottle.json" <<'JSON'
{
  "advertiseAVX" : false,
  "commandIsControl" : true,
  "commandIsControlSynced" : true,
  "created" : "2026-08-23T16:45:00Z",
  "dllOverrides" : "",
  "dpiScale" : 96,
  "dxvkAppConfig" : {},
  "dxvkAsync" : false,
  "engineID" : "x64-sikarugir10.0_6-r1",
  "environment" : {},
  "formatVersion" : 3,
  "fpsCap" : 0,
  "metalHUD" : false,
  "name" : "CS",
  "pins" : [],
  "recipes" : ["steam"],
  "renderer" : "dxmt",
  "rendererExplicit" : false,
  "sync" : "msync",
  "windowsVersion" : "win10"
}
JSON
out=$("$CLI" bottle list)
echo "$out"
grep -q '^CS' <<< "$out"
if grep -q 'DAMAGED' <<< "$out"; then exit 1; fi
echo "Upgrade passed."
