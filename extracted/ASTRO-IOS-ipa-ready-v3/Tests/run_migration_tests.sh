#!/bin/bash
# Migration engine verification (stage 2). Compiles the migration subsystem
# without UIKit-dependent files and runs the synthetic-container harness.
set -e
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# swiftc rejects non-.swift input files; the .txt harness follows the
# verify_filereplace convention (cp first, compile the copy).
HARNESS="$TMP/main.swift"
cp "$ROOT/Tests/verify_migration_main.swift.txt" "$HARNESS"

swiftc -O \
  "$ROOT/AstroIOS/helpers/MigrationModels.swift" \
  "$ROOT/AstroIOS/helpers/MigrationTreeScanner.swift" \
  "$ROOT/AstroIOS/helpers/MigrationFileCopy.swift" \
  "$ROOT/AstroIOS/helpers/MigrationCheckpointStore.swift" \
  "$ROOT/AstroIOS/helpers/MigrationResumeService.swift" \
  "$ROOT/AstroIOS/helpers/MigrationAppResolver.swift" \
  "$ROOT/AstroIOS/helpers/MigrationEngine.swift" \
  "$ROOT/AstroIOS/helpers/TaskCancellation.swift" \
  "$ROOT/AstroIOS/helpers/LaunchArtworkRenderer.swift" \
  "$HARNESS" \
  -o "$TMP/migration-tests"

"$TMP/migration-tests"
