#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
LOCALDEPLOY_BUILDER_ROOT="${LOCALDEPLOY_BUILDER_ROOT:-$REPO_ROOT/LocalDeployBuilder}"
LOCALDEPLOY_OUTPUT_ROOT="${LOCALDEPLOY_OUTPUT_ROOT:-$REPO_ROOT/LocalDeployBuilds}"
MODE="simulator"
CONFIGURATION="Debug"
TARGET_NAME=""
OUTPUT_NAME=""
BUNDLE_ID_OVERRIDE=""
PROJECT_PATH=""

usage() {
  cat <<'USAGE'
usage: direct-build-xcodeproj.sh <path/to/App.xcodeproj> [options]

Options:
  --target <name>          App target to build. Defaults to the first app target.
  --mode <simulator|device>
  --configuration <name>   Defaults to Debug.
  --output-name <name>     Defaults from product name and mode.
  --bundle-id <id>         Override CFBundleIdentifier.

Environment:
  LOCALDEPLOY_BUILDER_ROOT  Swift package path. Defaults to repo/LocalDeployBuilder.
  LOCALDEPLOY_OUTPUT_ROOT   Output folder. Defaults to repo/LocalDeployBuilds.
  SIGN_IDENTITY            codesign identity. Defaults to ad hoc "-".
  MOBILEPROVISION_PATH     Optional provisioning profile copied to embedded.mobileprovision.
USAGE
}

require_value() {
  if [[ $# -lt 2 ]]; then
    printf 'missing value for %s\n' "$1" >&2
    usage >&2
    exit 64
  fi

  if [[ "$2" == --* ]]; then
    printf 'missing value for %s\n' "$1" >&2
    usage >&2
    exit 64
  fi
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --target)
      require_value "$@"
      TARGET_NAME="$2"
      shift 2
      ;;
    --mode)
      require_value "$@"
      MODE="$2"
      shift 2
      ;;
    --configuration)
      require_value "$@"
      CONFIGURATION="$2"
      shift 2
      ;;
    --output-name)
      require_value "$@"
      OUTPUT_NAME="$2"
      shift 2
      ;;
    --bundle-id)
      require_value "$@"
      BUNDLE_ID_OVERRIDE="$2"
      shift 2
      ;;
    --help|-h)
      usage
      exit 64
      ;;
    *)
      if [[ -z "$PROJECT_PATH" ]]; then
        PROJECT_PATH="$1"
        shift
      else
        printf 'unexpected argument: %s\n' "$1" >&2
        usage >&2
        exit 64
      fi
      ;;
  esac
done

if [[ -z "$PROJECT_PATH" ]]; then
  usage >&2
  exit 64
fi

if ! command -v jq >/dev/null 2>&1; then
  printf 'jq is required for this host-side build script\n' >&2
  exit 69
fi

case "$MODE" in
  simulator)
    SDK_NAME="xrsimulator"
    TARGET_SUFFIX="-simulator"
    SUPPORTED_PLATFORM="XRSimulator"
    ;;
  device)
    SDK_NAME="xros"
    TARGET_SUFFIX=""
    SUPPORTED_PLATFORM="XROS"
    ;;
  *)
    printf 'unknown mode: %s\n' "$MODE" >&2
    usage >&2
    exit 64
    ;;
esac

PROJECT_PATH="$(cd "$(dirname "$PROJECT_PATH")" && pwd)/$(basename "$PROJECT_PATH")"
PROJECT_DIR="$(dirname "$PROJECT_PATH")"
PLAN_ARGS=("$PROJECT_PATH" --configuration "$CONFIGURATION")
if [[ -n "$TARGET_NAME" ]]; then
  PLAN_ARGS+=(--target "$TARGET_NAME")
fi

PLAN_JSON="$(swift run --quiet --package-path "$LOCALDEPLOY_BUILDER_ROOT" localdeploy-build-plan "${PLAN_ARGS[@]}")"

PRODUCT_NAME="$(jq -r '.productName' <<<"$PLAN_JSON")"
MODULE_NAME="$(jq -r '.moduleName' <<<"$PLAN_JSON")"
EXECUTABLE_NAME="$PRODUCT_NAME"
DEPLOYMENT_TARGET="$(jq -r '.deploymentTarget' <<<"$PLAN_JSON")"
BUNDLE_ID="$(jq -r '.bundleIdentifier' <<<"$PLAN_JSON")"
DISPLAY_NAME="$(jq -r '.displayName' <<<"$PLAN_JSON")"
MARKETING_VERSION="$(jq -r '.marketingVersion' <<<"$PLAN_JSON")"
BUILD_NUMBER="$(jq -r '.buildNumber' <<<"$PLAN_JSON")"
SWIFT_VERSION="$(jq -r '.swiftVersion' <<<"$PLAN_JSON")"
INFO_PLIST_PATH="$(jq -r '.infoPlistPath // empty' <<<"$PLAN_JSON")"
SWIFT_LANGUAGE_VERSION="${SWIFT_VERSION%%.*}"

if [[ -n "$BUNDLE_ID_OVERRIDE" ]]; then
  BUNDLE_ID="$BUNDLE_ID_OVERRIDE"
fi

if [[ -z "$OUTPUT_NAME" ]]; then
  if [[ "$MODE" == "device" ]]; then
    OUTPUT_NAME="${PRODUCT_NAME}DirectDevice"
  else
    OUTPUT_NAME="${PRODUCT_NAME}Direct"
  fi
fi

OUT="$LOCALDEPLOY_OUTPUT_ROOT/$OUTPUT_NAME"
APP="$OUT/Build/$PRODUCT_NAME.app"
IPA="$OUT/$OUTPUT_NAME.ipa"
SDK_PATH="$(xcrun --sdk "$SDK_NAME" --show-sdk-path)"
TARGET_TRIPLE="arm64-apple-xros${DEPLOYMENT_TARGET}${TARGET_SUFFIX}"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"

rm -rf "$OUT"
mkdir -p "$APP"
printf '%s\n' "$PLAN_JSON" > "$OUT/build-plan.json"
jq -r '.swiftSourceFiles[]' <<<"$PLAN_JSON" > "$OUT/sources.txt"

SOURCES=()
while IFS= read -r relative_path; do
  SOURCES+=("$PROJECT_DIR/$relative_path")
done < "$OUT/sources.txt"

xcrun --sdk "$SDK_NAME" swiftc \
  -target "$TARGET_TRIPLE" \
  -sdk "$SDK_PATH" \
  -module-name "$MODULE_NAME" \
  -swift-version "$SWIFT_LANGUAGE_VERSION" \
  -D DEBUG \
  -Onone \
  -g \
  "${SOURCES[@]}" \
  -o "$APP/$EXECUTABLE_NAME"

if [[ -n "$INFO_PLIST_PATH" && -f "$PROJECT_DIR/$INFO_PLIST_PATH" ]]; then
  cp "$PROJECT_DIR/$INFO_PLIST_PATH" "$APP/Info.plist"
else
  cat > "$APP/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict/>
</plist>
PLIST
fi

plist="$APP/Info.plist"
plist_set_string() {
  /usr/libexec/PlistBuddy -c "Delete :$1" "$plist" >/dev/null 2>&1 || true
  /usr/libexec/PlistBuddy -c "Add :$1 string $2" "$plist"
}
plist_set_array_single() {
  /usr/libexec/PlistBuddy -c "Delete :$1" "$plist" >/dev/null 2>&1 || true
  /usr/libexec/PlistBuddy -c "Add :$1 array" "$plist"
  /usr/libexec/PlistBuddy -c "Add :$1:0 $2 $3" "$plist"
}

plist_set_string CFBundleDevelopmentRegion en
plist_set_string CFBundleDisplayName "$DISPLAY_NAME"
plist_set_string CFBundleExecutable "$EXECUTABLE_NAME"
plist_set_string CFBundleIdentifier "$BUNDLE_ID"
plist_set_string CFBundleInfoDictionaryVersion 6.0
plist_set_string CFBundleName "$PRODUCT_NAME"
plist_set_string CFBundlePackageType APPL
plist_set_string CFBundleShortVersionString "$MARKETING_VERSION"
plist_set_array_single CFBundleSupportedPlatforms string "$SUPPORTED_PLATFORM"
plist_set_string CFBundleVersion "$BUILD_NUMBER"
plist_set_string MinimumOSVersion "$DEPLOYMENT_TARGET"
plist_set_array_single UIDeviceFamily integer 7

printf 'APPL????' > "$APP/PkgInfo"

if [[ -n "${MOBILEPROVISION_PATH:-}" ]]; then
  cp "$MOBILEPROVISION_PATH" "$APP/embedded.mobileprovision"
fi

codesign --force --sign "$SIGN_IDENTITY" "$APP"

mkdir -p "$OUT/Payload"
cp -R "$APP" "$OUT/Payload/"
(cd "$OUT" && /usr/bin/zip -qry "$IPA" Payload)

plutil -lint "$APP/Info.plist"
file "$APP/$EXECUTABLE_NAME"
otool -l "$APP/$EXECUTABLE_NAME" | rg -A4 'LC_BUILD_VERSION|platform|sdk|minos'
codesign -dv --verbose=4 "$APP" 2>&1 | sed -n '1,32p'
ls -lh "$IPA"
