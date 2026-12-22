#!/bin/bash
# Shared by GitHub Actions and Scripts/release.sh. Secrets stay scoped to each CI step.
set -euo pipefail
set +x
umask 077

fail() { echo "::error::$*" >&2; exit 1; }
repo=MacPeat/Peat
commit=$(git rev-parse HEAD)
VERSION=$(Scripts/release-version.sh)
if [[ ${GITHUB_ACTIONS:-} == true ]]; then
  hosted=true
  [[ "$GITHUB_REPOSITORY" == "$repo" && "$GITHUB_REF" == refs/heads/main && "$GITHUB_SHA" == "$commit" ]] ||
    fail "Release the checked-out Peat main commit only."
  root=$RUNNER_TEMP
else
  hosted=false
  [[ -n ${PEAT_RELEASE_DIR:-} && "$PWD" -ef "$PEAT_RELEASE_DIR/source" ]] ||
    fail "Use Scripts/release.sh for local builds."
  root=$PEAT_RELEASE_DIR
fi

work="$root/PeatRelease"
app="$work/export/Peat.app"
tools="$root/DerivedData/SourcePackages/artifacts/sparkle/Sparkle/bin"
private=$(mktemp -d "$root/peat-signing.XXXXXXXX")
keychain="$private/release.keychain-db"
signing_config="$PWD/Config/Signing.xcconfig"
profiles="$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"
notary_profile=${PEAT_NOTARY_PROFILE:-MacPeat}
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

check_target() {
  local refs
  refs=$(git ls-remote --refs "https://github.com/$repo.git" refs/heads/main "refs/tags/v$VERSION")
  [[ "$refs" != *"refs/tags/v$VERSION"* ]] ||
    fail "Tag v$VERSION already exists. Bump MARKETING_VERSION in Config/Base.xcconfig."
  [[ "$refs" == "$commit"$'\t'refs/heads/main ]] || fail "Release only the current MacPeat/Peat main commit."
}

# Leave room for local releases between Actions runs. Read the build users
# actually have through the same stable feed consumed by Peat.
latest_build() {
  local feed="$private/latest.xml" previous number
  curl -q -fsSL --proto '=https' --proto-redir '=https' --retry 2 --max-time 60 \
    "https://github.com/$repo/releases/latest/download/appcast.xml" -o "$feed"
  previous=$(xmllint --nonet --xpath "string(/rss/channel/item[1]/*[local-name()='shortVersionString'])" "$feed")
  number=$(xmllint --nonet --xpath "string(/rss/channel/item[1]/*[local-name()='version'])" "$feed")
  [[ "$previous" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$number" =~ ^[1-9][0-9]{0,8}$ ]] ||
    fail "Cannot determine the last released Peat version and build."
  [[ "$previous" != "$VERSION" && "$(printf '%s\n' "$previous" "$VERSION" | sort -V | tail -1)" == "$VERSION" ]] ||
    fail "The Xcode version $VERSION must be newer than the published version $previous."
  echo "$number"
}

check_notary_profile() {
  local error="$private/notary-error" answer
  if xcrun notarytool history --keychain-profile "$notary_profile" >/dev/null 2>"$error"; then
    return
  fi
  # Never replace an existing profile on a connectivity or authentication error.
  if [[ -t 0 ]] && grep -Fq 'No Keychain password item found for profile' "$error"; then
    read -r -p "Set up the missing $notary_profile notarization profile in Keychain now? [y/N] " answer
    if [[ "$answer" == [yY] ]]; then
      xcrun notarytool store-credentials "$notary_profile"
      return
    fi
  fi
  cat "$error" >&2
  fail "Check the Apple notarization credentials for $notary_profile. See CONTRIBUTING.md."
}

prepare() {
  local previous build
  check_target
  previous=$(latest_build)
  build=$((previous + 1))
  if $hosted; then
    if (( GITHUB_RUN_NUMBER > build )); then build=$GITHUB_RUN_NUMBER; fi
    echo "version=$VERSION" >> "$GITHUB_OUTPUT"
    echo "Peat $VERSION (build $build)" >> "$GITHUB_STEP_SUMMARY"
  else
    gh api --hostname github.com "repos/$repo" --jq .permissions.push | grep -Fx true >/dev/null ||
      fail "Sign in to GitHub CLI with permission to publish Peat."
    check_notary_profile
  fi
  mkdir "$work"
  printf '%s %s %s\n' "$commit" "$VERSION" "$build" > "$work/plan"
  echo "Preparing Peat $VERSION (build $build) from $commit."
}

import_identity() {
  : "${DEVELOPER_ID_P12:?Missing release certificate}" "${P12_PASSWORD:?Missing certificate password}"
  local password
  password=$(openssl rand -hex 32)
  local entry
  while read -r entry; do search_list+=("${entry//\"/}"); done < <(security list-keychains -d user)
  security create-keychain -p "$password" "$keychain"
  security set-keychain-settings -lut 3600 "$keychain"
  security unlock-keychain -p "$password" "$keychain"
  printf '%s' "$DEVELOPER_ID_P12" | base64 --decode > "$private/developer-id.p12"
  security import "$private/developer-id.p12" -k "$keychain" -P "$P12_PASSWORD" -f pkcs12 -x -T /usr/bin/codesign
  rm -f "$private/developer-id.p12"
  unset DEVELOPER_ID_P12 P12_PASSWORD
  security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$password" "$keychain" >/dev/null
  security list-keychains -d user -s "$keychain"

  # A fresh runner checks the identity before Xcode has had a chance to install
  # its Developer ID intermediate. Keep it in the temporary keychain only.
  local intermediate
  intermediate="$(xcode-select -p)/../SharedFrameworks/DVTFoundation.framework/Resources/DeveloperIDCA-G2.cer"
  if [[ -f "$intermediate" ]] && ! security find-certificate -c "Developer ID Certification Authority" "$keychain" >/dev/null 2>&1; then
    security add-certificates -k "$keychain" "$intermediate"
  fi
}

check_identity() {
  local identity="Developer ID Application: .*($team)"
  if ! security find-identity -v -p codesigning "$@" | LC_ALL=C grep "$identity" >/dev/null; then
    security find-identity -p codesigning "$@" | LC_ALL=C grep "$identity" >/dev/null ||
      fail "No Developer ID Application identity matches the WineLoader profile's team."
    fail "macOS rejected the matching Developer ID certificate. Check its validity and chain."
  fi
}

read_profile() {
  local file=$1 plist="$private/profile.plist" profile_id
  security cms -D -i "$file" > "$plist" 2>/dev/null || return 1
  profile_id=$(/usr/libexec/PlistBuddy -c 'Print :Entitlements:com.apple.application-identifier' "$plist" 2>/dev/null) || return 1
  team=$(plutil -extract TeamIdentifier.0 raw -o - "$plist") || return 1
  uuid=$(plutil -extract UUID raw -o - "$plist") || return 1
  [[ "$team" =~ ^[A-Z0-9]{10}$ && "$uuid" =~ ^[[:xdigit:]-]{36}$ &&
     "$profile_id" == "$team.de.himbeles.Peat.WineLoader" &&
     "$(/usr/libexec/PlistBuddy -c 'Print :Entitlements:com.apple.developer.cross-architecture-support' "$plist" 2>/dev/null)" == true ]]
}

installed_wine_profile() {
  local file
  for file in "$profiles"/*.provisionprofile; do
    [[ -f "$file" ]] || continue
    read_profile "$file" || continue
    [[ -z ${PEAT_WINELOADER_UUID:-} || "$uuid" == "$PEAT_WINELOADER_UUID" ]] && return 0
  done
  fail "Install the Developer ID profile for de.himbeles.Peat.WineLoader in Xcode."
}

build_archive() {
  xcodebuild -project Peat.xcodeproj -scheme Peat -configuration Release \
    -destination 'platform=macOS,arch=arm64' -disableAutomaticPackageResolution \
    -derivedDataPath "$root/DerivedData" -archivePath "$work/Peat.xcarchive" \
    CURRENT_PROJECT_VERSION="$build" -quiet archive
}

check_bundle() {
  PEAT_APP="$1" Scripts/check-bundle.sh
  git diff --exit-code HEAD -- Peat.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved
}

archive() {
  local team uuid profile
  [[ ! -e "$signing_config" && ! -L "$signing_config" ]] || fail "Use a clean checkout without Config/Signing.xcconfig."
  if $hosted; then
    profile="$private/loader.provisionprofile"
    printf '%s' "${WINELOADER_PROFILE:?Missing WineLoader provisioning profile}" | base64 --decode > "$profile"
    unset WINELOADER_PROFILE
    read_profile "$profile" || fail "Expected the Peat WineLoader profile with Apple's cross-architecture entitlement."
    mkdir -p "$profiles"
    [[ ! -e "$profiles/$uuid.provisionprofile" ]] || fail "Profile already exists on the runner."
    installed_profile="$profiles/$uuid.provisionprofile"
    cp "$profile" "$installed_profile"
    import_identity
    check_identity "$keychain"
  else
    installed_wine_profile
    check_identity
  fi

  # Release.xcconfig includes this file only for Peat's project. A global
  # -xcconfig would force Developer ID onto SwiftPM's automatic resource bundles.
  sed -e "s/YOUR_TEAM_ID/$team/g" -e "s/YOUR_WINELOADER_PROFILE_NAME/$uuid/g" \
    Config/Signing.xcconfig.example > "$private/signing.xcconfig"
  ln -s "$private/signing.xcconfig" "$signing_config"
  build_archive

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
     "$(plutil -extract CFBundleVersion raw -o - "$app/Contents/Info.plist")" == "$build" ]] ||
    fail "Expected the exported app to be Peat $VERSION (build $build)."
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
  local key="$private/AuthKey.p8" report="$private/report.json" id status
  local auth=(--keychain-profile "$notary_profile")
  if $hosted; then
    printf '%s\n' "${NOTARY_KEY:?Missing App Store Connect key}" > "$key"
    unset NOTARY_KEY
    auth=(--key "$key" --key-id "${NOTARY_KEY_ID:?Missing API key ID}")
    if [[ -n "${NOTARY_ISSUER_ID:-}" ]]; then auth+=(--issuer "$NOTARY_ISSUER_ID"); fi
  fi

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

sparkle() {
  local tool=$1
  shift
  if $hosted; then
    printf '%s\n' "$sparkle_key" | "$tools/$tool" --ed-key-file - "$@"
  else
    "$tools/$tool" --account MacPeat "$@"
  fi
}

appcast() {
  local sparkle_key=''
  if $hosted; then sparkle_key="${SPARKLE_PRIVATE_KEY:?Missing Sparkle signing key}"; fi
  unset SPARKLE_PRIVATE_KEY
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
  sparkle generate_appcast \
    --download-url-prefix "$prefix" --maximum-deltas 0 --embed-release-notes "$updates"

  # Sparkle can exit successfully with an unsigned enclosure on a key mismatch.
  local item=/rss/channel/item
  signature=$(xmllint --xpath "string($item/enclosure/@*[local-name()='edSignature'])" "$feed")
  [[ -n "$signature" ]] || fail "No ZIP signature. Check SPARKLE_PRIVATE_KEY against Peat's SUPublicEDKey."
  [[ "$(xmllint --xpath "string($item/enclosure/@url)" "$feed")" == "$prefix$zip" &&
     "$(xmllint --xpath "string($item/*[local-name()='version'])" "$feed")" == "$build" &&
     "$(xmllint --xpath "string($item/*[local-name()='shortVersionString'])" "$feed")" == "$VERSION" ]] ||
    fail "Sparkle feed does not match the release URL, build number or version."
  sparkle sign_update --verify "$zip" "$signature"
  sparkle sign_update --verify "$feed"
  mv "$feed" "$work/appcast.xml"
}

publish() {
  local previous zip="Peat-$VERSION.zip" notes="$PWD/docs/release-notes/$VERSION.md"
  local notes_args=(--generate-notes)
  [[ ! -s "$notes" ]] || notes_args=(--notes-file "$notes")
  # Another release can finish while this one is with Apple.
  check_target
  previous=$(latest_build)
  (( build > previous )) || fail "A newer build has been published. Start a fresh release."
  cd "$work"
  shasum -a 256 -c "$zip.sha256"
  gh release create "v$VERSION" "$zip" "$zip.sha256" appcast.xml \
    --repo "$repo" --target "$commit" --title "Peat $VERSION" "${notes_args[@]}"
}

case "$1" in
  prepare) prepare; exit 0 ;;
  verify)
    build=1
    mkdir "$work"
    build_archive
    check_bundle "$work/Peat.xcarchive/Products/Applications/Peat.app"
    exit 0 ;;
esac

read -r selected version build < "$work/plan"
[[ "$selected" == "$commit" && "$version" == "$VERSION" && "$build" =~ ^[1-9][0-9]*$ ]] ||
  fail "Commit, Xcode version or build number changed during the release."
case "$1" in
  archive) archive ;;
  check)
    check_bundle "$app"
    if ! $hosted; then
      [[ "$("$tools/generate_keys" --account MacPeat -p)" == "$(plutil -extract SUPublicEDKey raw -o - "$app/Contents/Info.plist")" ]] ||
        fail "The MacPeat Keychain key does not match the public key in Peat."
    fi ;;
  notarize) notarize ;;
  appcast) appcast ;;
  publish) publish ;;
  *) fail "Unknown release step." ;;
esac
