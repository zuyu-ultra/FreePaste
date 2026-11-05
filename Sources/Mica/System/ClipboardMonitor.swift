import AppKit
import Foundation
import ImageIO
import UniformTypeIdentifiers
import MicaCore

/// The general pasteboard is touched only on the main actor. Image decoding and
/// file bookmarks happen after taking a stable, value-only snapshot.
@MainActor
final class ClipboardMonitor {
    static let originType = NSPasteboard.PasteboardType("local.joey.mica.origin")
    var settings = MicaSettings()
    private let pasteboard: NSPasteboard
    private let onCapture: @MainActor (ClipDraft) -> Void
    private let onStatus: @MainActor (String) -> Void
    private var timer: Timer?
    private var lastChange: Int
    private var lastStatus = ""
    private var captureIssue: ClipboardImage.MaterializationIssue?
    private var processing: Task<Void, Never>?
    private var snapshots: [ClipboardSnapshot] = []

    init(pasteboard: NSPasteboard = .general,
         onCapture: @escaping @MainActor (ClipDraft) -> Void,
         onStatus: @escaping @MainActor (String) -> Void) {
        self.pasteboard = pasteboard
        self.onCapture = onCapture
        self.onStatus = onStatus
        self.lastChange = pasteboard.changeCount
    }

    isolated deinit {
        timer?.invalidate()
        processing?.cancel()
    }

    func start() {
        guard timer == nil else { return }
        lastChange = pasteboard.changeCount
        timer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.poll() }
        }
        if let timer { RunLoop.main.add(timer, forMode: .common) }
        _ = canReadInBackground()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        snapshots.removeAll()
        processing?.cancel()
        processing = nil
    }

    /// Must be called from a user action. Ask/default are never read by the timer:
    /// macOS may otherwise show a new alert for every copied item.
    func requestReadAccess() {
        captureIssue = nil
        let version = pasteboard.changeCount
        if #available(macOS 15.4, *), pasteboard.accessBehavior == .alwaysDeny {
            lastChange = version
            report(local("剪贴板访问已关闭。请在系统设置 → 隐私与安全性 → 粘贴自其他 App 中允许 FreePaste。", "Clipboard access is off. Allow FreePaste in System Settings → Privacy & Security → Paste from Other Apps."))
            return
        }
        // A permission action happens with Mica in front, so the source of the
        // existing contents cannot be inferred. Probe one representation and
        // discard it: never save old, paused, or excluded-app clipboard data.
        if let item = pasteboard.pasteboardItems?.first,
           let type = item.types.contains(.string) ? NSPasteboard.PasteboardType.string : item.types.first {
            _ = item.data(forType: type)
        }
        // Do not recapture this same revision under Mica's source identity once
        // permission is granted. A concurrent new copy is left for the timer.
        if version == pasteboard.changeCount { lastChange = version }
        _ = canReadInBackground()
    }

    func markOwnWrite() {
        let version = pasteboard.changeCount
        guard pasteboard.types?.contains(Self.originType) == true,
              version == pasteboard.changeCount else { return }
        lastChange = version
    }

    func poll() {
        let change = pasteboard.changeCount
        if settings.isPaused && (settings.pausedUntil == nil || settings.pausedUntil! > Date()) {
            lastChange = change
            return
        }
        guard canReadInBackground(), change != lastChange else { return }
        capture()
    }

    private func canReadInBackground() -> Bool {
        let captureStatus = captureIssue.map { local($0.chinese, $0.english) } ?? ""
        guard #available(macOS 15.4, *) else { report(captureStatus); return true }
        switch pasteboard.accessBehavior {
        case .alwaysAllow:
            report(captureStatus)
            return true
        case .alwaysDeny:
            report(local("剪贴板访问已关闭，请在系统设置中允许 FreePaste。", "Clipboard access is off. Allow FreePaste in System Settings."))
            return false
        case .ask, .default:
            report(local("请启用剪贴板访问，并在系统设置中选择“始终允许”以记录历史。", "Enable clipboard access, then select Always Allow in System Settings to record history."))
            return false
        @unknown default:
            report(local("请检查系统的剪贴板访问权限。", "Check clipboard access in System Settings."))
            return false
        }
    }

    private func capture() {
        let version = pasteboard.changeCount
        guard version != lastChange else { return }
        let source = NSWorkspace.shared.frontmostApplication
        let bundleID = source?.bundleIdentifier ?? ""
        guard !settings.ignoredBundleIDs.contains(bundleID) else { lastChange = version; return }
        // Reading advertised types is sufficient to reject confidential items;
        // their actual data is never requested.
        let allTypes = pasteboard.types ?? []
        guard !allTypes.contains(Self.originType), !shouldIgnore(allTypes) else {
            lastChange = version
            return
        }
        guard let items = pasteboard.pasteboardItems, !items.isEmpty else { lastChange = version; return }
        if items.contains(where: { shouldIgnore($0.types) || $0.types.contains(Self.originType) }) {
            lastChange = version
            return
        }
        var records: [ClipboardRecord] = []
        for item in items {
            let values = item.types.compactMap { type -> ClipboardRepresentation? in
                guard let data = item.data(forType: type) else { return nil }
                return ClipboardRepresentation(type: type.rawValue, data: data)
            }
            if !values.isEmpty { records.append(ClipboardRecord(representations: values)) }
        }
        // A provider can mutate the pasteboard while materializing a lazy type.
        // Retry the new revision on the next tick instead of mixing revisions.
        guard version == pasteboard.changeCount else { return }
        lastChange = version
        guard !records.isEmpty else { return }
        snapshots.append(ClipboardSnapshot(records: records, sourceBundleID: bundleID,
                                          sourceName: source?.localizedName ?? "", copiedAt: Date()))
        drainSnapshots()
    }

    private func shouldIgnore(_ types: [NSPasteboard.PasteboardType]) -> Bool {
        let names = Set(types.map { $0.rawValue.lowercased() })
        let concealed = ["org.nspasteboard.concealedtype", "com.agilebits.onepassword", "com.typeit4me.clipping"]
        let transient = ["org.nspasteboard.transienttype", "org.nspasteboard.autogeneratedtype", "de.petermaurer.transientpasteboardtype"]
        return (settings.ignoreConfidential && concealed.contains(where: names.contains)) ||
            (settings.ignoreTransient && transient.contains(where: names.contains))
    }

    private func drainSnapshots() {
        guard processing == nil, !snapshots.isEmpty else { return }
        let snapshot = snapshots.removeFirst()
        processing = Task { [weak self] in
            let result = await Task.detached(priority: .utility) { snapshot.makeDraftResult() }.value
            guard !Task.isCancelled, let self else { return }
            if let draft = result.draft {
                self.captureIssue = nil
                self.report("")
                self.onCapture(draft)
            }
            if let issue = result.issue {
                self.captureIssue = issue
                self.report(self.local(issue.chinese, issue.english))
            }
            self.processing = nil
            self.drainSnapshots()
        }
    }

    private func report(_ status: String) {
        guard status != lastStatus else { return }
        lastStatus = status
        onStatus(status)
    }

    private func local(_ zh: String, _ en: String) -> String {
        let chinese = settings.language == "zh" || settings.language == "zh-Hans" ||
            (settings.language == "system" && Locale.preferredLanguages.first?.hasPrefix("zh") == true)
        return chinese ? zh : en
    }
}

struct ClipboardSnapshot: Sendable {
    var records: [ClipboardRecord]
    var sourceBundleID: String
    var sourceName: String
    var copiedAt: Date

    func makeDraft() -> ClipDraft? { makeDraftResult().draft }

    func makeDraftResult() -> (draft: ClipDraft?, issue: ClipboardImage.MaterializationIssue?) {
        do { return (try buildDraft(), nil) }
        catch let issue as ClipboardImage.MaterializationIssue { return (nil, issue) }
        catch { return (nil, .unavailable) }
    }

    private func buildDraft() throws -> ClipDraft? {
        let formats = records.flatMap(\.representations)
        func first(_ types: [String]) -> Data? {
            for type in types { if let data = formats.first(where: { $0.type == type })?.data { return data } }
            return nil
        }
        var text = first(["public.utf8-plain-text", "NSStringPboardType", "public.plain-text"])
            .flatMap { String(data: $0, encoding: .utf8) } ?? ""
        if text.isEmpty, let utf16 = first(["public.utf16-external-plain-text", "public.utf16-plain-text"]) {
            text = String(data: utf16, encoding: .utf16) ?? ""
        }
        let rtf = first(["public.rtf", "NeXT Rich Text Format v1.0 pasteboard type"])
        let html = first(["public.html", "Apple HTML pasteboard type"])
        if text.isEmpty, let rtf { text = NSAttributedString(rtf: rtf, documentAttributes: nil)?.string ?? "" }
        if text.isEmpty, let html, let markup = String(data: html, encoding: .utf8) { text = Self.plainHTML(markup) }
        let urls = formats.filter { $0.type == "public.file-url" }.compactMap { representation -> URL? in
            guard let string = String(data: representation.data, encoding: .utf8), let url = URL(string: string), url.isFileURL else { return nil }
            return (url as NSURL).filePathURL ?? url
        }
        var fileURLs = urls
        if fileURLs.isEmpty, let paths = first(["NSFilenamesPboardType"]),
           let array = try? PropertyListSerialization.propertyList(from: paths, format: nil) as? [String] {
            fileURLs = array.map { URL(fileURLWithPath: $0) }
        }
        let hasProse = ClipboardImage.hasSubstantiveContent(in: records)
        let imageRecords: [ClipboardRecord]?
        if hasProse { imageRecords = nil }
        else if !fileURLs.isEmpty {
            // A mixed Finder selection keeps file semantics. An all-image selection
            // becomes independent image contents, one pasteboard item per image.
            // Even one Finder item can advertise an ICNS/PNG document icon; the
            // referenced file is authoritative, never that auxiliary bitmap.
            imageRecords = try ClipboardImage.materializeFileURLs(fileURLs, preserving: records)
        } else {
            imageRecords = ClipboardImage.materializeImageRecords(records)
        }
        let files = imageRecords == nil && !hasProse ? fileURLs.map { url in
            FileReference(originalPath: url.path, name: url.lastPathComponent,
                          bookmark: try? url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil))
        } : []
        var kind: ClipKind = rtf != nil || html != nil ? .richText : .text
        var image: Data?
        var hex: String?
        if let imageRecords, let original = ClipboardImage.originalData(in: imageRecords) {
            kind = .image
            image = ClipboardImage.previewPNG(from: original)
            // Browser URL/HTML alternatives describe the source, not the image's
            // searchable text. OCR supplies text independently after persistence.
            text = ""
        } else if !files.isEmpty { kind = .file; text = files.map(\.name).joined(separator: "\n") }
        else if let color = first(["com.apple.cocoa.pasteboard.color", "NSColorPboardType"]),
                let value = try? NSKeyedUnarchiver.unarchivedObject(ofClass: NSColor.self, from: color),
                let rgb = value.usingColorSpace(.sRGB) {
            kind = .color
            hex = String(format: "#%02X%02X%02X", Int((rgb.redComponent * 255).rounded()), Int((rgb.greenComponent * 255).rounded()), Int((rgb.blueComponent * 255).rounded()))
            text = hex ?? ""
        } else if let normalized = Self.colorHex(text) { kind = .color; hex = normalized }
        else {
            if text.isEmpty, let link = first(["public.url"]), let value = String(data: link, encoding: .utf8) { text = value }
            let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if let url = URL(string: clean), ["https", "http", "mailto"].contains(url.scheme?.lowercased() ?? ""), !clean.contains(where: \.isWhitespace) { kind = .link }
        }
        guard kind == .image || !text.isEmpty || !files.isEmpty || hex != nil else { return nil }
        let title: String
        if kind == .image { title = fileURLs.map(\.lastPathComponent).joined(separator: ", ") }
        else if kind == .file { title = files.map(\.name).joined(separator: ", ") }
        else { title = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(100)) }
        return ClipDraft(kind: kind, title: title, text: text, sourceBundleID: sourceBundleID,
                         sourceName: sourceName, records: imageRecords ?? records, files: files, imageData: image,
                         colorHex: hex, copiedAt: copiedAt)
    }

    static func previewPNG(_ data: Data) -> Data? { ClipboardImage.previewPNG(from: data) }

    static func colorHex(_ text: String) -> String? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.range(of: "^#(?:[0-9a-fA-F]{3}|[0-9a-fA-F]{6}|[0-9a-fA-F]{8})$", options: .regularExpression) != nil else { return nil }
        if value.count == 4 { return ("#" + value.dropFirst().flatMap { [$0, $0] }).uppercased() }
        return value.uppercased()
    }

    /// Local text extraction deliberately avoids the HTML attributed-string
    /// importer, which can load linked resources.
    static func plainHTML(_ html: String) -> String {
        var text = html.replacingOccurrences(of: "(?is)<(script|style)\\b[^>]*>.*?</\\1>", with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: "(?i)<(?:br\\s*/?|/p|/div|/li|/tr|/h[1-6])\\s*>", with: "\n", options: .regularExpression)
        text = text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        for (entity, replacement) in [("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&amp;", "&")] {
            text = text.replacingOccurrences(of: entity, with: replacement)
        }
        if let regex = try? NSRegularExpression(pattern: "&#(x[0-9a-fA-F]+|[0-9]+);") {
            let matches = regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
            for match in matches.reversed() {
                guard let digitsRange = Range(match.range(at: 1), in: text), let matchRange = Range(match.range, in: text) else { continue }
                let digits = String(text[digitsRange])
                let number = digits.hasPrefix("x") ? UInt32(digits.dropFirst(), radix: 16) : UInt32(digits)
                if let number, let scalar = UnicodeScalar(number) { text.replaceSubrange(matchRange, with: String(scalar)) }
            }
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}


/// Image content is identified from decodable bytes, never from a URL suffix.
/// These helpers are local and nonisolated; callers should perform full-size
/// decoding/encoding off the main actor. The monitor does so in drainSnapshots.
enum ClipboardImage {
    static let maximumFileBytes = 256 * 1024 * 1024
    static let maximumSelectionBytes = 384 * 1024 * 1024
    static let maximumDecodedPixels = 64 * 1024 * 1024

    enum MaterializationIssue: Error, Sendable, Equatable {
        case unavailable, tooLarge, changedDuringRead
        var english: String {
            switch self {
            case .unavailable: "The image could not be read and was not saved. Copy it again after checking file access."
            case .tooLarge: "Image copy was not saved: files exceed 256 MB per image or 384 MB per selection."
            case .changedDuringRead: "The image changed while being read and was not saved. Copy it again."
            }
        }
        var chinese: String {
            switch self {
            case .unavailable: "图片无法读取，未保存。请检查文件访问权限后重新复制。"
            case .tooLarge: "图片未保存：单张图片超过 256 MB，或本次选择超过 384 MB。"
            case .changedDuringRead: "读取时源图片发生变化，未保存。请重新复制。"
            }
        }
    }
    private static let archiveTypes: Set<String> = ["com.apple.webarchive", "Apple Web Archive pasteboard type"]
    private static let htmlTypes: Set<String> = ["public.html", "Apple HTML pasteboard type"]
    private static let textTypes: Set<String> = ["public.utf8-plain-text", "NSStringPboardType", "public.plain-text", "public.utf16-plain-text", "public.utf16-external-plain-text"]
    private static let sourceFilenameType = "local.joey.mica.image-source-filename"

    static func typeIdentifier(for data: Data) -> String? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0, let type = CGImageSourceGetType(source) else { return nil }
        return type as String
    }

    static func originalData(in records: [ClipboardRecord]) -> Data? {
        for record in records {
            if let representation = directImage(in: record) { return representation.data }
            if let representation = embeddedImage(in: record) { return representation.data }
        }
        return nil
    }

    /// Applies EXIF orientation without limiting the original pixel dimensions.
    static func normalizedCGImage(from data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? NSNumber,
              let height = properties[kCGImagePropertyPixelHeight] as? NSNumber else { return nil }
        let maximum = max(width.intValue, height.intValue)
        guard permitsDecode(width: width.intValue, height: height.intValue) else { return nil }
        return thumbnail(source: source, maximumPixelSize: maximum)
    }

    static func fullResolutionPNG(from data: Data) -> Data? {
        normalizedCGImage(from: data).flatMap(encodePNG)
    }

    /// Metadata-only budget check shared by OCR and other full-image consumers.
    static func canDecodeImage(_ data: Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return false }
        return permitsDecode(source)
    }

    static func previewPNG(from data: Data, maximumPixelSize: Int = 1000) -> Data? {
        guard maximumPixelSize > 0,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              permitsDecode(source),
              let image = thumbnail(source: source, maximumPixelSize: maximumPixelSize) else { return nil }
        return encodePNG(image)
    }

    private static func thumbnail(source: CGImageSource, maximumPixelSize: Int) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maximumPixelSize,
            kCGImageSourceShouldCacheImmediately: true
        ] as CFDictionary)
    }

    private static func encodePNG(_ image: CGImage) -> Data? {
        encode(image, type: .png)
    }

    private static func encode(_ image: CGImage, type: UTType) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else { return nil }
        // LZW keeps the native TIFF alternative lossless without multiplying
        // clipboard memory by an uncompressed full-size bitmap for every paste.
        let properties: CFDictionary? = type == .tiff ? [
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFCompression: 5]
        ] as CFDictionary : nil
        CGImageDestinationAddImage(destination, image, properties)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    private static func permitsDecode(width: Int, height: Int) -> Bool {
        width > 0 && height > 0 && width <= 32768 && height <= 32768 && width <= maximumDecodedPixels / height
    }

    private static func permitsDecode(_ source: CGImageSource) -> Bool {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? NSNumber,
              let height = properties[kCGImagePropertyPixelHeight] as? NSNumber else { return false }
        return permitsDecode(width: width.intValue, height: height.intValue)
    }

    private static func isImage(_ data: Data) -> Bool {
        guard typeIdentifier(for: data) != nil,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? NSNumber,
              let height = properties[kCGImagePropertyPixelHeight] as? NSNumber,
              width.intValue > 0, height.intValue > 0 else { return false }
        // Preserve oversized originals without invoking a decoder. Never substitute
        // a thumbnail when a full-size consumer exceeds the decoding budget.
        if !permitsDecode(width: width.intValue, height: height.intValue) { return true }
        return thumbnail(source: source, maximumPixelSize: 1) != nil
    }

    private static func directImage(in record: ClipboardRecord) -> ClipboardRepresentation? {
        record.representations.first { isImage($0.data) }
    }

    /// Append materialized image bytes without changing any source representation
    /// or its order. The standard PNG is full resolution, never the 1000px preview.
    static func materializeImageRecords(_ records: [ClipboardRecord]) -> [ClipboardRecord]? {
        guard !records.contains(where: hasSubstantiveText) else { return nil }
        var foundImage = false
        let result = records.map { record -> ClipboardRecord in
            var result = record
            guard let image = directImage(in: record) ?? embeddedImage(in: record) else { return result }
            foundImage = true
            if !result.representations.contains(image) { result.representations.append(image) }
            appendStandardPNG(to: &result, original: image.data)
            return result
        }
        return foundImage ? result : nil
    }

    static func materializeFileURLs(_ urls: [URL], preserving records: [ClipboardRecord]) throws -> [ClipboardRecord]? {
        guard !urls.isEmpty else { return nil }
        var sizes: [Int] = []
        // Probe every item before reading any complete file, so mixed selections
        // and copied directories/FIFOs/large non-image files remain cheap and safe.
        for url in urls {
            guard url.isFileURL,
                  let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  values.isRegularFile == true,
                  let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let type = CGImageSourceGetType(source), UTType(type as String)?.conforms(to: .image) == true else { return nil }
            guard CGImageSourceGetCount(source) > 0,
                  CGImageSourceCopyPropertiesAtIndex(source, 0, nil) != nil else { throw MaterializationIssue.unavailable }
            sizes.append(values.fileSize ?? 0)
        }
        var total = 0
        for size in sizes {
            guard size > 0, size <= maximumFileBytes, size <= maximumSelectionBytes - total else { throw MaterializationIssue.tooLarge }
            total += size
        }
        var images: [ClipboardRepresentation] = []
        for (index, url) in urls.enumerated() {
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url), isImage(data),
                  let type = typeIdentifier(for: data) else { throw MaterializationIssue.unavailable }
            guard data.count == sizes[index] else { throw MaterializationIssue.changedDuringRead }
            images.append(.init(type: type, data: data))
        }
        var result = records
        for (index, image) in images.enumerated() {
            if index >= result.count { result.append(.init(representations: [])) }
            // Finder's image representations can be the generic document icon,
            // including an already generated PNG. Keep file metadata but replace
            // every auxiliary bitmap with the authoritative source contents.
            result[index].representations.removeAll {
                UTType($0.type)?.conforms(to: .image) == true || typeIdentifier(for: $0.data) != nil
            }
            result[index].representations.insert(image, at: 0)
            // File-reference URLs stop resolving after deletion. Retain the
            // filename so its Finder text alternative remains auxiliary later.
            let pathURL = (urls[index] as NSURL).filePathURL ?? urls[index]
            result[index].representations.append(.init(type: sourceFilenameType, data: Data(pathURL.lastPathComponent.utf8)))
            appendStandardPNG(to: &result[index], original: image.data)
        }
        return result
    }

    private static func appendStandardPNG(to record: inout ClipboardRecord, original: Data) {
        if record.representations.contains(where: { $0.type == UTType.png.identifier && isImage($0.data) && orientation(of: $0.data) == 1 }) { return }
        let png: Data?
        if typeIdentifier(for: original) == UTType.png.identifier, orientation(of: original) == 1 { png = original }
        else { png = fullResolutionPNG(from: original) }
        if let png { record.representations.append(.init(type: UTType.png.identifier, data: png)) }
    }

    private static func orientation(of data: Data) -> Int {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { return 1 }
        return (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
    }

    /// Paste image contents, not the browser HTML/URL or an expired Finder path.
    /// Preserve the item boundaries of a multi-image Finder copy.
    static func imageRecordsForPaste(_ records: [ClipboardRecord]) -> [ClipboardRecord]? {
        // This is called only for .image clips, off-main, by AppModel. Preserve
        // substantive mixed records even for older incorrectly classified clips.
        if records.contains(where: hasSubstantiveText) { return records }
        guard let materialized = materializeImageRecords(records) else { return nil }
        let result = materialized.map { record -> ClipboardRecord in
            let images = record.representations.compactMap { representation -> ClipboardRepresentation? in
                guard isImage(representation.data), let type = typeIdentifier(for: representation.data) else { return nil }
                return .init(type: type, data: representation.data)
            }
            guard !images.isEmpty else { return record }
            let pngs = images.filter { $0.type == UTType.png.identifier && orientation(of: $0.data) == 1 }
            let others = images.filter { $0.type != UTType.png.identifier || orientation(of: $0.data) != 1 }
            var used: Set<String> = []
            var representations = (pngs + others).filter { used.insert($0.type).inserted }
            // Persisted originals remain authoritative. Supply both common
            // bitmap formats directly so replay does not depend on the source
            // application's provider or a destination's PNG/TIFF conversion.
            // This stays off-main and never uses the 1000px preview asset.
            if !representations.contains(where: { $0.type == UTType.tiff.identifier && orientation(of: $0.data) == 1 }),
               let preferred = (pngs + others).first,
               let bitmap = normalizedCGImage(from: preferred.data),
               let tiff = encode(bitmap, type: .tiff) {
                representations.removeAll { $0.type == UTType.tiff.identifier }
                representations.insert(.init(type: UTType.tiff.identifier, data: tiff), at: min(1, representations.count))
            }
            return .init(representations: representations)
        }
        return result
    }

    static func hasSubstantiveContent(in records: [ClipboardRecord]) -> Bool {
        records.contains(where: hasSubstantiveText)
    }

    private static func hasSubstantiveText(_ record: ClipboardRecord) -> Bool {
        var fileAlternatives: Set<String> = []
        for representation in record.representations {
            if representation.type == sourceFilenameType, let name = String(data: representation.data, encoding: .utf8) {
                fileAlternatives.insert(name)
            }
            if representation.type == "public.file-url", let value = String(data: representation.data, encoding: .utf8),
               let url = URL(string: value), url.isFileURL {
                let pathURL = (url as NSURL).filePathURL ?? url
                fileAlternatives.formUnion([pathURL.lastPathComponent, pathURL.path])
            }
            if representation.type == "NSFilenamesPboardType",
               let paths = try? PropertyListSerialization.propertyList(from: representation.data, format: nil) as? [String] {
                let names = paths.map { URL(fileURLWithPath: $0).lastPathComponent }
                fileAlternatives.formUnion(paths + names + [names.joined(separator: "\n"), paths.joined(separator: "\n")])
            }
        }
        for representation in record.representations {
            if htmlTypes.contains(representation.type),
               let html = String(data: representation.data, encoding: .utf8),
               !ClipboardSnapshot.plainHTML(html).isEmpty { return true }
            if ["public.rtf", "NeXT Rich Text Format v1.0 pasteboard type"].contains(representation.type),
               let value = NSAttributedString(rtf: representation.data, documentAttributes: nil)?.string,
               !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return true }
            if textTypes.contains(representation.type) {
                let encoding: String.Encoding = representation.type.contains("utf16") ? .utf16 : .utf8
                let text = (String(data: representation.data, encoding: encoding) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if text.isEmpty { continue }
                if fileAlternatives.contains(text) { continue }
                // A browser's source URL is an alternative representation, not prose.
                if let url = URL(string: text), ["http", "https", "file"].contains(url.scheme ?? ""), !text.contains(where: \.isWhitespace) { continue }
                return true
            }
        }
        return false
    }

    private static func embeddedImage(in record: ClipboardRecord) -> ClipboardRepresentation? {
        // Web selections containing prose must retain their rich-text semantics.
        let hasText = hasSubstantiveText(record)
        let html = record.representations.filter { htmlTypes.contains($0.type) }
            .compactMap { String(data: $0.data, encoding: .utf8) }
        let imageOnlyMarkup = !hasText && html.allSatisfy { ClipboardSnapshot.plainHTML($0).isEmpty }
        for representation in record.representations where archiveTypes.contains(representation.type) {
            guard let archive = try? PropertyListSerialization.propertyList(from: representation.data, format: nil) as? [String: Any],
                  let main = archive["WebMainResource"] as? [String: Any] else { continue }
            if let data = main["WebResourceData"] as? Data, isImage(data), let type = typeIdentifier(for: data) {
                return .init(type: type, data: data)
            }
            guard imageOnlyMarkup, let data = main["WebResourceData"] as? Data,
                  let markup = String(data: data, encoding: .utf8),
                  ClipboardSnapshot.plainHTML(markup).isEmpty,
                  let source = singleImageSource(markup) else { continue }
            if let image = dataImage(source) { return image }
            let base = (main["WebResourceURL"] as? String).flatMap(URL.init(string:))
            let resolved = URL(string: source, relativeTo: base)?.absoluteURL.absoluteString
            let resources = archive["WebSubresources"] as? [[String: Any]] ?? []
            for resource in resources {
                guard let resourceURL = resource["WebResourceURL"] as? String,
                      resourceURL == resolved || resourceURL == source,
                      let bytes = resource["WebResourceData"] as? Data, isImage(bytes),
                      let type = typeIdentifier(for: bytes) else { continue }
                return .init(type: type, data: bytes)
            }
        }
        guard imageOnlyMarkup else { return nil }
        for markup in html {
            if let source = singleImageSource(markup), let image = dataImage(source) { return image }
        }
        return nil
    }

    private static func singleImageSource(_ html: String) -> String? {
        guard let tags = try? NSRegularExpression(pattern: "(?is)<img\\b[^>]*>"),
              let attributes = try? NSRegularExpression(pattern: "(?is)\\bsrc\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s>]+))") else { return nil }
        let range = NSRange(html.startIndex..., in: html)
        let images = tags.matches(in: html, range: range)
        guard images.count == 1, let image = images.first,
              let attribute = attributes.firstMatch(in: html, range: image.range) else { return nil }
        for index in 1...3 {
            if let range = Range(attribute.range(at: index), in: html) {
                return String(html[range]).replacingOccurrences(of: "&amp;", with: "&")
            }
        }
        return nil
    }

    private static func dataImage(_ source: String) -> ClipboardRepresentation? {
        guard source.lowercased().hasPrefix("data:image/"), let comma = source.firstIndex(of: ",") else { return nil }
        let header = source[..<comma].lowercased()
        guard header.hasSuffix(";base64"),
              let data = Data(base64Encoded: String(source[source.index(after: comma)...]), options: .ignoreUnknownCharacters),
              isImage(data), let type = typeIdentifier(for: data) else { return nil }
        return .init(type: type, data: data)
    }
}
