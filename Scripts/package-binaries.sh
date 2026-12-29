#!/bin/bash
set -e

VERSION=$1
if [ -z "$VERSION" ]; then
  echo "Usage: $0 <version>"
  exit 1
fi

ROOT_DIR=$(pwd)
BINARIES_DIR="$ROOT_DIR/Binaries"
DIST_DIR="$ROOT_DIR/Dist/$VERSION"
mkdir -p "$DIST_DIR"

for framework in "$BINARIES_DIR"/*.xcframework; do
  name=$(basename "$framework" .xcframework)
  zip_path="$DIST_DIR/$name.xcframework.zip"
  echo "==> Packaging $name ..."
  (cd "$BINARIES_DIR" && zip -r -q "$zip_path" "$(basename "$framework")")
  checksum=$(swift package compute-checksum "$zip_path")
  echo "$name.xcframework.zip  ->  $checksum"
done