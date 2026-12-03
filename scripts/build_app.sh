#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

UNIVERSAL=0
for arg in "$@"; do
	case "$arg" in
		--universal)
			UNIVERSAL=1
			;;
		-h|--help)
			echo "Usage: $0 [--universal]"
			exit 0
			;;
		*)
			echo "Error: unknown argument '$arg'" >&2
			exit 1
			;;
	esac
done

APP_NAME="Darken"
APP_BUNDLE="$REPO_ROOT/build/${APP_NAME}.app"
CONTENTS="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS/MacOS"
RESOURCES_DIR="$CONTENTS/Resources"
ICON_SRC="$REPO_ROOT/assets/AppIcon.icns"

VERSION_FILE="$REPO_ROOT/VERSION"
if [[ -f "$VERSION_FILE" ]]; then
	APP_VERSION="$(tr -d '[:space:]' < "$VERSION_FILE")"
else
	APP_VERSION="1.0.0"
fi

if [[ ! "$APP_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$ ]]; then
	echo "Error: invalid semantic version '$APP_VERSION' in VERSION" >&2
	exit 1
fi

BUILD_NUMBER="$(git rev-list --count HEAD 2>/dev/null || echo 1)"

rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

if [[ "$UNIVERSAL" -eq 1 ]]; then
	echo "Building ${APP_NAME} v${APP_VERSION} (universal: arm64 + x86_64)..."
	swift build -c release --triple arm64-apple-macosx
	swift build -c release --triple x86_64-apple-macosx

	ARM_BIN="$(swift build -c release --triple arm64-apple-macosx --show-bin-path)/${APP_NAME}"
	X86_BIN="$(swift build -c release --triple x86_64-apple-macosx --show-bin-path)/${APP_NAME}"

	if [[ ! -x "$ARM_BIN" || ! -x "$X86_BIN" ]]; then
		echo "Error: expected binaries at $ARM_BIN and $X86_BIN" >&2
		exit 1
	fi

	lipo -create "$ARM_BIN" "$X86_BIN" -output "$MACOS_DIR/${APP_NAME}"
else
	echo "Building ${APP_NAME} v${APP_VERSION} (native release)..."
	swift build -c release
	BIN_PATH="$(swift build -c release --show-bin-path)/${APP_NAME}"
	if [[ ! -x "$BIN_PATH" ]]; then
		echo "Error: expected binary at $BIN_PATH" >&2
		exit 1
	fi
	cp "$BIN_PATH" "$MACOS_DIR/${APP_NAME}"
fi

chmod +x "$MACOS_DIR/${APP_NAME}"

if [[ -f "$ICON_SRC" ]]; then
	cp "$ICON_SRC" "$RESOURCES_DIR/AppIcon.icns"
else
	echo "Warning: $ICON_SRC not found; building without custom app icon" >&2
fi

cat > "$CONTENTS/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDevelopmentRegion</key>
	<string>en</string>
	<key>CFBundleDisplayName</key>
	<string>Darken</string>
	<key>CFBundleExecutable</key>
	<string>Darken</string>
	<key>CFBundleIconFile</key>
	<string>AppIcon</string>
	<key>CFBundleIdentifier</key>
	<string>com.github.nooitaf.macos-darken</string>
	<key>CFBundleInfoDictionaryVersion</key>
	<string>6.0</string>
	<key>CFBundleName</key>
	<string>Darken</string>
	<key>CFBundlePackageType</key>
	<string>APPL</string>
	<key>CFBundleShortVersionString</key>
	<string>${APP_VERSION}</string>
	<key>CFBundleVersion</key>
	<string>${BUILD_NUMBER}</string>
	<key>LSMinimumSystemVersion</key>
	<string>13.0</string>
	<key>LSUIElement</key>
	<true/>
	<key>NSHighResolutionCapable</key>
	<true/>
	<key>NSSupportsAutomaticGraphicsSwitching</key>
	<true/>
</dict>
</plist>
EOF

codesign --force --deep --sign - "$APP_BUNDLE"

echo "Built $APP_BUNDLE (v${APP_VERSION}, build ${BUILD_NUMBER})"
