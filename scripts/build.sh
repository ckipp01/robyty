#!/bin/zsh
# Build Robyty.app into ~/Applications and install a login LaunchAgent.
set -euo pipefail

REPO="${0:A:h:h}"
APP_DIR="${HOME}/Applications/Robyty.app"
MACOS_DIR="${APP_DIR}/Contents/MacOS"
PLIST_LABEL="com.chriskipp.robyty"
PLIST_DEST="${HOME}/Library/LaunchAgents/${PLIST_LABEL}.plist"
LOG_DIR="${HOME}/Library/Logs/Robyty"

echo "→ Building Robyty (release)"
cd "${REPO}"

# Command Line Tools (no Xcode) ship without the SwiftUI macro plugin. On the
# macOS 27 SDK, @State is a macro and fails to expand there, so fall back to
# the newest macOS 26 SDK, where it is still a plain property wrapper.
# Xcode users, or anyone setting SDKROOT themselves, are left alone.
DEV_DIR="$(xcode-select -p)"
if [[ -z "${SDKROOT:-}" && "${DEV_DIR}" == *CommandLineTools* ]] \
  && [[ -z "$(find "${DEV_DIR}" -name 'libSwiftUIMacros*' -print -quit 2>/dev/null)" ]]; then
  FALLBACK_SDK="$(ls -d "${DEV_DIR}"/SDKs/MacOSX26.*.sdk 2>/dev/null | sort -V | tail -1)"
  if [[ -n "${FALLBACK_SDK}" ]]; then
    echo "  (no SwiftUI macro plugin; building against ${FALLBACK_SDK:t})"
    export SDKROOT="${FALLBACK_SDK}"
  else
    echo "Command Line Tools lack the SwiftUI macro plugin and no macOS 26 SDK is installed." >&2
    echo "Install Xcode, or set SDKROOT to a macOS 26 SDK." >&2
    exit 1
  fi
fi
swift build -c release --product Robyty

BIN="${REPO}/.build/release/Robyty"
if [[ ! -x "${BIN}" ]]; then
  echo "Build failed: ${BIN} missing" >&2
  exit 1
fi

echo "→ Installing ${APP_DIR}"
rm -rf "${APP_DIR}"
mkdir -p "${MACOS_DIR}" "${APP_DIR}/Contents/Resources"
cp "${BIN}" "${MACOS_DIR}/Robyty"
cp "${REPO}/Info.plist" "${APP_DIR}/Contents/Info.plist"
if [[ -f "${REPO}/Assets/AppIcon.icns" ]]; then
  cp "${REPO}/Assets/AppIcon.icns" "${APP_DIR}/Contents/Resources/AppIcon.icns"
fi
chmod +x "${MACOS_DIR}/Robyty"

# Ad-hoc sign so macOS will launch a local unsigned SwiftPM binary.
codesign --force --sign - --identifier "${PLIST_LABEL}" "${APP_DIR}" >/dev/null

echo "→ Login LaunchAgent (${PLIST_LABEL})"
mkdir -p "${LOG_DIR}"
cat >"${PLIST_DEST}" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>${PLIST_LABEL}</string>
  <key>ProgramArguments</key>
  <array>
    <string>/usr/bin/open</string>
    <string>-a</string>
    <string>${APP_DIR}</string>
  </array>
  <key>RunAtLoad</key>
  <true/>
</dict>
</plist>
EOF

launchctl bootout "gui/$(id -u)/${PLIST_LABEL}" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "${PLIST_DEST}"

echo "→ Launching"
open -a "${APP_DIR}"
echo "Робити installed. Dock icon, menu-bar ring, hotkey ⌃⌥D."
