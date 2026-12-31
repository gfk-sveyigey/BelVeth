#!/usr/bin/env bash
set -euo pipefail
archive="$RUNNER_TEMP/FrameLabeler.xcarchive"

for name in IOS_TEAM_ID IOS_BUNDLE_ID IOS_DIST_P12_BASE64 IOS_DIST_P12_PASSWORD IOS_ADHOC_PROFILE_BASE64; do
    if [[ -z "${!name:-}" ]]; then
        echo "::error::Missing ios-signing environment configuration: $name"
        exit 1
    fi
done

scratch="$(mktemp -d "$RUNNER_TEMP/ios-signing.XXXXXX")"
keychain="$scratch/build.keychain-db"
installed_profile=""
cleanup() {
    security delete-keychain "$keychain" >/dev/null 2>&1 || true
    if [[ -n "$installed_profile" ]]; then rm -f "$installed_profile"; fi
    rm -rf "$scratch"
}
trap cleanup EXIT
umask 077

printf '%s' "$IOS_DIST_P12_BASE64" | base64 -D > "$scratch/distribution.p12"
printf '%s' "$IOS_ADHOC_PROFILE_BASE64" | base64 -D > "$scratch/profile.mobileprovision"
unset IOS_DIST_P12_BASE64 IOS_ADHOC_PROFILE_BASE64
security cms -D -i "$scratch/profile.mobileprovision" > "$scratch/profile.plist"
uuid="$(python3 - "$scratch/profile.plist" "$scratch/ExportOptions.plist" <<'PY'
import datetime
import os
import plistlib
import sys
import uuid

with open(sys.argv[1], "rb") as stream:
    profile = plistlib.load(stream)
team = os.environ["IOS_TEAM_ID"]
bundle = os.environ["IOS_BUNDLE_ID"]
entitlements = profile["Entitlements"]
expires = profile["ExpirationDate"].replace(tzinfo=datetime.timezone.utc)
if (
    not profile.get("ProvisionedDevices")
    or profile.get("ProvisionsAllDevices")
    or entitlements.get("get-task-allow") is not False
    or entitlements.get("application-identifier") != f"{team}.{bundle}"
    or team not in profile["TeamIdentifier"]
    or expires <= datetime.datetime.now(datetime.timezone.utc)
):
    sys.exit("The profile must be an unexpired ad hoc profile for IOS_TEAM_ID and IOS_BUNDLE_ID, with registered devices.")
profile_id = str(uuid.UUID(profile["UUID"])).upper()
with open(sys.argv[2], "wb") as stream:
    plistlib.dump({
        "method": "release-testing",
        "teamID": team,
        "signingStyle": "manual",
        "signingCertificate": "Apple Distribution",
        "provisioningProfiles": {bundle: profile_id},
        "manageAppVersionAndBuildNumber": False,
    }, stream)
print(profile_id)
PY
)"

keychain_password="$(openssl rand -hex 32)"
security create-keychain -p "$keychain_password" "$keychain"
security set-keychain-settings -lut 3600 "$keychain"
security unlock-keychain -p "$keychain_password" "$keychain"
security list-keychains -d user -s "$keychain"
security import "$scratch/distribution.p12" -k "$keychain" -P "$IOS_DIST_P12_PASSWORD" -T /usr/bin/codesign >/dev/null
unset IOS_DIST_P12_PASSWORD
security set-key-partition-list -S apple-tool:,apple: -s -k "$keychain_password" "$keychain" >/dev/null
security find-identity -v -p codesigning "$keychain" | grep -q 'Apple Distribution'

profile_dir="$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"
mkdir -p "$profile_dir"
installed_profile="$profile_dir/$uuid.mobileprovision"
cp "$scratch/profile.mobileprovision" "$installed_profile"

xcodebuild -project "$PROJECT" -scheme "$SCHEME" -configuration Release \
    -destination 'generic/platform=iOS' -archivePath "$archive" \
    CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="Apple Distribution" \
    DEVELOPMENT_TEAM="$IOS_TEAM_ID" PRODUCT_BUNDLE_IDENTIFIER="$IOS_BUNDLE_ID" \
    PROVISIONING_PROFILE_SPECIFIER="$uuid" "OTHER_CODE_SIGN_FLAGS=--keychain $keychain" archive
xcodebuild -exportArchive -archivePath "$archive" -exportPath "$RUNNER_TEMP/ipa" \
    -exportOptionsPlist "$scratch/ExportOptions.plist"

ipa="$RUNNER_TEMP/ipa/FrameLabeler.ipa"
unzip -q "$ipa" -d "$scratch/check"
app="$scratch/check/Payload/FrameLabeler.app"
codesign --verify --strict "$app"
test -f "$app/embedded.mobileprovision"
