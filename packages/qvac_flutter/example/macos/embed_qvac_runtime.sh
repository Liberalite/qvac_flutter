#!/bin/sh
# Xcode build phase: copies a self-contained QVAC runtime folder into the app
# as Contents/Resources/qvac, where QvacRuntime.locate() finds it, and signs
# its native code with the app's own identity. The shipped app then needs
# nothing installed. Make the folder once with:
#
#   cd packages/qvac && dart run qvac:bundle_runtime
#
# QVAC_BUNDLE_DIR points at another folder.
set -eu

arch=$(uname -m)
[ "$arch" = x86_64 ] && arch=x64
src="${QVAC_BUNDLE_DIR:-$HOME/.qvac_flutter/bundle/darwin-$arch}"
dest="$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH/qvac"

if [ ! -f "$src/bare" ] || [ ! -f "$src/bridge.bundle" ] || [ ! -f "$src/worker/index.bundle" ]; then
  echo "warning: No QVAC runtime folder at $src: on-device chat will need an installed runtime. Make one with: cd packages/qvac && dart run qvac:bundle_runtime"
  exit 0
fi

signing=${CODE_SIGNING_ALLOWED:-YES}
identity="${EXPANDED_CODE_SIGN_IDENTITY:--}"
[ -n "$identity" ] || identity=-
timestamp=--timestamp=none
if [ "$identity" != - ] && [ "${CONFIGURATION:-}" = Release ]; then timestamp=--timestamp; fi

# A sandboxed app's child inherits the app's sandbox (Bare.entitlements); in an
# app without the sandbox there is nothing to inherit, so Bare gets no
# entitlements.
entitlements="$SRCROOT/${CODE_SIGN_ENTITLEMENTS:-}"
sandboxed=false
if [ -f "$entitlements" ]; then
  sandboxed=$(/usr/libexec/PlistBuddy -c 'Print :com.apple.security.app-sandbox' "$entitlements" 2>/dev/null || echo false)
fi

# Signing is not byte-for-byte repeatable, and Xcode re-seals the app only when
# a declared output changes, so touch nothing when nothing changed.
stamp="$DERIVED_FILE_DIR/qvac_runtime.stamp"
key=$( (find "$src" -type f -exec stat -f '%N %z %m' {} + | sort
  echo "$signing $identity $timestamp $sandboxed"
  cat "$0" "$SRCROOT/Runner/Bare.entitlements") | shasum -a 256 | cut -d' ' -f1)
if [ -f "$dest/bare" ] && [ -f "$stamp" ] && [ "$(cat "$stamp")" = "$key" ]; then
  echo "The QVAC runtime in the app is up to date."
  exit 0
fi
rm -f "$stamp"

mkdir -p "$dest"
rsync -a --delete "$src/" "$dest/"
echo "Embedded the QVAC runtime from $src ($(du -sh "$dest" | cut -f1))"

if [ "$signing" = NO ]; then
  echo "Code signing is off for this build; the runtime keeps its own signatures."
  mkdir -p "$DERIVED_FILE_DIR" && echo "$key" > "$stamp"
  exit 0
fi

# Every add-on is a Mach-O library that Bare loads with dlopen.
find "$dest" -type f -name '*.bare' -exec codesign --force --sign "$identity" "$timestamp" {} +

if [ "$sandboxed" = true ]; then
  codesign --force --sign "$identity" "$timestamp" --entitlements "$SRCROOT/Runner/Bare.entitlements" "$dest/bare"
else
  codesign --force --sign "$identity" "$timestamp" "$dest/bare"
fi
echo "Signed $(find "$dest" -type f -name '*.bare' | wc -l | tr -d ' ') add-ons and Bare with '$identity' (inherits the App Sandbox: $sandboxed)"
mkdir -p "$DERIVED_FILE_DIR" && echo "$key" > "$stamp"
