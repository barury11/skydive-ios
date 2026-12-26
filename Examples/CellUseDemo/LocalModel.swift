import Foundation
import CryptoKit
import Observation

private struct ModelFiles {
    static let directory = URL.applicationSupportDirectory.appendingPathComponent("LocalModels", isDirectory:true)
    static let file = directory.appendingPathComponent("Qwen3-0.6B-Q8_0.gguf")
    static let source = URL(string:"https://huggingface.co/Qwen/Qwen3-0.6B-GGUF/resolve/main/Qwen3-0.6B-Q8_0.gguf?download=true")!
    static let checksum = "9465e63a22add5354d9bb4b99e90117043c7124007664907259bd16d043bb031"

    static func install(_ temporary: URL) throws {
        let handle = try FileHandle(forReadingFrom:temporary)
        defer { try? handle.close() }
        var hash = SHA256()
        while let chunk = try handle.read(upToCount:1 << 20), !chunk.isEmpty {
            try Task.checkCancellation()
            hash.update(data:chunk)
        }
        let digest = hash.finalize().map { String(format:"%02x",$0) }.joined()
        guard digest == checksum else { throw GlideError("Plik nie zgadza się z wersją Q8_0. Model nie został włączony.") }
        try Task.checkCancellation()
        var folder = directory
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        try FileManager.default.moveItem(at:temporary,to:file)
    }
}

private final class ModelProgress: NSObject, URLSessionDownloadDelegate {
    let report: @Sendable (Int64) -> Void
    init(_ report: @escaping @Sendable (Int64) -> Void) { self.report = report }
    func urlSession(_ session:URLSession, downloadTask:URLSessionDownloadTask, didFinishDownloadingTo location:URL) {}
    func urlSession(_ session:URLSession, downloadTask:URLSessionDownloadTask, didWriteData bytesWritten:Int64,
                    totalBytesWritten:Int64,totalBytesExpectedToWrite:Int64) {
        if totalBytesWritten / 1_000_000 != (totalBytesWritten - bytesWritten) / 1_000_000 { report(totalBytesWritten) }
    }
}

@MainActor @Observable final class LocalModel {
    let engine = LocalEngine(file:ModelFiles.file)
    private(set) var installed = FileManager.default.fileExists(atPath:ModelFiles.file.path)
    private(set) var status = ""
    private(set) var megabytes: Int64 = 0
    private(set) var busy = false
    @ObservationIgnored private var work: Task<Void,Never>?
    private var revision = 0

    func download() {
        guard !busy, !installed else { return }
        busy = true
        revision += 1
        let version = revision
        megabytes = 0
        status = "Łączę z Hugging Face…"
        work = Task {
            defer { busy = false; work = nil }
            let progress = ModelProgress { [weak self] total in
                Task { @MainActor in
                    guard let self, self.revision == version, self.busy else { return }
                    self.megabytes = total / 1_000_000
                    self.status = "Pobrano \(self.megabytes) MB z ok. 639 MB"
                }
            }
            do {
                var request = URLRequest(url:ModelFiles.source)
                request.timeoutInterval = 120
                let (url,response) = try await URLSession.shared.download(for:request,delegate:progress)
                defer { try? FileManager.default.removeItem(at:url) }
                revision += 1
                guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                    throw GlideError("Serwer nie udostępnił pliku. Spróbuj ponownie później.")
                }
                try Task.checkCancellation()
                status = "Sprawdzam sumę kontrolną…"
                let check = Task.detached(priority:.utility) { try ModelFiles.install(url) }
                try await withTaskCancellationHandler { try await check.value } onCancel: { check.cancel() }
                installed = true
                status = "Model gotowy. Działa na iPhonie."
            } catch {
                revision += 1
                status = Task.isCancelled ? "Anulowano pobieranie." : error.localizedDescription
            }
        }
    }

    func test(_ question:String) {
        guard installed, !busy else { return }
        busy = true
        status = "Qwen myśli…"
        work = Task {
            defer { busy = false; work = nil }
            do { status = try await engine.answer(question,labels:[]) }
            catch { status = Task.isCancelled ? "Anulowano." : error.localizedDescription }
        }
    }
    func cancel() { work?.cancel() }
    func remove() {
        guard !busy, installed else { return }
        busy = true
        Task {
            defer { busy = false }
            await engine.unload()
            do {
                try FileManager.default.removeItem(at:ModelFiles.file)
                installed = false
                status = "Usunięto model."
                megabytes = 0
            } catch { status = error.localizedDescription }
        }
    }
}
