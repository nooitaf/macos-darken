#!/usr/bin/env bash
set -euo pipefail

# Packages build/Darken.app into distributable .zip, .dmg, and SHA256SUMS.txt artifacts in dist/.

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

APP_NAME="Darken"
APP_BUNDLE="$REPO_ROOT/build/${APP_NAME}.app"
DIST_DIR="$REPO_ROOT/dist"

if [[ ! -d "$APP_BUNDLE" ]]; then
	echo "Error: $APP_BUNDLE not found. Run ./scripts/build_app.sh first." >&2
	exit 1
fi

APP_VERSION="$(tr -d '[:space:]' < "$REPO_ROOT/VERSION")"
TAG="v${APP_VERSION}"

# Detect whether binary is universal or single-arch for accurate archive naming.
ARCH_INFO="$(lipo -archs "$APP_BUNDLE/Contents/MacOS/${APP_NAME}")"
if [[ "$ARCH_INFO" == *"arm64"* && "$ARCH_INFO" == *"x86_64"* ]]; then
	ARCH_LABEL="universal"
else
	ARCH_LABEL="$(echo "$ARCH_INFO" | tr ' ' '-')"
fi

ZIP_NAME="${APP_NAME}-${TAG}-macos-${ARCH_LABEL}.zip"
DMG_NAME="${APP_NAME}-${TAG}-macos-${ARCH_LABEL}.dmg"

rm -rf "$DIST_DIR"
mkdir -p "$DIST_DIR"

# Use ditto to preserve macOS bundle metadata, symlinks, and code signature.
ditto -c -k --sequesterRsrc --keepParent "$APP_BUNDLE" "$DIST_DIR/$ZIP_NAME"

# Build a drag-to-Applications compressed DMG image.
STAGE_DIR="$(mktemp -d "${TMPDIR:-/tmp}/darken-dmg.XXXXXX")"
trap 'rm -rf "$STAGE_DIR"' EXIT

cp -R "$APP_BUNDLE" "$STAGE_DIR/${APP_NAME}.app"
ln -s /Applications "$STAGE_DIR/Applications"

hdiutil create \
	-volname "${APP_NAME} ${TAG}" \
	-srcfolder "$STAGE_DIR" \
	-ov \
	-format UDZO \
	"$DIST_DIR/$DMG_NAME" >/dev/null

(
	cd "$DIST_DIR"
	shasum -a 256 "$DMG_NAME" "$ZIP_NAME" > SHA256SUMS.txt
)

echo "Packaged release artifacts in $DIST_DIR:"
ls -lh "$DIST_DIR"
