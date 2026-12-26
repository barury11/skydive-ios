import Foundation
import CellUse

private final class VoiceModel {
    let pointer: UnsafeMutableRawPointer
    init() throws {
        guard let url = Bundle.main.url(forResource:"ggml-base-q5_1",withExtension:"bin"),
              let pointer = local_voice_create(url.path) else {
            throw GlideError("Nie udało się otworzyć modelu mowy. Spróbuj trybu tekstowego.")
        }
        self.pointer = pointer
    }
    deinit { local_voice_free(pointer) }
}

actor LocalTranscriber {
    private var model: VoiceModel?
    func prepare() throws {
        try Task.checkCancellation()
        if model == nil { model = try VoiceModel() }
    }
    func unload() { model = nil }
    func recognize(_ pcm:[Float], rate:Double) throws -> String {
        try prepare()
        guard let model else { throw GlideError("Brak modelu mowy.") }
        let mono = VoiceGate.resample(pcm,rate:rate)
        try Task.checkCancellation()
        var bytes = [CChar](repeating:0,count:2048)
        let count = local_voice_read(model.pointer,mono,Int32(mono.count),&bytes,2048)
        try Task.checkCancellation()
        guard count >= 0 else { throw GlideError("Nie udało się rozpoznać mowy. Sprawdź wejście audio.") }
        return String(decoding:bytes.prefix(Int(count)).map { UInt8(bitPattern:$0) },as:UTF8.self)
            .trimmingCharacters(in:.whitespacesAndNewlines)
    }
}
