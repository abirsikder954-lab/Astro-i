#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

PLIST="$ROOT/AstroIOS/Info.plist"
PROJECT="$ROOT/AstroIOS.xcodeproj/project.pbxproj"

# A stale AppReleaseDisplayVersion (3.1.4) used to make the update checker
# report a newer version forever. Keep the single source of truth.
if /usr/libexec/PlistBuddy -c "Print :AppReleaseDisplayVersion" "$PLIST" >/dev/null 2>&1; then
  echo "FAIL: Info.plist still contains AppReleaseDisplayVersion" >&2
  exit 1
fi

PLIST_VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$PLIST")
PROJECT_VERSION=$(grep -m1 "MARKETING_VERSION = " "$PROJECT" | sed -E 's/.*MARKETING_VERSION = ([^;]+);.*/\1/')
if [[ "$PLIST_VERSION" != "$PROJECT_VERSION" ]]; then
  echo "FAIL: Info.plist version $PLIST_VERSION != project $PROJECT_VERSION" >&2
  exit 1
fi

PLIST_BUILD=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$PLIST")
PROJECT_BUILD=$(grep -m1 "CURRENT_PROJECT_VERSION = " "$PROJECT" | sed -E 's/.*CURRENT_PROJECT_VERSION = ([^;]+);.*/\1/')
if [[ "$PLIST_BUILD" != "$PROJECT_BUILD" ]]; then
  echo "FAIL: Info.plist build $PLIST_BUILD != project $PROJECT_BUILD" >&2
  exit 1
fi

# update.json is what installed apps read for update checks; a release that
# bumps Info.plist but forgets the manifest silently serves a stale version.
MANIFEST="$ROOT/update.json"
MANIFEST_VERSION=$(grep -o '"version"[[:space:]]*:[[:space:]]*"[^"]*"' "$MANIFEST" | head -1 | sed -E 's/.*"([^"]*)"$/\1/')
MANIFEST_BUILD=$(grep -o '"build"[[:space:]]*:[[:space:]]*[0-9][0-9]*' "$MANIFEST" | head -1 | sed -E 's/[^0-9]*([0-9]+)$/\1/')
if [[ "$MANIFEST_VERSION" != "$PLIST_VERSION" ]]; then
  echo "FAIL: update.json version $MANIFEST_VERSION != Info.plist $PLIST_VERSION" >&2
  exit 1
fi
if [[ "$MANIFEST_BUILD" != "$PLIST_BUILD" ]]; then
  echo "FAIL: update.json build $MANIFEST_BUILD != Info.plist $PLIST_BUILD" >&2
  exit 1
fi

# Localization keys must be identical across the three language bundles;
# a missing key renders the raw key string in the UI.
"$ROOT/Tests/check_strings_alignment.sh"

# Issue #3 regression: a bare `Set.contains` function reference passed to
# allSatisfy can resolve to a different overload under whole-module -O.
if rg -n '\.allSatisfy\([A-Za-z0-9_.]+\.contains\)' "$ROOT/AstroIOS" --glob '*.swift' >/dev/null; then
  echo "FAIL: bare contains function reference remains (issue #3)" >&2
  exit 1
fi

# iOS 27 grant-chain hardening guardrails (spec 02-00-ios27-grant-hardening):
# grep-level assertions that lstat/probe/flags/retry hardening stays in place.
bash "$ROOT/Tests/run_sandbox_static_tests.sh"

swiftc -O \
  "$ROOT/AstroIOS/helpers/SupportPolicy.swift" \
  "$ROOT/AstroIOS/helpers/GrantRetry.swift" \
  "$ROOT/AstroIOS/helpers/LaunchServicesStore.swift" \
  "$ROOT/AstroIOS/helpers/ContainerBrowserLogic.swift" \
  "$ROOT/AstroIOS/helpers/FileBrowserMetadata.swift" \
  "$ROOT/AstroIOS/helpers/CleanerCatalog.swift" \
  "$ROOT/AstroIOS/helpers/CleanerSafetyPolicy.swift" \
  "$ROOT/AstroIOS/helpers/CleanerHistory.swift" \
  "$ROOT/AstroIOS/helpers/ActivityHistory.swift" \
  "$ROOT/AstroIOS/helpers/AltStoreSourceAdapter.swift" \
  "$ROOT/AstroIOS/helpers/AppVersionComparison.swift" \
  "$ROOT/AstroIOS/helpers/PackageRepositoryModels.swift" \
  "$ROOT/AstroIOS/helpers/PatchProjectModels.swift" \
  "$ROOT/AstroIOS/helpers/BackupCenter.swift" \
  "$ROOT/AstroIOS/helpers/Pathleak.swift" \
  "$ROOT/AstroIOS/helpers/WallpaperLabModels.swift" \
  "$ROOT/AstroIOS/helpers/TaskCancellation.swift" \
  "$ROOT/AstroIOS/helpers/TempSpaceRegistry.swift" \
  "$ROOT/AstroIOS/helpers/TextPagination.swift" \
  "$ROOT/AstroIOS/helpers/AppUpdateChecker.swift" \
  "$ROOT/AstroIOS/helpers/IdentityComparator.swift" \
  "$ROOT/AstroIOS/helpers/GestaltValueParser.swift" \
  "$ROOT/AstroIOS/helpers/GestaltPlistMerge.swift" \
  "$ROOT/AstroIOS/helpers/BackupMetadataPolicy.swift" \
  "$ROOT/AstroIOS/helpers/GestaltEditPolicy.swift" \
  "$ROOT/AstroIOS/helpers/IOSurfaceUAFProbe.swift" \
  "$ROOT/AstroIOS/helpers/NotificationSoundPolicy.swift" \
  "$ROOT/AstroIOS/helpers/LanguageResolver.swift" \
  "$ROOT/AstroIOS/helpers/OnboardingStore.swift" \
  "$ROOT/AstroIOS/helpers/SQLiteSidecarPolicy.swift" \
  "$ROOT/AstroIOS/helpers/PlistDatePolicy.swift" \
  "$ROOT/AstroIOS/helpers/PermissionPolicy.swift" \
  "$ROOT/AstroIOS/helpers/DeviceCPU.swift" \
  "$ROOT/AstroIOS/helpers/JailbreakDetector.swift" \
  "$ROOT/AstroIOS/helpers/RegionKeyPolicy.swift" \
  "$ROOT/AstroIOS/helpers/RegionTargets.swift" \
  "$ROOT/AstroIOS/helpers/WiFiSharePolicy.swift" \
  "$ROOT/Tests/main.swift" \
  -o "$TMP/policy-tests"

"$TMP/policy-tests"