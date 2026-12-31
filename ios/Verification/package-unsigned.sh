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
test ! -e "$app/local-fixture.mp4"
test ! -e "$app/local-task.json"
(
    cd "$scratch"
    /usr/bin/zip -qry "$RUNNER_TEMP/FrameLabeler-UNSIGNED.ipa" Payload
)
unzip -t "$RUNNER_TEMP/FrameLabeler-UNSIGNED.ipa"
