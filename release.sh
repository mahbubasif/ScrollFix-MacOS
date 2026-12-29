#!/bin/zsh
# Packages ScrollFix for a GitHub release: a zip in ./dist that runs on Apple Silicon and Intel.
# Doesn't touch ./build or the installed app.
set -euo pipefail
cd "$(dirname "$0")"

./test.sh
rm -rf dist
APP=dist/ScrollFix.app ARCHS="arm64 x86_64" ./build.sh

VERSION="$(plutil -extract CFBundleShortVersionString raw dist/ScrollFix.app/Contents/Info.plist)"
cd dist
ditto -c -k --keepParent ScrollFix.app "ScrollFix-$VERSION.zip"
rm -rf ScrollFix.app
shasum -a 256 "ScrollFix-$VERSION.zip"
