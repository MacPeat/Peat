#!/bin/bash
# Each step receives only its own credentials.
set -euo pipefail

fail() { echo "::error::$*" >&2; exit 1; }
[[ "$GITHUB_REF" == refs/heads/main && "$(git rev-parse HEAD)" == "$GITHUB_SHA" ]] ||
  fail "Release the checked-out main commit only."
project_version=$(Scripts/release-version.sh)
[[ "$VERSION" == "$project_version" ]] || fail "Release version differs from Xcode's MARKETING_VERSION ($project_version)."

work="$RUNNER_TEMP/PeatRelease"
app="$work/export/Peat.app"
private=$(mktemp -d "$RUNNER_TEMP/peat-signing.XXXXXXXX")
keychain="$private/release.keychain-db"
signing_config="$PWD/Config/Signing.xcconfig"
installed_profile=""
search_list=()
cleanup() {
  if [[ -L "$signing_config" && "$signing_config" -ef "$private/signing.xcconfig" ]]; then
    rm -f "$signing_config"
  fi
  if [[ -f "$keychain" ]]; then
    security delete-keychain "$keychain" || true
    if [[ -n "${search_list[*]:-}" ]]; then security list-keychains -d user -s "${search_list[@]}" || true; fi
  fi
  if [[ -n "$installed_profile" ]]; then rm -f "$installed_profile"; fi
  rm -rf "$private"
}
trap cleanup EXIT

archive() {
  : "${DEVELOPER_ID_P12:?Missing release certificate}" "${P12_PASSWORD:?Missing certificate password}"
  : "${WINELOADER_PROFILE:?Missing WineLoader provisioning profile}"
  local tag team uuid profile profiles profile_id password
  [[ ! -e "$signing_config" && ! -L "$signing_config" ]] || fail "Config/Signing.xcconfig already exists. Use a clean checkout."
  tag=$(git ls-remote --refs --tags origin "refs/tags/v$VERSION")
  [[ -z "$tag" ]] || fail "Tag v$VERSION already exists. Bump MARKETING_VERSION in Config/Base.xcconfig."
  mkdir "$work"

  # Read the team and profile UUID from the Developer ID provisioning profile.
  profile="$private/loader.provisionprofile"
  printf '%s' "$WINELOADER_PROFILE" | base64 --decode > "$profile"
  security cms -D -i "$profile" -o "$private/profile.plist"
  team=$(plutil -extract TeamIdentifier.0 raw -o - "$private/profile.plist")
  uuid=$(plutil -extract UUID raw -o - "$private/profile.plist")
  [[ "$team" =~ ^[A-Z0-9]{10}$ && "$uuid" =~ ^[a-fA-F0-9-]{36}$ ]] || fail "Invalid provisioning profile."
  profile_id=$(/usr/libexec/PlistBuddy -c 'Print :Entitlements:com.apple.application-identifier' "$private/profile.plist")
  [[ "${profile_id#*.}" == de.himbeles.Peat.WineLoader ]] || fail "Expected a profile for de.himbeles.Peat.WineLoader."
  [[ "$(/usr/libexec/PlistBuddy -c 'Print :Entitlements:com.apple.developer.cross-architecture-support' "$private/profile.plist")" == true ]] ||
    fail "WineLoader needs Apple's cross-architecture entitlement."
  profiles="$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"
  mkdir -p "$profiles"
  [[ ! -e "$profiles/$uuid.provisionprofile" ]] || fail "Profile already exists on the runner."
  installed_profile="$profiles/$uuid.provisionprofile"
  cp "$profile" "$installed_profile"

  password=$(openssl rand -hex 32)
  local entry
  while read -r entry; do search_list+=("${entry//\"/}"); done < <(security list-keychains -d user)
  security create-keychain -p "$password" "$keychain"
  security set-keychain-settings -lut 3600 "$keychain"
  security unlock-keychain -p "$password" "$keychain"
  printf '%s' "$DEVELOPER_ID_P12" | base64 --decode > "$private/developer-id.p12"
  security import "$private/developer-id.p12" -k "$keychain" -P "$P12_PASSWORD" -f pkcs12 -x -T /usr/bin/codesign
  rm -f "$private/developer-id.p12"
  unset DEVELOPER_ID_P12 P12_PASSWORD WINELOADER_PROFILE
  security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$password" "$keychain" >/dev/null
  security list-keychains -d user -s "$keychain"

  # A fresh VM checks the identity before Xcode has had a chance to install
  # its Developer ID intermediate. Keep it in the temporary keychain only.
  local intermediate identity="Developer ID Application: .*($team)"
  intermediate="$(xcode-select -p)/../SharedFrameworks/DVTFoundation.framework/Resources/DeveloperIDCA-G2.cer"
  if [[ -f "$intermediate" ]] && ! security find-certificate -c "Developer ID Certification Authority" "$keychain" >/dev/null 2>&1; then
    security add-certificates -k "$keychain" "$intermediate"
  fi
  if ! security find-identity -v -p codesigning "$keychain" | LC_ALL=C grep "$identity" >/dev/null; then
    security find-identity -p codesigning "$keychain" | LC_ALL=C grep "$identity" >/dev/null ||
      fail "The imported Developer ID identity does not match the WineLoader profile's team."
    fail "The Developer ID identity matches, but macOS rejected its code signing certificate. Check its validity and chain."
  fi

  # Release.xcconfig includes this file only for Peat's project. A global
  # -xcconfig would force Developer ID onto SwiftPM's automatic resource bundles.
  sed -e "s/YOUR_TEAM_ID/$team/g" -e "s/YOUR_WINELOADER_PROFILE_NAME/$uuid/g" \
    Config/Signing.xcconfig.example > "$private/signing.xcconfig"
  ln -s "$private/signing.xcconfig" "$signing_config"
  xcodebuild -project Peat.xcodeproj -scheme Peat -configuration Release \
    -destination 'platform=macOS,arch=arm64' -disableAutomaticPackageResolution \
    -derivedDataPath "$RUNNER_TEMP/DerivedData" -archivePath "$work/Peat.xcarchive" \
    CURRENT_PROJECT_VERSION="$GITHUB_RUN_NUMBER" -quiet archive

  local options="$private/export.plist"
  /usr/libexec/PlistBuddy -c 'Add :method string developer-id' \
    -c 'Add :signingStyle string manual' -c "Add :teamID string $team" \
    -c 'Add :signingCertificate string Developer ID Application' \
    -c 'Add :provisioningProfiles dict' \
    -c "Add :provisioningProfiles:de.himbeles.Peat.WineLoader string $uuid" "$options"
  xcodebuild -exportArchive -archivePath "$work/Peat.xcarchive" \
    -exportPath "$work/export" -exportOptionsPlist "$options"

  local loader="$app/Contents/Helpers/WineLoader.app" target
  [[ "$(plutil -extract CFBundleShortVersionString raw -o - "$app/Contents/Info.plist")" == "$VERSION" &&
     "$(plutil -extract CFBundleVersion raw -o - "$app/Contents/Info.plist")" == "$GITHUB_RUN_NUMBER" ]] ||
    fail "Expected the exported app to be Peat $VERSION (build $GITHUB_RUN_NUMBER)."
  for target in "$app" "$loader" "$app/Contents/Helpers/cabextract"; do
    codesign -dv --verbose=4 "$target" 2> "$private/signature"
    if ! grep -Fqx "TeamIdentifier=$team" "$private/signature" ||
       ! grep -q '^Authority=Developer ID Application:' "$private/signature" ||
       ! grep -q '^Timestamp=' "$private/signature" ||
       ! grep -q '^CodeDirectory .*runtime' "$private/signature"; then
      fail "Invalid Developer ID signature on $target"
    fi
  done
  codesign -d --xml --entitlements - "$loader" > "$private/entitlements.plist"
  [[ -s "$loader/Contents/embedded.provisionprofile" &&
     "$(/usr/libexec/PlistBuddy -c 'Print :com.apple.developer.cross-architecture-support' "$private/entitlements.plist")" == true ]] ||
    fail "WineLoader lost its provisioning profile or entitlement during export."
}

notarize() {
  : "${NOTARY_KEY:?Missing App Store Connect key}" "${NOTARY_KEY_ID:?Missing API key ID}"
  local key="$private/AuthKey.p8" report="$private/report.json" id status
  printf '%s\n' "$NOTARY_KEY" > "$key"
  unset NOTARY_KEY
  local auth=(--key "$key" --key-id "$NOTARY_KEY_ID")
  if [[ -n "${NOTARY_ISSUER_ID:-}" ]]; then auth+=(--issuer "$NOTARY_ISSUER_ID"); fi

  ditto -c -k --keepParent "$app" "$private/submit.zip"
  local result=0
  xcrun notarytool submit "$private/submit.zip" "${auth[@]}" \
    --wait --timeout 45m --output-format json > "$report" || result=$?
  id=$(plutil -extract id raw -o - "$report" 2>/dev/null || true)
  status=$(plutil -extract status raw -o - "$report" 2>/dev/null || true)
  if [[ "$result" != 0 || "$status" != Accepted ]]; then
    if [[ "$id" =~ ^[a-fA-F0-9-]{36}$ ]]; then xcrun notarytool log "$id" "${auth[@]}" || true; fi
    fail "Notarization did not succeed. Submission $id, status $status."
  fi

  xcrun stapler staple "$app"
  # The ticket belongs to the app. Package it again and verify the bytes users get.
  cd "$work"
  local zip="Peat-$VERSION.zip"
  ditto -c -k --keepParent "$app" "$zip"
  ditto -x -k "$zip" "$private/unpacked"
  xcrun stapler validate "$private/unpacked/Peat.app"
  codesign --verify --deep --strict "$private/unpacked/Peat.app"
  spctl --assess --type execute --verbose=2 "$private/unpacked/Peat.app"
  shasum -a 256 "$zip" > "$zip.sha256"
}

appcast() {
  local key="${SPARKLE_PRIVATE_KEY:?Missing Sparkle signing key}"
  unset SPARKLE_PRIVATE_KEY
  local tools="$RUNNER_TEMP/DerivedData/SourcePackages/artifacts/sparkle/Sparkle/bin"
  local notes="$PWD/docs/release-notes/$VERSION.md" zip="Peat-$VERSION.zip"
  local updates="$private/updates" feed="$private/updates/appcast.xml"
  local prefix="https://github.com/MacPeat/Peat/releases/download/v$VERSION/"
  local signature

  # Sign the final ZIP. The stable feed points to this tag's download URL.
  cd "$work"
  shasum -a 256 -c "$zip.sha256"
  mkdir "$updates"
  ln "$zip" "$updates/$zip"
  if [[ -s "$notes" ]]; then cp "$notes" "$updates/Peat-$VERSION.md"; fi
  printf '%s\n' "$key" | "$tools/generate_appcast" --ed-key-file - \
    --download-url-prefix "$prefix" --maximum-deltas 0 --embed-release-notes "$updates"

  # Sparkle can exit successfully with an unsigned enclosure on a key mismatch.
  local item=/rss/channel/item
  signature=$(xmllint --xpath "string($item/enclosure/@*[local-name()='edSignature'])" "$feed")
  [[ -n "$signature" ]] || fail "No ZIP signature. Check SPARKLE_PRIVATE_KEY against Peat's SUPublicEDKey."
  [[ "$(xmllint --xpath "string($item/enclosure/@url)" "$feed")" == "$prefix$zip" &&
     "$(xmllint --xpath "string($item/*[local-name()='version'])" "$feed")" == "$GITHUB_RUN_NUMBER" &&
     "$(xmllint --xpath "string($item/*[local-name()='shortVersionString'])" "$feed")" == "$VERSION" ]] ||
    fail "Sparkle feed does not match the release URL, build number or version."
  printf '%s\n' "$key" | "$tools/sign_update" --ed-key-file - --verify "$zip" "$signature"
  printf '%s\n' "$key" | "$tools/sign_update" --ed-key-file - --verify "$feed"
  mv "$feed" "$work/appcast.xml"
}

case "$1" in
  archive) archive ;;
  notarize) notarize ;;
  appcast) appcast ;;
  *) fail "Expected archive, notarize or appcast." ;;
esac
