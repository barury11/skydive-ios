import SwiftUI
import UIKit

struct SessionReport: View {
    let log: SessionStartup
    @State private var copied = false

    var body: some View {
        List {
            Section {
                if log.writeFailed {
                    Label("Nie udało się zapisać dziennika na dysku. Skopiuj go teraz.",systemImage:"exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
                Text(verbatim:log.report)
                    .font(.system(.footnote,design:.monospaced))
                    .textSelection(.enabled)
            } footer: {
                Text("Dziennik pokazuje etapy i czas od początku ostatniej próby. Przerwanie zapisu może też oznaczać ręczne zamknięcie aplikacji. Brak treści rozmów, nagrań, danych konta i obrazów.")
            }
            Button {
                UIPasteboard.general.setItems([["public.utf8-plain-text":log.report]],
                    options:[.localOnly:true,.expirationDate:Date().addingTimeInterval(300)])
                copied = true
            } label: { Label(copied ? "Skopiowano" : "Kopiuj dziennik",systemImage:copied ? "checkmark" : "doc.on.doc") }
            ShareLink(item:log.report) { Label("Udostępnij",systemImage:"square.and.arrow.up") }
            Button("Usuń dziennik",role:.destructive) { log.clear(); copied = false }
        }.navigationTitle("Dziennik sesji").navigationBarTitleDisplayMode(.inline)
    }
}

// Exercise exactly the session recognizer without DeviceHub, ActivityKit or a model.
struct SpeechCheck: View {
    let log: SessionStartup
    let language: String
    let network: Bool
    @Environment(\.scenePhase) private var phase
    @State private var voice = LiveVoice()
    @State private var running = false
    @State private var message = "Naciśnij Start i powiedz kilka słów."

    var body: some View {
        Form {
            Section {
                Text(message)
                Button(running ? "Zatrzymaj" : "Start") { running.toggle() }
            } footer: {
                Text("Test zastępuje dziennik i trwa do 10 sekund. Nie łączy się z telefonem przez WireGuard i nie wysyła nic do modelu. " + (network ? "Jeśli dyktowanie lokalne jest niedostępne, Apple może przetwarzać głos." : "Działa tylko z dyktowaniem lokalnym."))
            }
            if !running { NavigationLink("Dziennik sesji") { SessionReport(log:log) } }
        }
        .navigationTitle("Test głosu bez obrazu")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of:phase) { _,value in if value == .background { running = false } }
        .task(id:running) { if running { await check() } }
        .onDisappear { running = false; voice.stop() }
    }

    private func check() async {
        log.begin(.test)
        message = "Przygotowuję mikrofon…"
        var outcome = SessionStartup.Stage.cancelled
        defer {
            voice.onWords = nil
            voice.onFailure = nil
            voice.stop()
            log.mark(outcome)
            running = false
        }
        do {
            try await voice.authorize(language:language,allowNetwork:network,startup:log)
            for _ in 0..<40 where phase == .inactive { try await Task.sleep(for:.milliseconds(50)) }
            try Task.checkCancellation()
            guard phase == .active else { throw CancellationError() }
            voice.onWords = { text,_ in
                guard !text.isEmpty else { return }
                message = "Rozpoznano mowę. Mikrofon i dyktowanie działają."
                outcome = .testOK
                running = false
            }
            voice.onFailure = { reason,stage in
                message = reason
                log.mark(stage)
                outcome = .testFailed
                running = false
            }
            try voice.start(startup:log)
            message = "Słucham. Powiedz kilka słów."
            try await Task.sleep(for:.seconds(10))
            if outcome == .cancelled {
                message = voice.hasAudio ? "Jest dźwięk, ale nie rozpoznano słów." : "Brak dźwięku z mikrofonu."
                outcome = .testFailed
            }
        } catch is CancellationError {
            if outcome == .cancelled { message = "Test przerwany." }
        } catch {
            outcome = .testFailed
            message = error.localizedDescription
        }
    }
}
