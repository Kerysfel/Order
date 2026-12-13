#!/bin/bash
set -euo pipefail

root="$(cd "$(dirname "$0")" && pwd)"
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
arch="$(uname -m)"
sdk="$(xcrun --sdk macosx --show-sdk-path)"
xcrun swiftc -sdk "$sdk" -target "$arch-apple-macosx14.0" -module-cache-path "$scratch/module-cache" \
    -parse-as-library -O -whole-module-optimization \
    "$root"/src/{Model,Database,BackupImport,Store}.swift "$root"/tests/Verify.swift \
    -lsqlite3 -o "$scratch/verify"
"$scratch/verify" "$@"
