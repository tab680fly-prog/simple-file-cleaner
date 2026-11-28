#!/usr/bin/env bash
# Builds File Cleaner for macOS and packages it as a self-contained
# FileCleaner.app plus a .zip in dist/. Run on a Mac, from the project root:
#
#   ./build-macos.sh
#
# GTK 4, libadwaita and the build tools come from Homebrew (https://brew.sh),
# and any that are missing are installed on the first run. Every library the
# app needs is copied into the bundle, so the finished app runs on Macs
# without Homebrew, on the same version of macOS as the build machine or
# later, and on the same kind of processor (Apple silicon or Intel).
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$PROJECT_DIR"

if [ "$(uname -s)" != "Darwin" ]; then
  echo "This script must be run on macOS." >&2
  exit 1
fi
if ! command -v brew &>/dev/null; then
  echo "Homebrew is required. Install it from https://brew.sh and run this script again." >&2
  exit 1
fi

echo "==> Dependencies"
DEPS=(gtk4 libadwaita adwaita-icon-theme librsvg cmake ninja pkgconf dylibbundler)
MISSING=()
for dep in "${DEPS[@]}"; do
  brew list --formula "$dep" &>/dev/null || MISSING+=("$dep")
done
if [ ${#MISSING[@]} -gt 0 ]; then
  echo "Installing: ${MISSING[*]}"
  brew install "${MISSING[@]}"
fi

BREW="$(brew --prefix)"
ARCH="$(uname -m)"
VERSION="$(sed -n 's/.*APP_VERSION = "\(.*\)";/\1/p' src/main_window.cpp)"
MIN_MACOS="$(sw_vers -productVersion | cut -d. -f1).0"
BUILD="$PROJECT_DIR/build-macos"
DIST="$PROJECT_DIR/dist"
APP="$DIST/FileCleaner.app"
ZIP="$DIST/FileCleaner-macos-$ARCH.zip"

echo "==> Compiling"
export PKG_CONFIG_PATH="$BREW/lib/pkgconfig:$BREW/share/pkgconfig${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}"
cmake -S . -B "$BUILD" -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_DEPLOYMENT_TARGET="$MIN_MACOS" >/dev/null
cmake --build "$BUILD"

echo "==> Packaging"
rm -rf "$APP" "$ZIP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp "$BUILD/file-cleaner" "$APP/Contents/MacOS/FileCleaner"

RES="$APP/Contents/Resources"

# gdk-pixbuf's SVG loader, used to draw the (SVG) icons of the Adwaita
# theme. The app writes its loaders.cache at startup (see
# prepare_bundle_environment() in src/platform.cpp), because that file has
# to hold absolute paths and the app can be moved anywhere.
LOADER_REL="lib/gdk-pixbuf-2.0/2.10.0/loaders"
LOADER_SRC="$(find "$(brew --prefix librsvg)/$LOADER_REL" -name 'libpixbufloader*svg*.so' -print -quit)"
if [ -z "$LOADER_SRC" ]; then
  echo "Could not find librsvg's gdk-pixbuf loader." >&2
  exit 1
fi
mkdir -p "$RES/$LOADER_REL"
cp "$LOADER_SRC" "$RES/$LOADER_REL/"
LOADER="$RES/$LOADER_REL/$(basename "$LOADER_SRC")"
chmod u+w "$LOADER"
install_name_tool -id "@executable_path/../Resources/$LOADER_REL/$(basename "$LOADER_SRC")" "$LOADER" 2>/dev/null

# Copy every Homebrew library the executable and the loader depend on into
# Contents/Frameworks, and point them at those copies.
dylibbundler -of -b -cd \
  -x "$APP/Contents/MacOS/FileCleaner" \
  -x "$LOADER" \
  -d "$APP/Contents/Frameworks" \
  -p "@executable_path/../Frameworks/" \
  -s "$BREW/lib" >/dev/null

# GSettings schemas (used by GTK) and icon themes.
mkdir -p "$RES/share/glib-2.0/schemas"
cp "$BREW"/share/glib-2.0/schemas/*.xml "$RES/share/glib-2.0/schemas/"
"$BREW/bin/glib-compile-schemas" "$RES/share/glib-2.0/schemas"
mkdir -p "$RES/share/icons"
# -L: Homebrew's share/ folders are mostly symlinks into its Cellar, and a
# signed app must not contain links that point outside it.
cp -RL "$(brew --prefix adwaita-icon-theme)/share/icons/Adwaita" "$RES/share/icons/"
cp -RL "$BREW/share/icons/hicolor" "$RES/share/icons/"
mkdir -p "$RES/share/icons/hicolor/scalable/apps"
cp io.github.filecleaner.svg "$RES/share/icons/hicolor/scalable/apps/"
"$BREW/bin/gtk4-update-icon-cache" -q -t -f "$RES/share/icons/Adwaita" 2>/dev/null || true
"$BREW/bin/gtk4-update-icon-cache" -q -t -f "$RES/share/icons/hicolor" 2>/dev/null || true

# Application icon (.icns), drawn from the SVG.
ICONSET="$BUILD/FileCleaner.iconset"
rm -rf "$ICONSET"
mkdir -p "$ICONSET"
for size in 16 32 128 256 512; do
  rsvg-convert -w "$size" -h "$size" io.github.filecleaner.svg -o "$ICONSET/icon_${size}x${size}.png"
  rsvg-convert -w $((size * 2)) -h $((size * 2)) io.github.filecleaner.svg -o "$ICONSET/icon_${size}x${size}@2x.png"
done
iconutil -c icns "$ICONSET" -o "$RES/FileCleaner.icns"

cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleExecutable</key>
  <string>FileCleaner</string>
  <key>CFBundleIdentifier</key>
  <string>io.github.filecleaner</string>
  <key>CFBundleName</key>
  <string>File Cleaner</string>
  <key>CFBundleDisplayName</key>
  <string>File Cleaner</string>
  <key>CFBundleIconFile</key>
  <string>FileCleaner</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>$VERSION</string>
  <key>CFBundleVersion</key>
  <string>$VERSION</string>
  <key>LSMinimumSystemVersion</key>
  <string>$MIN_MACOS</string>
  <key>LSApplicationCategoryType</key>
  <string>public.app-category.utilities</string>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>NSHumanReadableCopyright</key>
  <string>MIT License</string>
</dict>
</plist>
EOF

cp LICENSE "$RES/LICENSE.txt"

# Ad-hoc code signature. Apple silicon Macs refuse to run unsigned code, so
# every library is signed first, then the app itself. This is not a
# Developer ID signature, so Gatekeeper still asks for confirmation the
# first time a downloaded copy is opened (see README.md).
find "$APP/Contents/Frameworks" "$RES/lib" -type f \( -name '*.dylib' -o -name '*.so' \) -print0 |
  xargs -0 codesign --force --sign - --timestamp=none
codesign --force --sign - --timestamp=none "$APP"
# Any symlink left in the bundle must point inside it.
if find "$APP" -type l | grep -q .; then
  find "$APP" -type l -print0 | while IFS= read -r -d '' link; do
    target="$(cd "$(dirname "$link")" && realpath "$(readlink "$link")" 2>/dev/null || true)"
    case "$target" in
      "$APP"/*) ;;
      *) echo "Symlink points outside the app: $link -> $(readlink "$link")" >&2 ;;
    esac
  done
fi
codesign --verify --strict --verbose=2 "$APP"

(cd "$DIST" && ditto -c -k --sequesterRsrc --keepParent FileCleaner.app "$(basename "$ZIP")")

echo ""
echo "==> Done"
echo "    App: $APP"
echo "    Zip: $ZIP ($(du -h "$ZIP" | cut -f1))"
echo "    Requires macOS $MIN_MACOS or later on $ARCH."
