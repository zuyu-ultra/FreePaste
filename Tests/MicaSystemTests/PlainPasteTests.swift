import AppKit
import XCTest
@testable import Mica
import MicaCore

/// All cases use a private named pasteboard and synthetic dispatch outcomes.
/// No system clipboard, accessibility prompts, or real paste events are used.
final class PlainPasteTests: XCTestCase, @unchecked Sendable {
    @MainActor private func makeBoard() -> NSPasteboard {
        NSPasteboard(name: .init("local.joey.mica.plain-tests.\(UUID().uuidString)"))
    }

    @MainActor private func write(_ records: [ClipboardRecord], to board: NSPasteboard) {
        let items = records.map { record in
            let item = NSPasteboardItem()
            for representation in record.representations {
                XCTAssertTrue(item.setData(representation.data, forType: .init(representation.type)))
            }
            return item
        }
        board.clearContents()
        XCTAssertTrue(board.writeObjects(items))
    }

    @MainActor private func records(on board: NSPasteboard) -> [ClipboardRecord] {
        (board.pasteboardItems ?? []).map { item in
            ClipboardRecord(representations: item.types.filter { $0 != ClipboardMonitor.originType }.compactMap { type in
                item.data(forType: type).map { .init(type: type.rawValue, data: $0) }
            })
        }
    }

    @MainActor private func richRecord(_ text: String) throws -> ClipboardRecord {
        let attributed = NSAttributedString(string: text, attributes: [.font: NSFont.boldSystemFont(ofSize: 22)])
        let rtf = try attributed.data(from: NSRange(location: 0, length: attributed.length),
                                      documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        return .init(representations: [
            .init(type: NSPasteboard.PasteboardType.string.rawValue, data: Data(text.utf8)),
            .init(type: NSPasteboard.PasteboardType.rtf.rawValue, data: rtf),
            // macOS advertises this RTF text alternative beside public.rtf.
            // Supply its exact bytes explicitly so full ordered-array equality
            // checks every original format instead of ignoring synthesized data.
            .init(type: "public.utf16-external-plain-text", data: try XCTUnwrap(text.data(using: .utf16))),
            .init(type: NSPasteboard.PasteboardType.html.rawValue, data: Data("<b>rich alternative</b>".utf8)),
            .init(type: "local.joey.fixture.binary", data: Data([0, 255, 10, 128]))
        ])
    }

    @MainActor func testSentPasteUsesOnlyTextThenRestoresAllOriginalFormatsAfterDwell() async throws {
        let board = makeBoard()
        defer { board.releaseGlobally() }
        let original = [try richRecord("保留格式 — original")]
        write(original, to: board)
        var sentAt: ContinuousClock.Instant?
        let service = PasteService(pasteboard: board, eventDispatcher: { _, version in
            XCTAssertEqual(board.changeCount, version)
            XCTAssertEqual(board.string(forType: .string), "保留格式 — original")
            XCTAssertEqual(Set(board.pasteboardItems?.first?.types ?? []), [.string, ClipboardMonitor.originType])
            sentAt = .now
            return .sent
        })
        let outcome = await service.pasteCurrentClipboardAsPlainText()
        XCTAssertEqual(outcome, .sent)
        XCTAssertEqual(records(on: board), original)
        XCTAssertTrue(board.types?.contains(ClipboardMonitor.originType) == true)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(sentAt).duration(to: .now), .milliseconds(250))
    }

    @MainActor func testMissingEventPermissionFallbackKeepsPlainTextForManualPaste() async throws {
        let board = makeBoard()
        defer { board.releaseGlobally() }
        write([try richRecord("manual paste")], to: board)
        let service = PasteService(pasteboard: board, eventDispatcher: { _, _ in .copiedOnly })
        let outcome = await service.pasteCurrentClipboardAsPlainText()
        XCTAssertEqual(outcome, .copiedOnly)
        XCTAssertEqual(board.string(forType: .string), "manual paste")
        XCTAssertNil(board.data(forType: .rtf))
        XCTAssertNil(board.data(forType: .html))
    }

    @MainActor func testRTFAndHTMLFallbacksUseLocalTextExtraction() async throws {
        let board = makeBoard()
        defer { board.releaseGlobally() }
        let rtf = try XCTUnwrap(richRecord("RTF 中文").representations.first { $0.type == "public.rtf" })
        let fixtures: [(ClipboardRecord, String)] = [
            (.init(representations: [rtf]), "RTF 中文"),
            (.init(representations: [.init(type: "public.html", data: Data("<p>你好 &amp; text<br>第二行</p><script>hidden</script><img src='https://invalid.example/remote.png'>".utf8))]), "你好 & text\n第二行"),
            (.init(representations: [.init(type: "public.utf16-external-plain-text", data: try XCTUnwrap("UTF16 中文".data(using: .utf16)))]), "UTF16 中文")
        ]
        for (record, expected) in fixtures {
            write([record], to: board)
            let service = PasteService(pasteboard: board, eventDispatcher: { _, _ in
                XCTAssertEqual(board.string(forType: .string), expected)
                XCTAssertNil(board.data(forType: .rtf))
                XCTAssertNil(board.data(forType: .html))
                return .copiedOnly
            })
            let outcome = await service.pasteCurrentClipboardAsPlainText()
            XCTAssertEqual(outcome, .copiedOnly)
        }
    }

    @MainActor func testNonTextAndMixedContentsDoNotChangeClipboardOrDispatch() async throws {
        let board = makeBoard()
        defer { board.releaseGlobally() }
        let image = ClipboardRecord(representations: [.init(type: "public.png", data: Data([137, 80, 78, 71]))])
        for original in [[image], [try richRecord("text"), image]] {
            write(original, to: board)
            let version = board.changeCount
            let service = PasteService(pasteboard: board, eventDispatcher: { _, _ in
                XCTFail("Non-text contents must not dispatch")
                return .sent
            })
            let outcome = await service.pasteCurrentClipboardAsPlainText()
            if case .failed = outcome {} else { XCTFail("Expected non-text failure") }
            XCTAssertEqual(board.changeCount, version)
            XCTAssertEqual(records(on: board), original)
        }
    }

    @MainActor func testNewCopyDuringDwellIsNeverOverwritten() async throws {
        let board = makeBoard()
        defer { board.releaseGlobally() }
        write([try richRecord("old rich text")], to: board)
        let service = PasteService(pasteboard: board, eventDispatcher: { _, _ in
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(30))
                board.clearContents()
                board.setString("new external copy", forType: .string)
            }
            return .sent
        })
        let outcome = await service.pasteCurrentClipboardAsPlainText()
        XCTAssertEqual(outcome, .sent)
        XCTAssertEqual(board.string(forType: .string), "new external copy")
        XCTAssertNil(board.data(forType: .rtf))
        XCTAssertFalse(board.types?.contains(ClipboardMonitor.originType) == true)
    }

    @MainActor func testRapidPlainPastesRestoreBeforeNextSnapshot() async throws {
        let board = makeBoard()
        defer { board.releaseGlobally() }
        let original = [try richRecord("first"), try richRecord("second")]
        write(original, to: board)
        var dispatches = 0
        let firstSent = expectation(description: "First dispatch reached")
        let service = PasteService(pasteboard: board, eventDispatcher: { _, _ in
            dispatches += 1
            XCTAssertEqual(board.string(forType: .string), "first\nsecond")
            if dispatches == 1 { firstSent.fulfill() }
            return .sent
        })
        let first = Task { @MainActor in await service.pasteCurrentClipboardAsPlainText() }
        await fulfillment(of: [firstSent], timeout: 2)
        let second = Task { @MainActor in await service.pasteCurrentClipboardAsPlainText() }
        let firstOutcome = await first.value
        let secondOutcome = await second.value
        XCTAssertEqual(firstOutcome, .sent)
        XCTAssertEqual(secondOutcome, .sent)
        XCTAssertEqual(dispatches, 2)
        XCTAssertEqual(records(on: board), original, "The second transaction must snapshot restored rich data, not temporary text")
    }

    @MainActor func testCancellationAfterSendStillRestoresRichClipboard() async throws {
        let board = makeBoard()
        defer { board.releaseGlobally() }
        let original = [try richRecord("cancel after send")]
        write(original, to: board)
        let sent = expectation(description: "Synthetic event dispatched")
        let service = PasteService(pasteboard: board, eventDispatcher: { _, _ in
            sent.fulfill()
            return .sent
        })
        let task = Task { @MainActor in await service.pasteCurrentClipboardAsPlainText() }
        await fulfillment(of: [sent], timeout: 2)
        task.cancel()
        let outcome = await task.value
        XCTAssertEqual(outcome, .sent)
        XCTAssertEqual(records(on: board), original)
    }

    @MainActor func testNormalRichPasteDoesNotAdoptTemporaryPlainTextBehavior() async throws {
        let board = makeBoard()
        defer { board.releaseGlobally() }
        let original = [try richRecord("normal rich paste")]
        let service = PasteService(pasteboard: board, eventDispatcher: { _, _ in
            XCTAssertNotNil(board.data(forType: .rtf))
            XCTAssertNotNil(board.data(forType: .html))
            return .sent
        })
        let outcome = await service.paste(records: original)
        XCTAssertEqual(outcome, .sent)
        XCTAssertEqual(records(on: board), original)
    }
}
