import Foundation
import Vision
import CoreGraphics

/// Reads text from a screenshot using Apple's Vision framework.
struct OCREngine {

    /// Recognizes text in `cgImage` off the main thread.
    /// - Parameter imageSize: Size (in points) that result bounds should be expressed in.
    /// - Returns: Results with top-left-origin bounds in `imageSize` coordinates. Empty on failure.
    func recognizeText(in cgImage: CGImage, imageSize: CGSize) async -> [OCRResult] {
        await Task.detached(priority: .utility) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .fast        // continuous scanning: favour speed
            request.usesLanguageCorrection = true

            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            do {
                try handler.perform([request])
            } catch {
                print("⚠️ OCR failed: \(error)")
                return []
            }

            return (request.results ?? []).compactMap { observation -> OCRResult? in
                guard let candidate = observation.topCandidates(1).first else { return nil }
                // Vision boxes are normalized (0...1) with a bottom-left origin; flip to top-left.
                let box = observation.boundingBox
                return OCRResult(
                    text: candidate.string,
                    bounds: AppRect(
                        x: box.origin.x * imageSize.width,
                        y: (1 - box.origin.y - box.size.height) * imageSize.height,
                        width: box.size.width * imageSize.width,
                        height: box.size.height * imageSize.height
                    )
                )
            }
        }.value
    }
}
