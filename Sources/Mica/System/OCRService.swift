import Foundation
import Vision

enum OCRService {
    static func recognize(data: Data) async throws -> String {
        let op = Task.detached(priority: .utility) { try await OCRWorker.shared.recognize(data: data) }
        return try await withTaskCancellationHandler { try await op.value } onCancel: { op.cancel() }
    }
}

private actor OCRWorker {
    static let shared = OCRWorker()
    func recognize(data: Data) throws -> String {
        try Task.checkCancellation()
        guard ClipboardImage.canDecodeImage(data) else {
            throw NSError(domain: "MicaOCR", code: 1, userInfo: [NSLocalizedDescriptionKey: "The image exceeds the local recognition size limit or cannot be read. / 图片超过本机识别尺寸限制或无法读取。"])
        }
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .accurate; req.recognitionLanguages = ["zh-Hans", "en-US"]
        req.usesLanguageCorrection = true; req.automaticallyDetectsLanguage = true
        try VNImageRequestHandler(data: data, options: [:]).perform([req])
        try Task.checkCancellation()
        return (req.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }
}
