#!/bin/bash
# Downloads the Lectern source, builds it and installs it to ~/Applications.
#   curl -fsSL https://raw.githubusercontent.com/yukiyuriweb/lectern/main/install.sh | bash
set -euo pipefail

REPO=yukiyuriweb/lectern
BRANCH=${LECTERN_BRANCH:-main}

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "Lectern runs on macOS only." >&2
  exit 1
fi

if [[ "$(uname -m)" != "arm64" ]]; then
  echo "Lectern requires a Mac with Apple Silicon." >&2
  exit 1
fi

major=$(sw_vers -productVersion | cut -d. -f1)
if (( major < 27 )); then
  echo "Lectern needs macOS 27 or later (this Mac runs $(sw_vers -productVersion))." >&2
  exit 1
fi

if ! xcode-select -p >/dev/null 2>&1 || ! xcrun --find swift >/dev/null 2>&1; then
  echo "Swift was not found. Install Xcode from the App Store first, then select it:" >&2
  echo "  sudo xcode-select -s /Applications/Xcode.app/Contents/Developer" >&2
  exit 1
fi

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

echo "Downloading $REPO ($BRANCH)..."
curl -fsSL "https://github.com/$REPO/archive/refs/heads/$BRANCH.tar.gz" | tar -xz -C "$work" --strip-components 1

echo "Building..."
"$work/build.sh" --install
