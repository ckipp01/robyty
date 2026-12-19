#!/bin/zsh
# Local end-to-end UI tests. Builds a throwaway copy of the app (separate
# bundle id, temp data folder per test) and drives it with real key events.
# Never touches ~/Applications or your live board. Not run in CI: it needs
# Accessibility permission for your terminal.
# Extra args go to the driver (example: --filter tab).
set -euo pipefail

REPO="${0:A:h:h}"
cd "${REPO}"

# Same SwiftUI-macro SDK fallback as scripts/build.sh.
DEV_DIR="$(xcode-select -p)"
if [[ -z "${SDKROOT:-}" && "${DEV_DIR}" == *CommandLineTools* ]] \
  && [[ -z "$(find "${DEV_DIR}" -name 'libSwiftUIMacros*' -print -quit 2>/dev/null)" ]]; then
  FALLBACK_SDK="$(ls -d "${DEV_DIR}"/SDKs/MacOSX26.*.sdk 2>/dev/null | sort -V | tail -1)"
  [[ -n "${FALLBACK_SDK}" ]] && export SDKROOT="${FALLBACK_SDK}"
fi

echo "→ Building app and UI test driver"
swift build --product Robyty
swift build --product RobytyUITests
BIN_DIR="$(swift build --show-bin-path)"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/robyty-uitest.XXXXXX")"
trap 'rm -rf "${WORK}"' EXIT
APP="${WORK}/RobytyUITest.app"
mkdir -p "${APP}/Contents/MacOS"
cp "${BIN_DIR}/Robyty" "${APP}/Contents/MacOS/Robyty"
cp Info.plist "${APP}/Contents/Info.plist"
# Own bundle id so it never shares defaults (board folder, status item) with
# the installed app.
plutil -replace CFBundleIdentifier -string "com.chriskipp.robyty.uitest" "${APP}/Contents/Info.plist"
plutil -replace CFBundleName -string "RobytyUITest" "${APP}/Contents/Info.plist"
codesign --force --sign - "${APP}" >/dev/null 2>&1

echo "→ Робити UI tests (don't use the mouse or keyboard while they run)"
"${BIN_DIR}/RobytyUITests" "${APP}" "$@"
