#!/bin/bash
# Installs the latest Smoosh release. SMOOSH_ZIP (a URL) and SMOOSH_DIR override the download and the folder, for testing.
set -euo pipefail

main() {
  local zip="${SMOOSH_ZIP:-https://github.com/CrackedResearcher/smoosh/releases/latest/download/Smoosh.zip}"
  local dir="${SMOOSH_DIR:-/Applications}"

  [ "$(uname -s)" = Darwin ] || fail "Smoosh only runs on a Mac."
  # Not uname, which says x86_64 when the shell itself runs under Rosetta.
  [ "$(sysctl -n hw.optional.arm64 2>/dev/null)" = 1 ] || fail "Smoosh needs a Mac with Apple silicon."
  [ "$(sw_vers -productVersion | cut -d. -f1)" -ge 26 ] || fail "Smoosh needs macOS 26 or newer."
  if [ ! -w "$dir" ]; then
    [ -z "${SMOOSH_DIR:-}" ] || fail "Can't write to $dir."
    dir="$HOME/Applications"
    mkdir -p "$dir"
  fi

  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' EXIT

  echo "Downloading Smoosh..."
  curl -fsSL "$zip" -o "$tmp/Smoosh.zip" || fail "The download failed. Check your connection and try again."
  ditto -x -k "$tmp/Smoosh.zip" "$tmp/new"
  codesign --verify "$tmp/new/Smoosh.app" 2>/dev/null || fail "The download is damaged. Try again."

  local app="$dir/Smoosh.app" new="$dir/.Smoosh.new" old="$dir/.Smoosh.old"
  rm -rf "$new" "$old"
  mv "$tmp/new/Smoosh.app" "$new" || fail "Could not copy Smoosh to $dir."

  local running="^$app/Contents/MacOS/Smoosh"
  pkill -f "$running" 2>/dev/null || true
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    pgrep -f "$running" >/dev/null || break
    sleep 0.2
  done

  # The old app stays until the new one is in place.
  [ ! -e "$app" ] || mv "$app" "$old"
  if ! mv "$new" "$app"; then
    [ ! -e "$old" ] || mv "$old" "$app"
    fail "Could not install Smoosh. Your old copy is still there."
  fi
  rm -rf "$old"

  echo "Installed in $dir."
  if [ -z "${SMOOSH_DIR:-}" ]; then
    open "$dir/Smoosh.app"
    echo "Turn on Accessibility for Smoosh when it asks. Updating? You may need to turn it off and on again."
  fi
}

fail() { echo "$1" >&2; exit 1; }

# Called last, so a download that is cut short runs nothing.
main
