#!/bin/zsh
# Command Line Tools ship Swift Testing outside the default search path; full Xcode does not need this.
set -e
cd "${0:A:h}/.."
D=$(xcode-select -p)
if [[ $D == *CommandLineTools* ]]; then
  F=$D/Library/Developer/Frameworks L=$D/Library/Developer/usr/lib
  exec swift test -Xswiftc -F -Xswiftc $F -Xlinker -F -Xlinker $F -Xlinker -rpath -Xlinker $F -Xlinker -rpath -Xlinker $L "$@"
fi
exec swift test "$@"
