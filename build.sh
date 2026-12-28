#!/bin/zsh
# Builds Drip.app next to this script. "./build.sh install" moves it to ~/Applications.
set -e
cd "${0:A:h}"
mkdir -p Drip.app/Contents/{MacOS,Resources}
cp Info.plist Drip.app/Contents/Info.plist
cp Sources/*.metal Drip.icns Drip.app/Contents/Resources/
nice swiftc -O -target arm64-apple-macos14.2 Sources/*.swift -o Drip.app/Contents/MacOS/Drip
codesign --force --sign - Drip.app
echo "Built $PWD/Drip.app"
if [[ "$1" == install ]]; then
  mkdir -p ~/Applications
  # Moved aside rather than overwritten, so a copy that's running keeps its own files.
  [[ -e ~/Applications/Drip.app ]] && mv ~/Applications/Drip.app "$(mktemp -d)/Drip-old.app"
  mv Drip.app ~/Applications/Drip.app      # moved, so Spotlight only finds one
  echo "Installed ~/Applications/Drip.app"
fi
