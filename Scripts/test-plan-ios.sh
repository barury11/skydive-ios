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
    func restorePhone(startup: SessionStartup? = nil) async throws {}
    func stop() async {}
    func sceneChanged(isBackground:Bool,streamingAudio:Bool) {}
}
struct PhoneSetup: View {
    let model:ProbeModel
    var body: some View { EmptyView() }
}
SWIFT
cd Examples/CellUseDemo
xcrun clang -fobjc-arc -fblocks -target arm64-apple-ios26.0 -isysroot "$sdk" -fsyntax-only PlanMicrophone.m
# Exercise the same permission bridge with callbacks from a worker queue,
# and simulate a cold launch with and without an interrupted start.
cat >"$tmp/startup.swift" <<'SWIFT'
import Foundation

@main struct Check {
    @MainActor static func main() async throws {
        for expected in [true, false] {
            let granted = await SpeechPermission.ask { reply in
                DispatchQueue.global().async {
                    dispatchPrecondition(condition: .notOnQueue(.main))
                    reply(expected)
                }
            }
            MainActor.preconditionIsolated()
            precondition(granted == expected)
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:directory) }
        let startup = SessionStartup(directory:directory)
        precondition(startup.interrupted == nil)
        startup.begin(.confirmed)
        startup.mark(.speech)
        startup.mark(.audio)
        precondition(SessionStartup(directory:directory).interrupted == .audio)
        startup.mark(.stable)
        startup.mark(.paused)
        let cold = SessionStartup(directory:directory)
        precondition(cold.interrupted == .paused && cold.report.contains("mikrofonu"))
        startup.mark(.ended)
        let finished = SessionStartup(directory:directory)
        precondition(finished.interrupted == nil && finished.report.contains("pauza"))
        startup.begin(.test)
        precondition(!startup.report.contains("pauza"))
        for _ in 0..<20 { startup.mark(.audio); startup.mark(.speech) }
        startup.mark(.testFailed)
        let failed = SessionStartup(directory:directory)
        precondition(failed.interrupted == nil && failed.report.split(separator:"\n").count == 33)
        precondition(failed.report.contains("nieudany"))
        startup.clear()
        precondition(SessionStartup(directory:directory).interrupted == nil)
        precondition(!SessionStartup(directory:directory).report.contains("nieudany"))
        let invalid = directory.appendingPathComponent("not-a-directory")
        try Data().write(to:invalid)
        let refused = SessionStartup(directory:invalid)
        refused.begin(.audio)
        precondition(refused.writeFailed && refused.report.contains("mikrofonu"))
        print("Speech permission queue and interrupted start checks passed")
    }
}
SWIFT
xcrun swiftc -swift-version 6 -strict-concurrency=complete -enable-actor-data-race-checks \
  -parse-as-library SessionStartup.swift "$tmp/startup.swift" -o "$tmp/startup"
"$tmp/startup"
xcrun clang -fobjc-arc -fblocks -framework Foundation -framework AVFAudio -framework Speech -I. \
  PlanMicrophone.m ../../Scripts/test-microphone.m -o "$tmp/microphone"
"$tmp/microphone"
sed -E '/^import (DeviceHubClient|DeviceHubCore|DeviceHubMedia|CellUseRuntime)$/d' LiveSession.swift > "$tmp/LiveSession.swift"
xcrun swiftc "${args[@]}" -I "$tmp" -typecheck -module-name PhoneLive \
  -import-objc-header SkydiveBridge.h "$tmp/PhoneFixture.swift" "$tmp/LiveSession.swift" \
  ../SharedBrand/*.swift LiveVoice.swift LiveVision.swift SessionActivity.swift SessionStartup.swift \
  AppLink.swift GlideCommands.swift GlideAccount.swift BrowserLogin.swift \
  AudioHealth.swift ReplyPipeline.swift MicrophoneCheck.swift PlanAccount.swift \
  PlanIdentity.swift PlanAgent.swift SkydiveGlass.swift SkydiveBloom.swift \
  StartSkydiveIntent.swift SessionReport.swift GlideHome.swift
echo "Plan session and widget type checks passed"
