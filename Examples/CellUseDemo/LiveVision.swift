import CoreGraphics
import Foundation
import Vision
import CellUse

// CGImage is an immutable snapshot, never a live view of a capture buffer.
struct LiveStill: @unchecked Sendable {
    let image: CGImage
    let received: Date
}

actor LocalVision {
    func read(_ frame:LiveStill) throws -> [ScreenLabel] {
        try Task.checkCancellation()
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesCPUOnly = true
        request.usesLanguageCorrection = false
        let supported = try request.supportedRecognitionLanguages()
        let languages = ["pl-PL","en-US"].filter { supported.contains($0) }
        if !languages.isEmpty { request.recognitionLanguages = languages }
        try VNImageRequestHandler(cgImage:frame.image,orientation:.up).perform([request])
        try Task.checkCancellation()
        return (request.results ?? []).compactMap { observation -> ScreenLabel? in
            guard let first = observation.topCandidates(1).first, first.confidence >= 0.45 else { return nil }
            let box = observation.boundingBox
            let label = first.string.split(whereSeparator:\.isWhitespace).joined(separator:" ")
            guard !label.isEmpty else { return nil }
            return ScreenLabel(text:label,x:Double(box.midX),y:Double(1-box.midY))
        }.sorted { $0.y < $1.y }
    }

    static func sample(_ image: CGImage) -> [UInt8] {
        let w = LiveScreen.width, h = LiveScreen.height
        guard let ctx = CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:w,
                                  space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGImageAlphaInfo.none.rawValue)
        else { return [] }
        ctx.interpolationQuality = .medium
        ctx.draw(image,in:CGRect(x:0,y:0,width:CGFloat(w),height:CGFloat(h)))
        guard let base = ctx.data else { return [] }
        return Array(UnsafeBufferPointer(start:base.assumingMemoryBound(to:UInt8.self),count:w*h))
    }
}
