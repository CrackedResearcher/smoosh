#!/bin/bash
# Installs the latest Smoosh release. SMOOSH_ZIP and SMOOSH_DIR override the download and the folder, for testing.
set -euo pipefail

main() {
  local zip="${SMOOSH_ZIP:-https://github.com/CrackedResearcher/smoosh/releases/latest/download/Smoosh.zip}"
  local dir="${SMOOSH_DIR:-/Applications}"

  [ "$(uname -s)" = Darwin ] || fail "Smoosh only runs on a Mac."
  [ "$(uname -m)" = arm64 ] || fail "Smoosh needs a Mac with Apple silicon."
  [ "$(sw_vers -productVersion | cut -d. -f1)" -ge 26 ] || fail "Smoosh needs macOS 26 or newer."
  if [ ! -w "$dir" ]; then dir="$HOME/Applications"; mkdir -p "$dir"; fi

  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' EXIT

  echo "Downloading Smoosh..."
  curl -fsSL "$zip" -o "$tmp/Smoosh.zip" || fail "The download failed. Check your connection and try again."
  ditto -x -k "$tmp/Smoosh.zip" "$tmp/new"
  codesign --verify "$tmp/new/Smoosh.app" 2>/dev/null || fail "The download is damaged. Try again."

  pkill -f "^$dir/Smoosh.app/Contents/MacOS/Smoosh" 2>/dev/null || true
  rm -rf "$dir/Smoosh.app"
  mv "$tmp/new/Smoosh.app" "$dir/Smoosh.app"

  echo "Installed in $dir."
  if [ -z "${SMOOSH_DIR:-}" ]; then
    open "$dir/Smoosh.app"
    echo "Turn on Accessibility for Smoosh when it asks. Updating? You may need to turn it off and on again."
  fi
}

fail() { echo "$1" >&2; exit 1; }

# Called last, so a download that is cut short runs nothing.
main
