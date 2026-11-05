import Foundation
import Vision

enum OCRService {
    static func recognize(data: Data) async throws -> String {
        let operation = Task.detached(priority: .utility) {
            try await OCRWorker.shared.recognize(data: data)
        }
        return try await withTaskCancellationHandler {
            try await operation.value
        } onCancel: {
            operation.cancel()
        }
    }
}

/// Keep model execution serial so a burst of copied screenshots cannot create
/// several simultaneous Vision models or exhaust the UI's memory budget.
private actor OCRWorker {
    static let shared = OCRWorker()

    func recognize(data: Data) throws -> String {
        try Task.checkCancellation()
        // Capturing a very large image still preserves its original bytes. Do
        // not let the background Vision path bypass the same decoding budget
        // used by previews and full-resolution conversion.
        guard ClipboardImage.canDecodeImage(data) else {
            throw OCRImageError.unsupportedDimensions
        }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        let handler = VNImageRequestHandler(data: data, options: [:])
        try handler.perform([request])
        try Task.checkCancellation()
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }
}

private enum OCRImageError: LocalizedError {
    case unsupportedDimensions
    var errorDescription: String? {
        "The image exceeds the local recognition size limit or cannot be read. / 图片超过本机识别尺寸限制或无法读取。"
    }
}
