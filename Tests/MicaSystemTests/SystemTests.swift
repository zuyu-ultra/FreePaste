import AppKit
import CoreText
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import Mica
import MicaCore

/// Integration tests use an ephemeral named pasteboard. They never read or write
/// NSPasteboard.general, request privacy permissions, or post keyboard events.
final class SystemTests: XCTestCase, @unchecked Sendable {
    private func snapshot(_ records: [ClipboardRecord]) -> ClipboardSnapshot {
        ClipboardSnapshot(records: records, sourceBundleID: "test.mica", sourceName: "Test", copiedAt: Date())
    }

    func testTextLinksAndColors() {
        XCTAssertEqual(snapshot(ClipDraft.text("你好 Mica").records).makeDraft()?.text, "你好 Mica")
        XCTAssertEqual(snapshot(ClipDraft.text("https://example.com/page").records).makeDraft()?.kind, .link)
        XCTAssertEqual(snapshot(ClipDraft.text("multiple words https://example.com").records).makeDraft()?.kind, .text)
        XCTAssertEqual(snapshot(ClipDraft.text("#abc").records).makeDraft()?.colorHex, "#AABBCC")
        XCTAssertEqual(ClipboardSnapshot.colorHex("#12345678"), "#12345678")
        XCTAssertNil(ClipboardSnapshot.colorHex("#abcde"))
        XCTAssertNil(ClipboardSnapshot.colorHex("#nothex"))
    }

    func testHTMLIsDecodedLocallyAndOriginalIsPreserved() {
        let html = "<div>你好 &amp; Mica<br>line &#x4e8c;</div><script>secret</script>"
        let records = [ClipboardRecord(representations: [.init(type: "public.html", data: Data(html.utf8))])]
        let result = snapshot(records).makeDraft()
        XCTAssertEqual(result?.kind, .richText)
        XCTAssertEqual(result?.text, "你好 & Mica\nline 二")
        XCTAssertEqual(result?.records, records)
    }

    @MainActor func testRTFTextExtraction() async throws {
        let attributed = NSAttributedString(string: "Bold Mica", attributes: [.font: NSFont.boldSystemFont(ofSize: 18)])
        let data = try attributed.data(from: NSRange(location: 0, length: 9), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        let records = [ClipboardRecord(representations: [.init(type: "public.rtf", data: data)])]
        let result = snapshot(records).makeDraft()
        XCTAssertEqual(result?.kind, .richText)
        XCTAssertEqual(result?.text, "Bold Mica")
        XCTAssertEqual(result?.records, records)
    }

    func testNativeColor() throws {
        let data = try NSKeyedArchiver.archivedData(withRootObject: NSColor(srgbRed: 0.2, green: 0.4, blue: 0.6, alpha: 1), requiringSecureCoding: true)
        let records = [ClipboardRecord(representations: [.init(type: "com.apple.cocoa.pasteboard.color", data: data)])]
        XCTAssertEqual(snapshot(records).makeDraft()?.colorHex, "#336699")
    }

    func testFileReferenceCreatesResolvableBookmark() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("mica-file-check-\(UUID().uuidString).txt")
        try Data("fixture".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let records = [ClipboardRecord(representations: [.init(type: "public.file-url", data: Data(url.absoluteString.utf8))])]
        let draft = try XCTUnwrap(snapshot(records).makeDraft())
        XCTAssertEqual(draft.kind, .file)
        XCTAssertEqual(draft.files.first?.originalPath, url.path)
        let bookmark = try XCTUnwrap(draft.files.first?.bookmark)
        var stale = false
        let resolved = try URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &stale)
        XCTAssertEqual(resolved.standardizedFileURL, url.standardizedFileURL)
        XCTAssertFalse(stale)
    }

    @MainActor func testCopyPreservesMultipleItemsAndAddsOwnMarker() async throws {
        let board = NSPasteboard(name: .init("local.joey.mica.tests.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        let service = PasteService(pasteboard: board)
        let records = ClipDraft.text("first").records + ClipDraft.text("second").records
        XCTAssertEqual(service.copy(records: records), .copiedOnly)
        XCTAssertEqual(board.pasteboardItems?.count, 2)
        XCTAssertEqual(board.pasteboardItems?.first?.string(forType: .string), "first")
        XCTAssertEqual(board.pasteboardItems?.last?.string(forType: .string), "second")
        XCTAssertTrue(board.pasteboardItems?.allSatisfy { $0.types.contains(ClipboardMonitor.originType) } == true)
        XCTAssertEqual(service.copy(records: [], plainText: "plain"), .copiedOnly)
        XCTAssertEqual(board.string(forType: .string), "plain")
        let version = board.changeCount
        if case .failed = service.copy(records: []) { } else { XCTFail("An empty payload must fail") }
        XCTAssertEqual(board.changeCount, version, "An empty copy must not clear the clipboard")
    }

    @MainActor func testMonitorIgnoresOwnWritesAndSensitiveMarkers() async {
        let board = NSPasteboard(name: .init("local.joey.mica.tests.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        let unexpectedCapture = expectation(description: "No private or own content recorded")
        unexpectedCapture.isInverted = true
        let monitor = ClipboardMonitor(pasteboard: board, onCapture: { _ in unexpectedCapture.fulfill() }, onStatus: { _ in })
        monitor.settings.ignoredBundleIDs = []
        let service = PasteService(pasteboard: board)
        _ = service.copy(records: ClipDraft.text("own fixture").records)
        monitor.poll()
        for marker in ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType", "org.nspasteboard.AutoGeneratedType"] {
            let item = NSPasteboardItem()
            item.setString("private fixture", forType: .string)
            item.setString("", forType: NSPasteboard.PasteboardType(marker))
            board.clearContents(); board.writeObjects([item]); monitor.poll()
        }
        await fulfillment(of: [unexpectedCapture], timeout: 0.2)
        monitor.stop()
    }

    @MainActor func testMonitorCapturesAndTimedPauseResumes() async {
        let board = NSPasteboard(name: .init("local.joey.mica.tests.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        let captured = expectation(description: "Two public revisions captured")
        captured.expectedFulfillmentCount = 2
        var values: [String] = []
        let monitor = ClipboardMonitor(pasteboard: board, onCapture: { draft in values.append(draft.text); captured.fulfill() }, onStatus: { _ in })
        monitor.settings.ignoredBundleIDs = []
        board.clearContents(); board.setString("public fixture", forType: .string); monitor.poll()
        monitor.settings.isPaused = true
        board.clearContents(); board.setString("paused fixture", forType: .string); monitor.poll()
        monitor.settings.pausedUntil = Date(timeIntervalSinceNow: -1)
        board.clearContents(); board.setString("resumed fixture", forType: .string); monitor.poll()
        await fulfillment(of: [captured], timeout: 3)
        XCTAssertEqual(values, ["public fixture", "resumed fixture"])
        monitor.stop()
    }

    @MainActor func testMarkOwnWriteDoesNotSkipExternalRevision() async {
        let board = NSPasteboard(name: .init("local.joey.mica.tests.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        let captured = expectation(description: "External revision retained")
        let monitor = ClipboardMonitor(pasteboard: board, onCapture: { draft in
            XCTAssertEqual(draft.text, "external")
            captured.fulfill()
        }, onStatus: { _ in })
        monitor.settings.ignoredBundleIDs = []
        _ = PasteService(pasteboard: board).copy(records: ClipDraft.text("own").records)
        board.clearContents(); board.setString("external", forType: .string)
        monitor.markOwnWrite()
        monitor.poll()
        await fulfillment(of: [captured], timeout: 3)
        monitor.stop()
    }

    @MainActor func testPermissionProbeDiscardsCurrentRevisionEvenWhenPausedOrExcluded() async {
        let board = NSPasteboard(name: .init("local.joey.mica.tests.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        let futureCapture = expectation(description: "Only a future copy may be captured")
        var values: [String] = []
        let monitor = ClipboardMonitor(pasteboard: board, onCapture: { draft in
            values.append(draft.text)
            XCTAssertEqual(draft.text, "future copy", "Permission probes must never persist their contents")
            futureCapture.fulfill()
        }, onStatus: { _ in })
        monitor.settings.ignoredBundleIDs = []
        board.clearContents(); board.setString("existing unmarked content", forType: .string)
        monitor.requestReadAccess()
        monitor.poll()

        monitor.settings.isPaused = true
        board.clearContents(); board.setString("paused private content", forType: .string)
        monitor.requestReadAccess()
        monitor.settings.isPaused = false
        monitor.poll()

        monitor.settings.ignoredBundleIDs = [NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""]
        board.clearContents(); board.setString("excluded private content", forType: .string)
        monitor.requestReadAccess()
        monitor.settings.ignoredBundleIDs = []
        monitor.poll()

        board.clearContents(); board.setString("future copy", forType: .string)
        monitor.poll()
        await fulfillment(of: [futureCapture], timeout: 3)
        XCTAssertEqual(values, ["future copy"])
        monitor.stop()
    }

    @MainActor func testDispatchQueueKeepsFirstPayloadAvailableAfterSendDespiteCancellation() async {
        let board = NSPasteboard(name: .init("local.joey.mica.tests.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        let service = PasteService(pasteboard: board)
        let queue = PasteDispatchQueue()
        let firstSent = expectation(description: "First synthetic dispatch")
        let consumed = expectation(description: "Delayed consumers saw their own payloads")
        consumed.expectedFulfillmentCount = 2
        var receipts: [String] = []
        var dispatchTimes: [ContinuousClock.Instant] = []
        let first = Task { @MainActor in
            await queue.perform {
                XCTAssertEqual(service.copy(records: ClipDraft.text("first").records), .copiedOnly)
                dispatchTimes.append(.now)
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(100))
                    receipts.append(board.string(forType: .string) ?? "")
                    consumed.fulfill()
                }
                firstSent.fulfill()
                return .sent // Fake event: no CGEvent, TCC request, or general pasteboard.
            }
        }
        await fulfillment(of: [firstSent], timeout: 3)
        first.cancel()
        let second = Task { @MainActor in
            await queue.perform {
                XCTAssertEqual(service.copy(records: ClipDraft.text("second").records), .copiedOnly)
                dispatchTimes.append(.now)
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(100))
                    receipts.append(board.string(forType: .string) ?? "")
                    consumed.fulfill()
                }
                return .sent
            }
        }
        let firstOutcome = await first.value
        let secondOutcome = await second.value
        XCTAssertEqual(firstOutcome, .sent)
        XCTAssertEqual(secondOutcome, .sent)
        await fulfillment(of: [consumed], timeout: 3)
        XCTAssertEqual(receipts, ["first", "second"])
        XCTAssertEqual(dispatchTimes.count, 2)
        if dispatchTimes.count == 2 {
            XCTAssertGreaterThanOrEqual(dispatchTimes[0].duration(to: dispatchTimes[1]), .milliseconds(250))
        }
    }

    func testImagePreviewIsBoundedAndOriginalRemainsIntact() throws {
        let data = try Self.ocrFixture()
        let records = [ClipboardRecord(representations: [.init(type: "public.png", data: data)])]
        let draft = try XCTUnwrap(snapshot(records).makeDraft())
        XCTAssertEqual(draft.kind, .image)
        let png = try XCTUnwrap(draft.imageData)
        let source = try XCTUnwrap(CGImageSourceCreateWithData(png as CFData, nil))
        let preview = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(max(preview.width, preview.height), 1000)
        XCTAssertEqual(draft.records, records)
        XCTAssertNil(ClipboardSnapshot.previewPNG(Data("not an image".utf8)))
    }

    static func ocrFixture() throws -> Data {
        let context = try XCTUnwrap(CGContext(data: nil, width: 1800, height: 600, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 1800, height: 600))
        let text = NSAttributedString(string: "MICA TEST 123", attributes: [
            kCTFontAttributeName as NSAttributedString.Key: CTFontCreateWithName("Helvetica" as CFString, 100, nil),
            kCTForegroundColorAttributeName as NSAttributedString.Key: CGColor(gray: 0, alpha: 1)
        ])
        context.textPosition = CGPoint(x: 100, y: 300)
        CTLineDraw(CTLineCreateWithAttributedString(text), context)
        let bitmap = try XCTUnwrap(context.makeImage())
        let result = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(result, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, bitmap, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return result as Data
    }
}

/// Run independently with `swift test --filter OCRIntegrationTests` when needed.
/// Initial Vision model compilation can take longer than subsequent requests.
final class OCRIntegrationTests: XCTestCase, @unchecked Sendable {
    func testLocalVisionRecognition() async throws {
        let text = try await OCRService.recognize(data: SystemTests.ocrFixture())
        XCTAssertTrue(text.contains("MICA TEST 123"))
    }
}
