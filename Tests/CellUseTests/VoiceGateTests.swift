import XCTest
@testable import CellUse

final class VoiceGateTests: XCTestCase {
    func testSilenceShortNoiseAndEndOfSpeech() {
        var gate = VoiceGate()
        let silence = [Float](repeating:0,count:1600)
        let words = [Float](repeating:0.1,count:1600)
        for _ in 0..<30 { XCTAssertNil(gate.append(silence,rate:16000,rms:0)) }
        XCTAssertNil(gate.append(words,rate:16000,rms:0.1))
        for _ in 0..<6 { XCTAssertNil(gate.append(silence,rate:16000,rms:0)) }
        for _ in 0..<5 { XCTAssertNil(gate.append(words,rate:16000,rms:0.1)) }
        for _ in 0..<5 { XCTAssertNil(gate.append(silence,rate:16000,rms:0)) }
        XCTAssertEqual(gate.append(silence,rate:16000,rms:0)?.count,17600)
        XCTAssertNil(gate.append(silence,rate:16000,rms:0))
    }
    func testNoPartialCommandAndHeadsetSampleRates() {
        var gate = VoiceGate()
        let words = [Float](repeating:0.1,count:1600)
        for _ in 0..<130 { XCTAssertNil(gate.append(words,rate:16000,rms:0.1)) }
        for _ in 0..<7 { XCTAssertNil(gate.append(words,rate:16000,rms:0)) }
        for rate in [8000,16000,24000,44100,48000] {
            let input = [Float](repeating:0.25,count:rate)
            let samples = VoiceGate.resample(input,rate:Double(rate))
            XCTAssertEqual(samples.count,16000)
            XCTAssertEqual(samples.last,0.25)
        }
    }
}
