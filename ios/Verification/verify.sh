#!/usr/bin/env bash
set -euo pipefail
ios_dir="$(cd "$(dirname "$0")/.." && pwd)"
test_dir="$(mktemp -d)"
trap 'rm -rf "$test_dir"' EXIT
swiftc -frontend -parse "$ios_dir"/FrameLabeler/*.swift
swiftc "$ios_dir/FrameLabeler/Contract.swift" "$ios_dir/Verification/Verify.swift" -o "$test_dir/verify"
"$test_dir/verify" "$ios_dir/Examples"
python3 "$ios_dir/Verification/verify_fixture.py" "$ios_dir/Examples"
swift "$ios_dir/Verification/VerifyProject.swift" "$ios_dir"
