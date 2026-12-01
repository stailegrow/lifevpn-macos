#!/usr/bin/env bash
# Run the real utun setup and cleanup on a disposable macOS runner.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TEMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TEMP_DIR"' EXIT

# The test shares a file with the private helper implementation, so the
# shipping binary needs no new commands or privileged testing hooks.
cat "$ROOT/Sources/LifeVPN/Core/TunHelper.swift" "$ROOT/Scripts/tunnel-smoke.swift" > "$TEMP_DIR/main.swift"
swiftc "$ROOT/Sources/LifeVPN/Core/TunShared.swift" \
       "$ROOT/Sources/LifeVPN/Core/Localization.swift" \
       "$TEMP_DIR/main.swift" -o "$TEMP_DIR/check-tunnel"
sudo -n "$TEMP_DIR/check-tunnel"
