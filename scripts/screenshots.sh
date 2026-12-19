#!/bin/zsh
# Regenerates the README screenshots in docs/screenshots/ from a sample board.
# Uses the UI test driver (throwaway app, temp data folder), so it never
# touches your live board. Needs Accessibility and Screen Recording
# permission for your terminal.
set -euo pipefail

REPO="${0:A:h:h}"
exec "${REPO}/scripts/ui-test.sh" --screenshots "${REPO}/docs/screenshots"
