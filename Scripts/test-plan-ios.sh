#!/usr/bin/env bash
# Quick type check for the Apple-facing session code. This also runs on the
# Xcode 26 pool. Only the full device job compiles and packages DeviceHub.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
sdk="$(xcrun --sdk iphoneos --show-sdk-path)"
args=(-swift-version 6 -strict-concurrency=complete -target arm64-apple-ios26.0 -sdk "$sdk" -parse-as-library)
xcrun swiftc "${args[@]}" -emit-module -module-name CellUse Sources/CellUse/*.swift -emit-module-path "$tmp/CellUse.swiftmodule"
xcrun swiftc "${args[@]}" -typecheck -module-name CellUseTunnel Sources/CellUseTunnel/*.swift
xcrun swiftc "${args[@]}" -typecheck -module-name PhoneIsland -application-extension \
  Examples/SharedBrand/*.swift Examples/SkydiveActivity/*.swift
# Supply only the shape of the phone connection. Never link the test double
# into the app. No network calls, signing identities or physical devices.
cat >"$tmp/PhoneFixture.swift" <<'SWIFT'
import Foundation
import UIKit
import SwiftUI
import CellUse
enum GlideReconnectError: Error { case tunnel, unavailable, choose, pairing, network, portrait, busy }
enum ButtonKind { case home }
enum DemoCommand { case buttonTap(ButtonKind), event(PhoneInputEvent) }
struct CellUseRuntime {
    static func nativeCommand(_ event: PhoneInputEvent,width:Int,height:Int) -> DemoCommand { .event(event) }
}
@MainActor final class DemoPhone {
    struct ID: Equatable { let rawValue:UUID }
    let id = ID(rawValue:UUID())
    func command(_ command:DemoCommand) async throws {}
}
struct DemoFrame {
    struct Metadata {
        enum Orientation { case portrait, landscape }
        let orientation:Orientation
        let receivedAt:Date
    }
    let metadata:Metadata
    let image:CGImage
}
@MainActor final class ProbeModel {
    var session: DemoPhone?
    var latestFrame: DemoFrame?
    var liveFrameSignal: AsyncStream<Void>.Continuation?
    var backgrounded = false
    var closing = false
    var phoneReady = false
    var readyToStream = false
    var inputReady = false
    var hasSession:Bool { session != nil }
    func restorePhone() async throws {}
    func stop() async {}
    func sceneChanged(isBackground:Bool,streamingAudio:Bool) {}
}
struct PhoneSetup: View {
    let model:ProbeModel
    var body: some View { EmptyView() }
}
SWIFT
cd Examples/CellUseDemo
sed -E '/^import (DeviceHubClient|DeviceHubCore|DeviceHubMedia|CellUseRuntime)$/d' LiveSession.swift > "$tmp/LiveSession.swift"
xcrun swiftc "${args[@]}" -I "$tmp" -typecheck -module-name PhoneLive \
  -import-objc-header SkydiveBridge.h "$tmp/PhoneFixture.swift" "$tmp/LiveSession.swift" \
  ../SharedBrand/*.swift LiveVoice.swift LiveVision.swift SessionActivity.swift \
  AppLink.swift GlideCommands.swift GlideAccount.swift BrowserLogin.swift \
  AudioHealth.swift ReplyPipeline.swift MicrophoneCheck.swift PlanAccount.swift \
  PlanIdentity.swift PlanAgent.swift SkydiveGlass.swift SkydiveBloom.swift \
  StartSkydiveIntent.swift GlideHome.swift
echo "Plan session and widget type checks passed"
