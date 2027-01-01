#!/bin/zsh
# Builds dist/ShiftMate.app and dist/ShiftMate.zip.
#   scripts/build-app.sh             the app
#   scripts/build-app.sh --fixture   the small test window used for manual checks
# SIGN_IDENTITY="Developer ID Application: …" signs with a real certificate; the default is ad-hoc.
set -euo pipefail

project_dir="${0:A:h:h}"
cd "$project_dir"

if [[ "$(uname -s)" != "Darwin" ]]; then
  print -u2 "ShiftMate needs macOS."
  exit 1
fi
if ! command -v swift >/dev/null || ! command -v codesign >/dev/null; then
  print -u2 "Install Xcode or the Xcode Command Line Tools before building."
  exit 1
fi

case "${1:-}" in
  "")        product="ShiftMate"; plist="Resources/Info.plist" ;;
  --fixture) product="AXFixture"; plist="Resources/FixtureInfo.plist" ;;
  *) print -u2 "Usage: scripts/build-app.sh [--fixture]"; exit 2 ;;
esac

# No debug info and a remapped source root: the binary must not carry the builder's folder names.
flags=(-c release --product "$product" -Xswiftc -gnone -Xswiftc -file-prefix-map -Xswiftc "$project_dir=." -Xlinker -S)
# TYPING_TEST=1 adds a key-pressing helper for checks in real apps. Never publish such a build.
[[ -n "${TYPING_TEST:-}" ]] && flags+=(-Xswiftc -DTYPING_TEST)
if swift build "${flags[@]}" --arch arm64 --arch x86_64; then
  binary="$(swift build "${flags[@]}" --arch arm64 --arch x86_64 --show-bin-path)/$product"
else
  print -u2 "Universal build failed; building for this Mac only."
  swift build "${flags[@]}"
  binary="$(swift build "${flags[@]}" --show-bin-path)/$product"
fi

plutil -lint "$plist"
bundle="dist/$product.app"
rm -rf "$bundle"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
cp "$binary" "$bundle/Contents/MacOS/$product"
cp "$plist" "$bundle/Contents/Info.plist"
if [[ "$product" == "ShiftMate" && -f Resources/AppIcon.icns ]]; then
  cp Resources/AppIcon.icns "$bundle/Contents/Resources/AppIcon.icns"
fi
cp LICENSE "$bundle/Contents/Resources/LICENSE"
chmod 755 "$bundle/Contents/MacOS/$product"

if LC_ALL=C grep -a -q -F -- "$HOME" "$bundle/Contents/MacOS/$product"; then
  print -u2 "The binary contains the path of this home folder. Refusing to package it."
  exit 1
fi

codesign --force --sign "${SIGN_IDENTITY:--}" --timestamp=none "$bundle"
codesign --verify --strict --verbose=2 "$bundle"
rm -f "dist/$product.zip"
ditto -c -k --keepParent "$bundle" "dist/$product.zip"
unzip -tq "dist/$product.zip"
print "$project_dir/$bundle"
