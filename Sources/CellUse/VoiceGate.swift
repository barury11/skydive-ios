import Foundation

/// A bounded utterance. Hold a little preceding audio so the first syllable survives.
/// Refuse to execute a prefix of a command longer than the capture window.
public struct VoiceGate: Sendable {
    private var samples = [Float]()
    private var voiced = 0
    private var quiet = 0
    private var rate = 0.0
    private var dropping = false
    public init() {}

    public mutating func append(_ pcm:[Float], rate:Double, rms:Float) -> [Float]? {
        guard rate.isFinite, (8000...192000).contains(rate), rms.isFinite,
              !pcm.isEmpty, pcm.count <= Int(rate) else { self = VoiceGate(); return nil }
        if self.rate != rate { self = VoiceGate(); self.rate = rate }
        if rms >= 0.012 {
            voiced += pcm.count
            quiet = 0
        } else { quiet += pcm.count }
        if !dropping { samples.append(contentsOf:pcm) }
        if voiced == 0 {
            let reserve = Int(rate*0.25)
            if samples.count > reserve { samples.removeFirst(samples.count-reserve) }
            return nil
        }
        if samples.count > Int(rate*12) {
            samples.removeAll()
            dropping = true
        }
        guard quiet >= Int(rate*0.55) else { return nil }
        defer { self = VoiceGate() }
        guard !dropping, voiced >= Int(rate*0.15) else { return nil }
        return samples
    }

    /// Convert mono PCM from the active input route to 16 kHz, with box filtering.
    public static func resample(_ pcm:[Float], rate:Double) -> [Float] {
        guard rate.isFinite, (8000...192000).contains(rate), !pcm.isEmpty,
              pcm.count <= Int(rate*13) else { return [] }
        if rate == 16000 { return pcm }
        let scale = rate/16000
        let n = Int(Double(pcm.count)/scale)
        var output = [Float]()
        output.reserveCapacity(n)
        for i in 0..<n {
            let start = Int(Double(i)*scale)
            let end = min(pcm.count,max(start+1,Int(Double(i+1)*scale)))
            var sum:Float = 0
            for index in start..<end { sum += pcm[index] }
            output.append(sum / Float(end-start))
        }
        return output
    }
}
