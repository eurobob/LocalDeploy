#!/usr/bin/env bash
set -euo pipefail

PROJECT_ROOT="${PROJECT_ROOT:-/Users/rob/work/projects/HighwayCrossingFrog}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MODE="${1:-simulator}"

"$SCRIPT_DIR/direct-build-xcodeproj.sh" \
  "$PROJECT_ROOT/HighwayCrossingFrog.xcodeproj" \
  --target HighwayCrossingFrog \
  --mode "$MODE" \
  --bundle-id com.highwaycrossingfrog.direct
