#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT"

SDK="/Library/Developer/CommandLineTools/SDKs/MacOSX15.4.sdk"
if [[ ! -d "$SDK" ]]; then
  SDK="$(xcrun --show-sdk-path)"
fi

CACHE="${TIDYMAC_MODULE_CACHE:-$ROOT/.build/modulecache}"
TMP="${TIDYMAC_TMP:-$ROOT/.build/tmp}"
BUILD_DIR="${TIDYMAC_BUILD_DIR:-$ROOT/build}"
mkdir -p "$CACHE" "$TMP" "$BUILD_DIR"

APP="$BUILD_DIR/TidyMac.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
# Show the build date in the standard About panel instead of an internal counter.
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $(date +%Y.%m.%d)" "$APP/Contents/Info.plist"
if [[ -f "$ROOT/Resources/AppIcon.icns" ]]; then
  cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
fi
for lproj in "$ROOT"/Resources/*.lproj; do
  [[ -d "$lproj" ]] && ditto "$lproj" "$APP/Contents/Resources/$(basename "$lproj")"
done
printf 'APPL????' > "$APP/Contents/PkgInfo"

APP_SOURCES=()
while IFS= read -r file; do APP_SOURCES+=("$file"); done < <(find Sources/App Sources/Core Sources/UI Sources/Vendor -name '*.swift' -print | sort)

ARCHS="${TIDYMAC_ARCHS:-arm64 x86_64}"
read -r -a ARCH_LIST <<< "$ARCHS"
APP_BINARIES=()
echo "▸ Compiling TidyMac.app (${#APP_SOURCES[@]} files, ${ARCHS})"
for arch in "${ARCH_LIST[@]}"; do
  out="$TMP/TidyMac-$arch"
  SWIFT_MODULE_CACHE_PATH="$CACHE" CLANG_MODULE_CACHE_PATH="$CACHE" TMPDIR="$TMP" \
    swiftc -sdk "$SDK" \
      -module-cache-path "$CACHE" \
      -target "${arch}-apple-macosx14.0" \
      -swift-version 5 \
      -parse-as-library \
      -O \
      -o "$out" \
      "${APP_SOURCES[@]}"
  APP_BINARIES+=("$out")
done
if (( ${#APP_BINARIES[@]} > 1 )); then
  lipo -create "${APP_BINARIES[@]}" -output "$APP/Contents/MacOS/TidyMac"
else
  cp "${APP_BINARIES[0]}" "$APP/Contents/MacOS/TidyMac"
fi

# Use a stable local signing identity when available so macOS keeps the app's
# menu bar (StatusKit) registration across rebuilds. Fall back to ad-hoc signing.
SIGN_IDENTITY="${TIDYMAC_SIGN_IDENTITY:-TidyMac Dev}"
if security find-identity -v -p codesigning 2>/dev/null | grep -q "\"$SIGN_IDENTITY\""; then
  codesign --force --deep --sign "$SIGN_IDENTITY" "$APP" >/dev/null 2>&1 || true
else
  codesign --force --deep --sign - "$APP" >/dev/null 2>&1 || true
fi
echo "▸ Built $APP"

# Headless CLI for scanning, diagnostics and self-tests.
CORE_SOURCES=()
while IFS= read -r file; do CORE_SOURCES+=("$file"); done < <(find Sources/Core Sources/Vendor -name '*.swift' -print | sort)
CLI_BINARIES=()
for arch in "${ARCH_LIST[@]}"; do
  out="$TMP/tidymac-cli-$arch"
  SWIFT_MODULE_CACHE_PATH="$CACHE" CLANG_MODULE_CACHE_PATH="$CACHE" TMPDIR="$TMP" \
    swiftc -sdk "$SDK" \
      -module-cache-path "$CACHE" \
      -target "${arch}-apple-macosx14.0" \
      -swift-version 5 \
      -parse-as-library \
      -O \
      -o "$out" \
      "${CORE_SOURCES[@]}" Sources/CLI/main.swift
  CLI_BINARIES+=("$out")
done
if (( ${#CLI_BINARIES[@]} > 1 )); then
  lipo -create "${CLI_BINARIES[@]}" -output "$BUILD_DIR/tidymac-cli"
else
  cp "${CLI_BINARIES[0]}" "$BUILD_DIR/tidymac-cli"
fi

echo "▸ Built $BUILD_DIR/tidymac-cli"
echo "▸ Done. Launch with: open $BUILD_DIR/TidyMac.app"
