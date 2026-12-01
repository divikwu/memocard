#!/usr/bin/env bash
set -euo pipefail
memocard_root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$memocard_root"
if [[ "${1:-ios}" != ios ]]; then
  echo 'Usage: build-apple.sh [ios]' >&2
  exit 2
fi
python3 scripts/generate-project.py
memocard_args=(-project apps/apple/MemoCard.xcodeproj -configuration Debug -derivedDataPath build/apple -scheme MemoCardiOS)
if [[ -n "${MEMOCARD_IOS_UDID:-}" && -n "${MEMOCARD_TEAM_ID:-}" ]]; then
  memocard_args+=(-destination "id=$MEMOCARD_IOS_UDID" "DEVELOPMENT_TEAM=$MEMOCARD_TEAM_ID" -allowProvisioningUpdates)
else
  memocard_args+=(-destination 'generic/platform=iOS Simulator' 'CODE_SIGNING_ALLOWED=NO')
fi
xcodebuild "${memocard_args[@]}" build
