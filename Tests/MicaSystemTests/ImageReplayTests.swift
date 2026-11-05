import AppKit
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import Mica
import MicaCore

/// History replay must advertise native bitmap formats as well as the original
/// encoded image. Named pasteboards and an injected dispatcher leave the user's
/// clipboard and applications untouched.
final class ImageReplayTests: XCTestCase, @unchecked Sendable {
    private func image(type: UTType = .png, width: Int = 1200, height: Int = 800, orientation: Int = 1) throws -> Data {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 0.8, green: 0.3, blue: 0.1, alpha: 0.7))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let output = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(output, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), [kCGImagePropertyOrientation: orientation] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return output as Data
    }

    @MainActor func testPNGHistoryReplaysAfterReopenAndClipboardOverwriteToNativeReaders() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Vestigio-replay-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let board = NSPasteboard(name: .init("vestigio.replay.\(UUID())"))
        defer { board.releaseGlobally() }
        let sourceURL = root.appendingPathComponent("Original.png")
        let original = try image()
        try original.write(to: sourceURL)
        let snapshot = ClipboardSnapshot(records: [.init(representations: [
            .init(type: "public.file-url", data: Data(sourceURL.absoluteString.utf8))
        ])], sourceBundleID: "test.images", sourceName: "Images", copiedAt: Date())
        let draft = try XCTUnwrap(snapshot.makeDraft())
        let library = root.appendingPathComponent("Library")
        let writer = try MicaRepository(root: library)
        let saved = try await writer.upsert(draft)
        try FileManager.default.removeItem(at: sourceURL)

        // Reconstruct from the persisted record, after both the source file and
        // the system clipboard's previous image representation are gone.
        let reopened = try MicaRepository(root: library)
        let stored = try await reopened.records(for: saved.id)
        var deliveries = 0
        let service = PasteService(pasteboard: board, eventDispatcher: { _, version in
            XCTAssertEqual(board.changeCount, version)
            XCTAssertEqual(board.data(forType: .png), original)
            let tiffReceiver = TIFFOnlyImageTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
            tiffReceiver.isRichText = true
            tiffReceiver.importsGraphics = true
            XCTAssertTrue(tiffReceiver.readSelection(from: board), "A native consumer accepting TIFF must receive the image without a prior PNG reader")
            let receiver = NSTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
            receiver.isRichText = true
            receiver.importsGraphics = true
            XCTAssertTrue(receiver.readSelection(from: board), "A native rich text view must accept the historical image")
            if let storage = receiver.textStorage, storage.length > 0 {
                XCTAssertNotNil(storage.attribute(.attachment, at: 0, effectiveRange: nil), "Paste must insert an image attachment")
            } else { XCTFail("The image attachment was not inserted") }
            let tiff = try? XCTUnwrap(board.data(forType: .tiff))
            XCTAssertEqual(tiff.flatMap(ClipboardImage.normalizedCGImage)?.width, 1200)
            XCTAssertEqual(tiff.flatMap(ClipboardImage.normalizedCGImage)?.height, 800)
            XCTAssertNotNil(NSImage(pasteboard: board))
            XCTAssertEqual((board.readObjects(forClasses: [NSImage.self], options: nil) as? [NSImage])?.count, 1)
            XCTAssertNil(board.data(forType: .fileURL))
            deliveries += 1
            return .sent
        })
        for _ in 0..<2 {
            board.clearContents()
            board.setString("Copied something else", forType: .string)
            let prepared = await Task.detached { ClipboardImage.imageRecordsForPaste(stored) }.value
            let outcome = await service.paste(records: try XCTUnwrap(prepared))
            XCTAssertEqual(outcome, .sent)
        }
        XCTAssertEqual(deliveries, 2)
    }

    func testNativeTIFFFallbackUsesFullOrientedPixelsAndKeepsOriginal() throws {
        let original = try image(type: .jpeg, width: 1500, height: 900, orientation: 6)
        let prepared = try XCTUnwrap(ClipboardImage.imageRecordsForPaste([.init(representations: [
            .init(type: "public.jpeg", data: original),
            .init(type: "public.url", data: Data("https://fixture.invalid/expired.jpg".utf8))
        ])]))
        let formats = try XCTUnwrap(prepared.first?.representations)
        XCTAssertEqual(formats.first(where: { $0.type == "public.jpeg" })?.data, original)
        XCTAssertFalse(formats.contains { $0.type == "public.url" })
        for type in ["public.png", "public.tiff"] {
            let data = try XCTUnwrap(formats.first(where: { $0.type == type })?.data)
            let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
            let pixels = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
            XCTAssertEqual(pixels.width, 900)
            XCTAssertEqual(pixels.height, 1500)
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
            XCTAssertEqual((properties?[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1, 1)
        }
    }

    func testExistingTIFFIsReusedAndSeparateImagesKeepTheirOwnFormats() throws {
        let tiff = try image(type: .tiff, width: 70, height: 40)
        let png = try image(width: 30, height: 60)
        let prepared = try XCTUnwrap(ClipboardImage.imageRecordsForPaste([
            .init(representations: [.init(type: "public.tiff", data: tiff)]),
            .init(representations: [.init(type: "public.png", data: png)])
        ]))
        XCTAssertEqual(prepared.count, 2)
        XCTAssertEqual(prepared[0].representations.first(where: { $0.type == "public.tiff" })?.data, tiff)
        for (record, expected) in zip(prepared, [(70, 40), (30, 60)]) {
            XCTAssertEqual(record.representations.filter { $0.type == "public.tiff" }.count, 1)
            let data = try XCTUnwrap(record.representations.first(where: { $0.type == "public.tiff" })?.data)
            let pixels = try XCTUnwrap(ClipboardImage.normalizedCGImage(from: data))
            XCTAssertEqual(pixels.width, expected.0)
            XCTAssertEqual(pixels.height, expected.1)
        }
    }

    @MainActor func testAlreadyOpenLibraryUsesMostRecentlyActivatedExternalApplication() throws {
        // Register this CLI test process with AppKit before requesting its
        // NSRunningApplication identity. No window or application activation.
        _ = NSApplication.shared
        // Inject notifications without activating any real application. A
        // running foreground-capable process supplies AppKit's identity object.
        guard let external = NSWorkspace.shared.runningApplications.first(where: {
            $0.activationPolicy == .regular && $0.processIdentifier != ProcessInfo.processInfo.processIdentifier && !$0.isTerminated
        }) else { throw XCTSkip("No external regular application is running") }
        let board = NSPasteboard(name: .init("vestigio.target.\(UUID())"))
        defer { board.releaseGlobally() }
        let notifications = NotificationCenter()
        let service = PasteService(pasteboard: board, activationNotifications: notifications)
        service.target = nil
        notifications.post(name: NSWorkspace.didActivateApplicationNotification, object: nil,
                           userInfo: [NSWorkspace.applicationUserInfoKey: external])
        XCTAssertEqual(service.target?.processIdentifier, external.processIdentifier)

        // Activating Vestigio itself (such as clicking its existing window)
        // must not replace the remembered destination with the clipboard app.
        let current = NSRunningApplication.current
        XCTAssertEqual(current.processIdentifier, ProcessInfo.processInfo.processIdentifier)
        notifications.post(name: NSWorkspace.didActivateApplicationNotification, object: nil,
                           userInfo: [NSWorkspace.applicationUserInfoKey: current])
        XCTAssertEqual(service.target?.processIdentifier, external.processIdentifier)
        notifications.post(name: NSWorkspace.didActivateApplicationNotification, object: nil)
        XCTAssertEqual(service.target?.processIdentifier, external.processIdentifier)
    }

    @MainActor func testExplicitDestinationSurvivesTargetChangesAndNilStaysNil() async throws {
        guard let external = NSWorkspace.shared.runningApplications.first(where: {
            $0.activationPolicy == .regular && $0.processIdentifier != ProcessInfo.processInfo.processIdentifier && !$0.isTerminated
        }) else { throw XCTSkip("No external regular application is running") }
        let board = NSPasteboard(name: .init("vestigio.destination.\(UUID())"))
        defer { board.releaseGlobally() }
        var destinations: [pid_t?] = []
        let service = PasteService(pasteboard: board, eventDispatcher: { destination, _ in
            destinations.append(destination?.processIdentifier)
            return .copiedOnly
        }, activationNotifications: NotificationCenter())
        service.target = nil
        _ = await service.paste(records: ClipDraft.text("Fixture").records, to: external)
        service.target = external
        _ = await service.paste(records: ClipDraft.text("Fixture").records, to: nil)
        XCTAssertEqual(destinations, [external.processIdentifier, nil])
    }
}

/// Applications may restrict their rich-text image import to the native TIFF
/// format. Use AppKit's real importer instead of only checking stored bytes.
@MainActor private final class TIFFOnlyImageTextView: NSTextView {
    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] { [.tiff] }
}
