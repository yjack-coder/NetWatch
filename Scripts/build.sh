#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
xcodebuild -project NetWatch.xcodeproj -scheme NetWatch -configuration Release \
  -derivedDataPath build build
mkdir -p dist
if /usr/bin/pgrep -fx "${PWD}/dist/NetWatch.app/Contents/MacOS/NetWatch" > /dev/null; then
  print "Build succeeded. Quit the running NetWatch before replacing dist/NetWatch.app, then rerun this script."
  exit 1
fi
ditto build/Build/Products/Release/NetWatch.app dist/NetWatch.app
print "Built: ${PWD}/dist/NetWatch.app"
