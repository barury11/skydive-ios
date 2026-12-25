#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ "$(uname -s)" != Darwin ]]; then
  echo "The iOS app build requires macOS and Xcode 27. Use WSL for protocol tests." >&2
  exit 1
fi
for tool in python3 git rustup cargo rg xcodegen xcodebuild; do
  command -v "$tool" >/dev/null || { echo "Missing build tool: $tool" >&2; exit 1; }
done
# Drain all output: grep -q can close the pipe before xcodebuild writes its
# build-number line, which makes xcodebuild crash under pipefail.
if [[ "${PLAN_BUILD_HOST:-xcode-27}" == macos-26-intel ]]; then
  xcodebuild -version | grep -E '^Xcode 26[.]6([.]|$)' >/dev/null
  xcrun swiftc --version | grep -E 'Swift version 6[.]3' >/dev/null
else
  xcodebuild -version | grep -E '^Xcode 27(\.|$)' >/dev/null || { echo 'Select Xcode 27 with xcode-select.' >&2; exit 1; }
fi
python3 Scripts/test-bootstrap.py
python3 Scripts/bootstrap.py
export RUSTUP_TOOLCHAIN=1.95.0
rustup toolchain install "$RUSTUP_TOOLCHAIN" --profile minimal
rustup target add --toolchain "$RUSTUP_TOOLCHAIN" aarch64-apple-ios aarch64-apple-ios-sim
if [[ "${PLAN_BUILD_HOST:-xcode-27}" == macos-26-intel ]]; then
  # The pinned manifest uses PackageDescription 6.4 for the .v27 spelling.
  # Keep the actual 27.0 target. Restore the original even if Xcode fails.
  manifest=.build/devicehub/Packages/DeviceHubKit/Package.swift
  lifecycle=.build/devicehub/Packages/DeviceHubKit/Sources/DeviceHubTransport/NativeSessionLifecycle.swift
  client=.build/devicehub/Sources/DeviceHubLive/DeviceHubNativeSessionClient.swift
  original="$(mktemp -d)"
  for path in "$manifest" "$lifecycle" "$client"; do
    cp "$path" "$original/"
  done
  restore_sdk_sources() {
    for path in "$manifest" "$lifecycle" "$client"; do
      cp "$original/$(basename "$path")" "$path"
    done
    rm -f "$original/Package.swift" "$original/NativeSessionLifecycle.swift" "$original/DeviceHubNativeSessionClient.swift"
    rmdir "$original"
  }
  trap restore_sdk_sources EXIT
  for path in "$manifest" "$lifecycle" "$client"; do
    python3 Scripts/plan-sdk26.py "$path"
  done
fi
bash Scripts/build-glide-pairing.sh
case "${SKYDIVE_TUNNEL:-embedded}" in
  embedded) spec=project.yml; project=CellUseDemo.xcodeproj ;;
  wireguard) spec=project-wireguard.yml; project=SkydiveWireGuard.xcodeproj ;;
  *) echo "Invalid SKYDIVE_TUNNEL (expected embedded or wireguard)" >&2; exit 1 ;;
esac
xcodegen generate --spec "$spec"
xcodebuild -resolvePackageDependencies -project "$project" -scheme CellUseDemo
# This compiles the actual device target without importing any signing credentials.
xcodebuild -project "$project" -scheme CellUseDemo \
  -skipMacroValidation \
  -configuration Debug -destination 'generic/platform=iOS' \
  -derivedDataPath .build/DerivedData CODE_SIGNING_ALLOWED=NO build
echo 'Unsigned device app: .build/DerivedData/Build/Products/Debug-iphoneos/CellUseDemo.app'
python3 Scripts/package-unsigned.py
echo "For installation, open $project and select your signing team and connected iPhone."
# Run integration tests after packaging so a failed host-only diagnostic can be
# investigated on the phone. Failure still fails this script and the CI job.
swift test
swift test --package-path Runtime
