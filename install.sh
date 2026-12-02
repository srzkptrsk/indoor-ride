#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")"

APP_NAME="IndoorRide.app"
DEST_DIR="/Applications"
DEST_APP="$DEST_DIR/$APP_NAME"
LAUNCH_AFTER_INSTALL=true

for arg in "$@"; do
  case "$arg" in
    --no-launch)
      LAUNCH_AFTER_INSTALL=false
      ;;
    *)
      echo "Unknown option: $arg" >&2
      echo "Usage: ./install.sh [--no-launch]" >&2
      exit 1
      ;;
  esac
done

BUILD_DIR=$(mktemp -d)
trap 'rm -rf "$BUILD_DIR"' EXIT

echo "Running unit tests..."
./test-parser.sh

echo "Building IndoorRide (Release)..."
xcodebuild \
  -project IndoorRide.xcodeproj \
  -scheme IndoorRide \
  -configuration Release \
  -derivedDataPath "$BUILD_DIR" \
  -quiet \
  build

BUILT_APP="$BUILD_DIR/Build/Products/Release/$APP_NAME"
if [ ! -d "$BUILT_APP" ]; then
  echo "Error: built app not found at $BUILT_APP" >&2
  exit 1
fi

if pgrep -x "IndoorRide" >/dev/null 2>&1; then
  echo "Stopping running IndoorRide..."
  osascript -e 'tell application id "com.piatrouski.indoorride" to quit' >/dev/null 2>&1 || true
  osascript -e 'tell application id "local.indoorride.mac" to quit' >/dev/null 2>&1 || true
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    if ! pgrep -x "IndoorRide" >/dev/null 2>&1; then
      break
    fi
    sleep 0.3
  done
fi

echo "Installing to $DEST_APP..."
rm -rf "$DEST_APP"
ditto "$BUILT_APP" "$DEST_APP"

echo "Installed: $DEST_APP"

if [ "$LAUNCH_AFTER_INSTALL" = true ]; then
  echo "Launching IndoorRide..."
  open "$DEST_APP"
fi
