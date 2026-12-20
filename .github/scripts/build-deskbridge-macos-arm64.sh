#!/usr/bin/env bash
# Build the DeskBridge preview from an isolated checkout on an Apple Silicon Mac.
set -euo pipefail

cd "$(dirname "$0")/../.."
if [[ "$(uname -s)/$(uname -m)" != Darwin/arm64 ]]; then
  echo 'Run this in an arm64 shell on an Apple Silicon Mac.' >&2
  exit 1
fi

missing=0
require() {
  if ! "$@" >/dev/null 2>&1; then
    printf 'Missing or not ready: %s\n' "$*" >&2
    missing=1
  fi
}
require xcodebuild -version
require xcrun --sdk macosx --show-sdk-path
require command -v python3
require command -v pkg-config
require command -v nasm
require command -v pod
require command -v gsed
require command -v flutter
rust_toolchain=1.81
pilot_args=()
preview_name=deskbridge-macos-arm64-preview
if [[ "${DESKBRIDGE_BUILD_UDP_MEDIA:-0}" == 1 ]]; then
  rust_toolchain=1.90
  pilot_args=(--udp-media-relay)
  preview_name=deskbridge-macos-arm64-udp-media-pilot
fi
require rustup run "$rust_toolchain" rustc --version
require test -x "${VCPKG_ROOT:-}/vcpkg"
require test -f libs/hbb_common/Cargo.toml
for file in src/bridge_generated.rs src/bridge_generated.io.rs \
  flutter/lib/generated_bridge.dart flutter/lib/generated_bridge.freezed.dart \
  flutter/macos/Runner/bridge_generated.h; do
  require test -s "$file"
done
[[ "$missing" == 0 ]] || exit 1
if [[ "${1:-}" == --check ]]; then
  echo 'Mac build prerequisites are available.'
  exit 0
fi
[[ $# == 0 ]] || { echo 'Usage: build-deskbridge-macos-arm64.sh [--check]' >&2; exit 2; }

export RUSTUP_TOOLCHAIN="$rust_toolchain"
export MACOSX_DEPLOYMENT_TARGET=12.3
# The shared upstream compatibility script calls bare `sed -i`.
sed_shim=$(mktemp -d)
trap 'rm -f -- "$sed_shim/sed" && rmdir -- "$sed_shim"' EXIT
ln -s "$(command -v gsed)" "$sed_shim/sed"
PATH="$sed_shim:$PATH" bash .github/patches/apply_flutter_3.44_source_patches.sh
flutter config --no-enable-swift-package-manager

# Keep the target in sync with ScreenCaptureKit and the upstream macOS arm64 job.
gsed -i -E 's/MACOSX_DEPLOYMENT_TARGET=[0-9.]+/MACOSX_DEPLOYMENT_TARGET=12.3/' build.py
gsed -i -E "s/platform :osx, '[^']+'/platform :osx, '12.3'/" flutter/macos/Podfile
gsed -i -E 's/osx_minimum_system_version = "[0-9.]+"/osx_minimum_system_version = "12.3"/' Cargo.toml
gsed -i -E 's/MACOSX_DEPLOYMENT_TARGET = [0-9.]+;/MACOSX_DEPLOYMENT_TARGET = 12.3;/' flutter/macos/Runner.xcodeproj/project.pbxproj

"$VCPKG_ROOT/vcpkg" install --triplet arm64-osx --host-triplet arm64-osx \
  --x-install-root="$VCPKG_ROOT/installed"
python3 build.py --flutter --hwcodec --unix-file-copy-paste --screencapturekit ${pilot_args[@]+"${pilot_args[@]}"}

app=flutter/build/macos/Build/Products/Release/RustDesk.app
for binary in "$app/Contents/MacOS/RustDesk" "$app/Contents/MacOS/service" target/release/librustdesk.dylib; do
  lipo -verify_arch arm64 "$binary"
done
# ditto keeps Apple bundle metadata and framework symlinks intact across downloads.
output="$PWD/flutter/build/$preview_name.zip"
ditto -c -k --keepParent "$app" "$output"
shasum -a 256 "$output"
