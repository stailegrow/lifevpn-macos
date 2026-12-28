#!/usr/bin/env bash
# Offline product-specific release discovery and Ed25519 verification checks.
# Compile the production updater and its actual dependencies, not a second implementation.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/life-release-check.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
swiftc -swift-version 6 \
  "$ROOT/Sources/LifeVPN/Core/Localization.swift" \
  "$ROOT/Sources/LifeVPN/Core/AppVersion.swift" \
  "$ROOT/Sources/LifeVPN/Core/ReleaseDiscovery.swift" \
  "$ROOT/Sources/LifeVPN/Core/Updater.swift" \
  "$ROOT/Tests/ReleaseDiscoveryCheck.swift" \
  -o "$TMP/check"
"$TMP/check"
