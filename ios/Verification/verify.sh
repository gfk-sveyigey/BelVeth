#!/usr/bin/env bash
set -euo pipefail
ios_dir="$(cd "$(dirname "$0")/.." && pwd)"
test_dir="$(mktemp -d)"
trap 'rm -rf "$test_dir"' EXIT
swiftc -frontend -parse "$ios_dir"/FrameLabeler/*.swift
swiftc -frontend -parse "$ios_dir"/DownloadWidget/*.swift
swiftc "$ios_dir/FrameLabeler/Contract.swift" "$ios_dir/FrameLabeler/Redirects.swift" \
    "$ios_dir/FrameLabeler/FrameEditing.swift" "$ios_dir/FrameLabeler/VideoQuality.swift" "$ios_dir/FrameLabeler/DownloadState.swift" \
    "$ios_dir/FrameLabeler/ImportStorage.swift" "$ios_dir/Verification/Verify.swift" \
    "$ios_dir/Verification/VerifyRedirects.swift" "$ios_dir/Verification/VerifyImports.swift" \
    "$ios_dir/Verification/VerifyWorkflow.swift" "$ios_dir/Verification/VerifySheets.swift" "$ios_dir/Verification/VerifyVideoQuality.swift" -o "$test_dir/verify"
"$test_dir/verify" "$ios_dir/Examples"
swift "$ios_dir/Verification/VerifyProject.swift" "$ios_dir"
if [[ "$(uname -s)" == Darwin ]]; then
    swiftc "$ios_dir/FrameLabeler/Contract.swift" "$ios_dir/FrameLabeler/FrameEditing.swift" "$ios_dir/FrameLabeler/Redirects.swift" \
        "$ios_dir/FrameLabeler/VideoQuality.swift" "$ios_dir/FrameLabeler/Video.swift" "$ios_dir/Verification/VerifyDecode.swift" -o "$test_dir/verify-decode"
    "$test_dir/verify-decode" "$ios_dir/Verification/Fixtures"
    swiftc "$ios_dir/FrameLabeler/Contract.swift" "$ios_dir/FrameLabeler/FrameEditing.swift" \
        "$ios_dir/FrameLabeler/BackgroundTransport.swift" "$ios_dir/Verification/VerifyTransferStorage.swift" -o "$test_dir/verify-transfer"
    "$test_dir/verify-transfer"
fi
