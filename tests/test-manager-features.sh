#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
sources=()
for source in Sources/*.swift; do
    if [[ "$source" != Sources/ManagerApp.swift ]]; then sources+=("$source"); fi
done
xcrun swiftc -swift-version 5 -parse-as-library "${sources[@]}" tests/{ManagerFeatureChecks,GameSettingsChecks,StorageChecks}.swift -o .build/manager-feature-checks
.build/manager-feature-checks
python3 tests/test-update-packaging.py
