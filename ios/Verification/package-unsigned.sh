#!/usr/bin/env bash
set -euo pipefail

app="$RUNNER_TEMP/FrameLabeler.xcarchive/Products/Applications/FrameLabeler.app"
scratch="$(mktemp -d "$RUNNER_TEMP/ipa.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
mkdir "$scratch/Payload"
ditto "$app" "$scratch/Payload/FrameLabeler.app"
app="$scratch/Payload/FrameLabeler.app"
test -x "$app/FrameLabeler"
test "$(xcrun lipo -archs "$app/FrameLabeler")" = arm64
xcrun vtool -show-build "$app/FrameLabeler" | tee "$scratch/build-version"
grep -Eq 'platform +IOS$' "$scratch/build-version"
test ! -e "$app/_CodeSignature"
test ! -e "$app/embedded.mobileprovision"
widget="$app/PlugIns/DownloadWidget.appex"
test -x "$widget/DownloadWidget"
test "$(xcrun lipo -archs "$widget/DownloadWidget")" = arm64
xcrun vtool -show-build "$widget/DownloadWidget" > "$scratch/widget-build-version"
grep -Eq 'platform +IOS$' "$scratch/widget-build-version"
test ! -e "$widget/_CodeSignature"
test ! -e "$widget/embedded.mobileprovision"
test "$(/usr/libexec/PlistBuddy -c 'Print :NSSupportsLiveActivities' "$app/Info.plist")" = true
test "$(/usr/libexec/PlistBuddy -c 'Print :NSExtension:NSExtensionPointIdentifier' "$widget/Info.plist")" = com.apple.widgetkit-extension
test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$app/Info.plist")" = "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$widget/Info.plist")"
test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$app/Info.plist")" != 1
test "$(/usr/libexec/PlistBuddy -c 'Print :BelVethBuildCommit' "$app/Info.plist")" = "$GITHUB_SHA"
test "$(/usr/libexec/PlistBuddy -c 'Print :BelVethBuildCommit' "$widget/Info.plist")" = "$GITHUB_SHA"
test ! -e "$app/ui-fixture.mp4"
test ! -e "$app/local-fixture.mp4"
test ! -e "$app/local-task.json"
(
    cd "$scratch"
    /usr/bin/zip -qry "$RUNNER_TEMP/FrameLabeler-UNSIGNED.ipa" Payload
)
unzip -t "$RUNNER_TEMP/FrameLabeler-UNSIGNED.ipa"
