#!/bin/bash

# Exit on error
set -e

PACKAGE="hifiberry-squeezelite"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
SRC_DIR="$SCRIPT_DIR/src"
BUILD_ROOT="/tmp/${PACKAGE}-build"
BUILD_DIR="${BUILD_ROOT}/src"

echo "Building $PACKAGE for arm64 (cross-compilation)..."

# Build out of tree so the source tree in the repository stays clean
rm -rf "$BUILD_ROOT"
mkdir -p "$BUILD_DIR"
cp -r "$SRC_DIR/." "$BUILD_DIR/"

cd "$BUILD_DIR"
dpkg-buildpackage -b -us -uc -a arm64

# Move the resulting package next to this script
mv "$BUILD_ROOT"/*.deb "$SCRIPT_DIR/"

echo "Package built successfully:"
ls -la "$SCRIPT_DIR"/*.deb

rm -rf "$BUILD_ROOT"
