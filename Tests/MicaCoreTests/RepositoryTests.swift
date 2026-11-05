import XCTest
import Foundation
import CSQLite
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
@testable import MicaCore

final class RepositoryTests: XCTestCase, @unchecked Sendable {
    private func fixture() throws -> (MicaRepository, URL) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("MicaTests-\(UUID().uuidString)")
        return (try MicaRepository(root: directory.appendingPathComponent("Library")), directory)
    }

    private func pngFixture(width: Int = 1800, height: Int = 600, tone: CGFloat = 0.2) throws -> Data {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: tone, green: 0.4, blue: 0.8, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(CGColor(red: 0.9, green: 0.6, blue: tone, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height / 2))
        let image = try XCTUnwrap(context.makeImage())
        let output = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return output as Data
    }

    func testPendingOCRBatchesAreStableAndSurviveReopeningAndRestore() async throws {
        let (repository, directory) = try fixture(); defer { try? FileManager.default.removeItem(at: directory) }
        var images: [ClipItem] = []
        // Deliberately insert out of chronological order, including a timestamp tie.
        for (index, timestamp) in [30.0, 20.0, 20.0, 1.0, 2.0, 3.0].enumerated() {
            let data = try pngFixture(width: 16, height: 16, tone: CGFloat(index + 1) / 10)
            let draft = ClipDraft(kind: .image, title: "Image \(index)", records: [.init(representations: [.init(type: "public.png", data: data)])], imageData: data, copiedAt: Date(timeIntervalSince1970: timestamp))
            images.append(try await repository.upsert(draft))
        }
        try await repository.updateOCR(id: images[3].id, text: "complete", state: .complete)
        try await repository.updateOCR(id: images[4].id, text: "", state: .failed)
        try await repository.updateOCR(id: images[5].id, text: "", state: .none)
        let nonImage = try await repository.upsert(.text("A non-image with pending OCR metadata"))
        try await repository.updateOCR(id: nonImage.id, text: "", state: .pending)
        let expected = Array(images.prefix(3)).sorted {
            $0.createdAt == $1.createdAt ? $0.id.uuidString < $1.id.uuidString : $0.createdAt < $1.createdAt
        }
        let board = try await repository.createBoard(name: "Pending images", color: "#FC6B2D")
        try await repository.addToBoard(itemIDs: [expected[0].id], boardID: board.id)
        // Recency changes must not reorder an already pending image.
        let records = try await repository.records(for: expected[0].id)
        _ = try await repository.upsert(ClipDraft(kind: .image, title: "Recopy", records: records, copiedAt: Date(timeIntervalSince1970: 999)))
        let first = try await repository.pendingOCRItems(limit: 1)
        XCTAssertEqual(first.map(\.id), [expected[0].id])
        XCTAssertEqual(first.first?.boardIDs, [board.id])
        let zero = try await repository.pendingOCRItems(limit: 0)
        let negative = try await repository.pendingOCRItems(limit: -1)
        XCTAssertTrue(zero.isEmpty)
        XCTAssertTrue(negative.isEmpty)

        let backup = directory.appendingPathComponent("Pending.micabackup")
        try await repository.exportBackup(to: backup)
        try await repository.updateOCR(id: expected[0].id, text: "recognized", state: .complete)
        let next = try await repository.pendingOCRItems(limit: 2)
        XCTAssertEqual(next.map(\.id), Array(expected.dropFirst()).map(\.id))
        try await repository.updateOCR(id: expected[1].id, text: "", state: .failed)
        try await repository.updateOCR(id: expected[2].id, text: "recognized", state: .complete)
        let finished = try await repository.pendingOCRItems()
        XCTAssertTrue(finished.isEmpty)

        _ = try await repository.restoreBackup(from: backup)
        let reopened = try MicaRepository(root: repository.root)
        let restored = try await reopened.pendingOCRItems(limit: 100)
        XCTAssertEqual(restored.map(\.id), expected.map(\.id))
        XCTAssertTrue(restored.allSatisfy { $0.kind == .image && $0.ocrState == .pending })
    }

    func testOrderedRepresentationsRoundTripAndDedupPreservesTitleAndBoards() async throws {
        let (repository, directory) = try fixture(); defer { try? FileManager.default.removeItem(at: directory) }
        let records = [ClipboardRecord(representations: [
            ClipboardRepresentation(type: "public.utf8-plain-text", data: Data("Hello 世界".utf8)),
            ClipboardRepresentation(type: "public.rtf", data: Data([0, 1, 2, 255]))
        ]), ClipboardRecord(representations: [ClipboardRepresentation(type: "public.html", data: Data("<b>Hi</b>".utf8))])]
        var draft = ClipDraft(kind: .richText, title: "Initial", text: "Hello 世界", sourceBundleID: "test.one", sourceName: "One", records: records, copiedAt: Date(timeIntervalSince1970: 100))
        let first = try await repository.upsert(draft)
        let board = try await repository.createBoard(name: "Favorites", color: "#123456")
        try await repository.addToBoard(itemIDs: [first.id], boardID: board.id)
        try await repository.updateTitle(id: first.id, title: "My title")
        draft.copiedAt = Date(timeIntervalSince1970: 200); draft.sourceName = "Two"; draft.sourceBundleID = "test.two"
        let repeated = try await repository.upsert(draft)
        XCTAssertEqual(first.id, repeated.id)
        XCTAssertEqual(repeated.title, "My title")
        XCTAssertEqual(repeated.boardIDs, [board.id])
        XCTAssertEqual(repeated.createdAt, Date(timeIntervalSince1970: 100))
        XCTAssertEqual(repeated.copiedAt, Date(timeIntervalSince1970: 200))
        let restored = try await repository.records(for: first.id)
        XCTAssertEqual(restored, records)
        draft.records.reverse()
        let reordered = try await repository.upsert(draft)
        XCTAssertNotEqual(reordered.id, first.id)
        let stats = try await repository.stats()
        XCTAssertEqual(stats.itemCount, 2)
    }

    func testUsedClipMovesToFrontAndSurvivesReopeningAndBackupWithoutChangingCopyMetadata() async throws {
        let (repository, directory) = try fixture(); defer { try? FileManager.default.removeItem(at: directory) }
        let records = [ClipboardRecord(representations: [
            ClipboardRepresentation(type: "public.utf8-plain-text", data: Data("Saved text".utf8)),
            ClipboardRepresentation(type: "public.rtf", data: Data("{\\rtf1 Saved text}".utf8))
        ])]
        let older = try await repository.upsert(ClipDraft(kind: .richText, title: "Older", text: "Saved text",
            sourceBundleID: "test.editor", sourceName: "Editor", records: records, copiedAt: Date(timeIntervalSince1970: 100)))
        var newerDraft = ClipDraft.text("Newer"); newerDraft.copiedAt = Date(timeIntervalSince1970: 200)
        let newer = try await repository.upsert(newerDraft)
        let board = try await repository.createBoard(name: "Custom order", color: "#FC6B2D")
        try await repository.addToBoard(itemIDs: [newer.id, older.id], boardID: board.id)
        try await repository.updateTitle(id: older.id, title: "Keep my title")
        let before = try await repository.item(id: older.id)

        try await repository.recordUse(id: older.id, at: Date(timeIntervalSince1970: 300))
        let promoted = try await repository.search(SearchQuery())
        let after = try await repository.item(id: older.id)
        let boardItems = try await repository.search(SearchQuery(boardID: board.id))
        let copyDateResults = try await repository.search(SearchQuery(fromDate: Date(timeIntervalSince1970: 99), toDate: Date(timeIntervalSince1970: 101)))
        let afterRecords = try await repository.records(for: older.id)
        XCTAssertEqual(promoted.map(\.id), [older.id, newer.id])
        var expected = before
        expected?.lastUsedAt = Date(timeIntervalSince1970: 300)
        XCTAssertEqual(after, expected, "Only the separate use timestamp may change")
        XCTAssertEqual(afterRecords, records)
        XCTAssertEqual(boardItems.map(\.id), [newer.id, older.id], "Manual pinboard ordering must remain stable")
        XCTAssertEqual(copyDateResults.map(\.id), [older.id], "Date filters describe the original copy")

        let reopened = try MicaRepository(root: repository.root)
        let reopenedItems = try await reopened.search(SearchQuery())
        XCTAssertEqual(reopenedItems.map(\.id), [older.id, newer.id])
        let backup = directory.appendingPathComponent("UsedClip.micabackup")
        try await repository.exportBackup(to: backup)
        try await repository.recordUse(id: newer.id, at: Date(timeIntervalSince1970: 400))
        let changed = try await repository.search(SearchQuery())
        XCTAssertEqual(changed.map(\.id), [newer.id, older.id])
        _ = try await repository.restoreBackup(from: backup)
        let restored = try await repository.search(SearchQuery())
        XCTAssertEqual(restored.map(\.id), [older.id, newer.id])

        newerDraft.copiedAt = Date(timeIntervalSince1970: 500)
        let recopied = try await repository.upsert(newerDraft)
        let afterRecopy = try await repository.search(SearchQuery())
        XCTAssertEqual(recopied.id, newer.id)
        XCTAssertEqual(afterRecopy.map(\.id), [newer.id, older.id], "A later copy takes precedence over earlier usage")
    }

    func testUsageColumnOverridesMetadataSnapshotsAndKeepsActivityDayGroupsContiguous() async throws {
        let (repository, directory) = try fixture(); defer { try? FileManager.default.removeItem(at: directory) }
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let yesterday = Date(timeIntervalSince1970: 1_700_006_400)
        let today = yesterday.addingTimeInterval(86400)
        var draft = ClipDraft.text("Yesterday reused"); draft.copiedAt = yesterday.addingTimeInterval(3600)
        let reused = try await repository.upsert(draft)
        draft = .text("Today copied"); draft.copiedAt = today.addingTimeInterval(3600)
        let fresh = try await repository.upsert(draft)
        draft = .text("Yesterday untouched"); draft.copiedAt = yesterday.addingTimeInterval(7200)
        let untouched = try await repository.upsert(draft)

        try await repository.recordUse(id: reused.id, at: today.addingTimeInterval(7200))
        // Renaming stores a metadata snapshot containing the current use date.
        try await repository.updateTitle(id: reused.id, title: "Keep this title")
        let latestUse = today.addingTimeInterval(10800)
        try await repository.recordUse(id: reused.id, at: latestUse)
        let item = try await repository.item(id: reused.id)
        XCTAssertEqual(item?.lastUsedAt, latestUse, "The newer column must override the older metadata snapshot")
        XCTAssertEqual(item?.copiedAt, reused.copiedAt)
        try await repository.updateOCR(id: reused.id, text: "unchanged recency", state: .complete)
        let reopened = try MicaRepository(root: repository.root)
        let results = try await reopened.search(SearchQuery())
        XCTAssertEqual(results.map(\.id), [reused.id, fresh.id, untouched.id])
        XCTAssertEqual(results.first?.lastUsedAt, latestUse, "Other metadata edits must not reset usage")
        var sectionDays: [Date] = []
        for item in results {
            let day = calendar.startOfDay(for: item.latestActivityDate)
            if sectionDays.last != day { sectionDays.append(day) }
        }
        XCTAssertEqual(sectionDays, [calendar.startOfDay(for: today), calendar.startOfDay(for: yesterday)])
        XCTAssertEqual(Set(sectionDays).count, sectionDays.count, "Activity grouping must never repeat a day section")
    }

    func testLegacyClipMetadataWithoutUsageDateDecodesAndUsesItsCopyDate() throws {
        let item = ClipItem(kind: .text, title: "Legacy", copiedAt: Date(timeIntervalSince1970: 100))
        let data = try JSONEncoder().encode(item)
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertNil(fields["lastUsedAt"], "Optional usage must remain compatible with old metadata")
        let decoded = try JSONDecoder().decode(ClipItem.self, from: data)
        XCTAssertNil(decoded.lastUsedAt)
        XCTAssertEqual(decoded.latestActivityDate, decoded.copiedAt)
        var used = decoded
        used.lastUsedAt = Date(timeIntervalSince1970: 200)
        XCTAssertEqual(used.latestActivityDate, used.lastUsedAt)
        used.copiedAt = Date(timeIntervalSince1970: 300)
        XCTAssertEqual(used.latestActivityDate, used.copiedAt)
    }

    func testRecentlyUsedHistorySurvivesRetentionAndMissingUseDoesNotCreateEntries() async throws {
        let (repository, directory) = try fixture(); defer { try? FileManager.default.removeItem(at: directory) }
        let now = Date(timeIntervalSince1970: 20_000_000)
        var draft = ClipDraft.text("Used old entry"); draft.copiedAt = now.addingTimeInterval(-100 * 86400)
        let used = try await repository.upsert(draft)
        draft = .text("Expired entry"); draft.copiedAt = now.addingTimeInterval(-100 * 86400)
        _ = try await repository.upsert(draft)
        try await repository.recordUse(id: used.id, at: now)
        // An older completion must never move the clip's latest use backwards.
        try await repository.recordUse(id: used.id, at: now.addingTimeInterval(-100 * 86400))
        do {
            try await repository.recordUse(id: UUID(), at: now)
            XCTFail("Using a missing clip must fail")
        } catch RepositoryError.missingItem {}
        try await repository.prune(retentionDays: 30, now: now)
        let remaining = try await repository.search(SearchQuery())
        XCTAssertEqual(remaining.map(\.id), [used.id])
        XCTAssertEqual(remaining.first?.copiedAt, used.copiedAt)
    }

    func testVersionOneLibraryMigratesAndKeepsItsExistingHistoryOrder() async throws {
        let (repository, directory) = try fixture(); defer { try? FileManager.default.removeItem(at: directory) }
        var draft = ClipDraft.text("Legacy older"); draft.copiedAt = Date(timeIntervalSince1970: 100)
        let older = try await repository.upsert(draft)
        draft = .text("Legacy newer"); draft.copiedAt = Date(timeIntervalSince1970: 200)
        let newer = try await repository.upsert(draft)
        // Recreate exactly the version-1 schema while retaining real metadata
        // and payload files, then reopen through the production migration path.
        var connection: OpaquePointer?
        XCTAssertEqual(sqlite3_open(repository.root.appendingPathComponent("mica.sqlite").path, &connection), SQLITE_OK)
        defer { sqlite3_close(connection) }
        for sql in ["DROP INDEX clips_recent", "ALTER TABLE clips DROP COLUMN last_used", "PRAGMA user_version=1"] {
            guard sqlite3_exec(connection, sql, nil, nil, nil) == SQLITE_OK else {
                throw RepositoryError.database(String(cString: sqlite3_errmsg(connection)))
            }
        }
        let legacyBackup = directory.appendingPathComponent("Legacy.micabackup")
        try await repository.exportBackup(to: legacyBackup)
        let migrated = try MicaRepository(root: repository.root)
        let initial = try await migrated.search(SearchQuery())
        XCTAssertEqual(initial.map(\.id), [newer.id, older.id])
        try await migrated.recordUse(id: older.id, at: Date(timeIntervalSince1970: 300))
        let promoted = try await migrated.search(SearchQuery())
        XCTAssertEqual(promoted.map(\.id), [older.id, newer.id])
        let original = try await migrated.records(for: older.id)
        XCTAssertEqual(original.first?.representations.first?.data, Data("Legacy older".utf8))
        _ = try await migrated.restoreBackup(from: legacyBackup)
        let restored = try await migrated.search(SearchQuery())
        XCTAssertEqual(restored.map(\.id), [newer.id, older.id])
        try await migrated.recordUse(id: older.id, at: Date(timeIntervalSince1970: 400))
        let promotedAfterRestore = try await migrated.search(SearchQuery())
        XCTAssertEqual(promotedAfterRestore.map(\.id), [older.id, newer.id])
    }

    func testSearchChineseLiteralPunctuationOCRAndCombinedFilters() async throws {
        let (repository, directory) = try fixture(); defer { try? FileManager.default.removeItem(at: directory) }
        let now = Date()
        let first = try await repository.upsert(ClipDraft(kind: .image, title: "Screen", sourceBundleID: "test.safari", sourceName: "Safari", records: [ClipboardRecord(representations: [ClipboardRepresentation(type: "public.png", data: Data([1, 2, 3]))])], imageData: Data([1, 2, 3]), copiedAt: now))
        try await repository.updateOCR(id: first.id, text: "中文剪贴板 100% _ a\"b OR NOT", state: .complete)
        _ = try await repository.upsert(.text("Unrelated entry"))
        let board = try await repository.createBoard(name: "Work", color: "#123456")
        try await repository.addToBoard(itemIDs: [first.id], boardID: board.id)
        for needle in ["中", "中文", "剪贴板", "100%", "%", "_", "a\"b", "OR NOT"] {
            let hits = try await repository.search(SearchQuery(text: needle))
            XCTAssertEqual(hits.map(\.id), [first.id], needle)
        }
        let matches = try await repository.search(SearchQuery(text: "剪贴板", kind: .image, sourceBundleID: "test.safari", boardID: board.id, fromDate: now.addingTimeInterval(-1), toDate: now.addingTimeInterval(1), favoritesOnly: true))
        XCTAssertEqual(matches.map(\.id), [first.id])
        let wrong = try await repository.search(SearchQuery(text: "剪贴板", kind: .text))
        XCTAssertTrue(wrong.isEmpty)
        try await repository.updateTitle(id: first.id, title: "RenamedTitle")
        let renamed = try await repository.search(SearchQuery(text: "RenamedTitle"))
        XCTAssertEqual(renamed.map(\.id), [first.id])
        let sources = try await repository.sources()
        XCTAssertTrue(sources.contains(where: { $0.bundleID == "test.safari" }))
    }

    func testBoardsOrderingMembershipReplacementPruningAndDeletion() async throws {
        let (repository, directory) = try fixture(); defer { try? FileManager.default.removeItem(at: directory) }
        let old = Date().addingTimeInterval(-86400 * 100)
        var draft = ClipDraft.text("old pinned"); draft.copiedAt = old
        let first = try await repository.upsert(draft)
        draft = .text("old unpinned"); draft.copiedAt = old
        let second = try await repository.upsert(draft)
        let third = try await repository.upsert(.text("recent"))
        let board = try await repository.createBoard(name: "One", color: "red")
        let board2 = try await repository.createBoard(name: "Two", color: "blue")
        try await repository.setBoards(itemIDs: [first.id, third.id], boardIDs: [board.id, board2.id])
        try await repository.reorderItems(boardID: board.id, itemIDs: [third.id, first.id])
        let ordered = try await repository.search(SearchQuery(boardID: board.id))
        XCTAssertEqual(ordered.map(\.id), [third.id, first.id])
        try await repository.prune(retentionDays: 30)
        let pruned = try await repository.item(id: second.id)
        XCTAssertNil(pruned)
        try await repository.removeFromBoard(itemIDs: [first.id], boardID: board.id)
        let preserved = try await repository.item(id: first.id)
        XCTAssertEqual(preserved?.boardIDs, [board2.id])
        try await repository.clearHistory()
        let stillPinned = try await repository.search(SearchQuery())
        XCTAssertEqual(stillPinned.count, 2)
        try await repository.setBoards(itemIDs: [first.id], boardIDs: [])
        try await repository.deleteBoard(id: board2.id)
        try await repository.prune(retentionDays: 30)
        let final = try await repository.search(SearchQuery())
        XCTAssertEqual(final.map(\.id), [third.id])
        let boards = try await repository.boards()
        XCTAssertEqual(boards.first?.count, 1)
        try await repository.clearHistory(includePinned: true)
        let emptied = try await repository.stats()
        XCTAssertEqual(emptied.itemCount, 0)
    }

    func testArchiveRetainsFolderAfterOriginalDeletionAndRecopy() async throws {
        let (repository, directory) = try fixture(); defer { try? FileManager.default.removeItem(at: directory) }
        let external = directory.appendingPathComponent("original-folder")
        try FileManager.default.createDirectory(at: external, withIntermediateDirectories: true)
        try Data("archived contents".utf8).write(to: external.appendingPathComponent("content.txt"))
        let ref = FileReference(originalPath: external.path, name: "original-folder")
        let record = ClipboardRecord(representations: [ClipboardRepresentation(type: "public.file-url", data: Data(external.absoluteString.utf8))])
        let draft = ClipDraft(kind: .file, title: "Folder", records: [record], files: [ref])
        let item = try await repository.upsert(draft)
        try await repository.archiveFiles(itemID: item.id)
        try FileManager.default.removeItem(at: external)
        let recopied = try await repository.upsert(draft)
        XCTAssertNotNil(recopied.files.first?.archivedPath)
        let resolved = try XCTUnwrap(repository.resolvedFileURL(recopied.files[0]))
        XCTAssertEqual(try String(contentsOf: resolved.appendingPathComponent("content.txt"), encoding: .utf8), "archived contents")
        XCTAssertEqual(repository.resourceURL(for: "../../outside").lastPathComponent, ".invalid-resource")
    }

    func testArchiveFailureDoesNotSavePartialMetadata() async throws {
        let (repository, directory) = try fixture(); defer { try? FileManager.default.removeItem(at: directory) }
        let good = directory.appendingPathComponent("good.txt")
        try Data("Good".utf8).write(to: good)
        let draft = ClipDraft(kind: .file, title: "Files", records: [], files: [FileReference(originalPath: good.path, name: "good.txt"), FileReference(originalPath: directory.appendingPathComponent("missing").path, name: "missing")])
        let item = try await repository.upsert(draft)
        do { try await repository.archiveFiles(itemID: item.id); XCTFail("Expected failure") } catch {}
        let unchanged = try await repository.item(id: item.id)
        XCTAssertTrue(unchanged!.files.allSatisfy { $0.archivedPath == nil })
    }

    func testBackupRoundTripSettingsImagesAndRollbackSnapshot() async throws {
        let (repository, directory) = try fixture(); defer { try? FileManager.default.removeItem(at: directory) }
        let original = try await repository.upsert(.text("original data"))
        let board = try await repository.createBoard(name: "Saved", color: "#112233")
        try await repository.addToBoard(itemIDs: [original.id], boardID: board.id)
        var settings = MicaSettings(); settings.language = "zh-Hans"; settings.retentionDays = 90
        try await repository.saveSettings(settings)
        let backup = directory.appendingPathComponent("Export.micabackup")
        try await repository.exportBackup(to: backup)
        let later = try await repository.upsert(.text("after backup"))
        let rollback = try await repository.restoreBackup(from: backup)
        let restored = try await repository.search(SearchQuery())
        XCTAssertEqual(restored.map(\.id), [original.id])
        XCTAssertEqual(restored.first?.boardIDs, [board.id])
        let restoredSettings = try await repository.loadSettings()
        XCTAssertEqual(restoredSettings, settings)
        XCTAssertTrue(FileManager.default.fileExists(atPath: rollback.appendingPathComponent("manifest.json").path))
        _ = try await repository.restoreBackup(from: rollback)
        let rollbackItem = try await repository.item(id: later.id)
        XCTAssertNotNil(rollbackItem)
        let reopened = try MicaRepository(root: repository.root)
        let persisted = try await reopened.item(id: original.id)
        XCTAssertNotNil(persisted)
    }

    func testCorruptedAndSymlinkBackupsRejectedWithoutChangingLiveData() async throws {
        let (repository, directory) = try fixture(); defer { try? FileManager.default.removeItem(at: directory) }
        let original = try await repository.upsert(.text("keep me"))
        let backup = directory.appendingPathComponent("Bad.micabackup")
        try await repository.exportBackup(to: backup)
        try Data("bad settings".utf8).write(to: backup.appendingPathComponent("settings.json"))
        do { _ = try await repository.restoreBackup(from: backup); XCTFail("Corrupted backup accepted") } catch {}
        let retained = try await repository.item(id: original.id)
        XCTAssertNotNil(retained)
        try await repository.exportBackup(to: backup)
        try FileManager.default.createSymbolicLink(atPath: backup.appendingPathComponent("assets/link").path, withDestinationPath: "/etc/passwd")
        do { _ = try await repository.restoreBackup(from: backup); XCTFail("Symbolic link accepted") } catch {}
        let afterLink = try await repository.item(id: original.id)
        XCTAssertNotNil(afterLink)
    }

    func testBackupDoesNotCopyExternalFileReferences() async throws {
        let (repository, directory) = try fixture(); defer { try? FileManager.default.removeItem(at: directory) }
        let external = directory.appendingPathComponent("external-secret.txt")
        try Data("external content".utf8).write(to: external)
        let item = try await repository.upsert(ClipDraft(kind: .file, title: "External", records: [], files: [FileReference(originalPath: external.path, name: external.lastPathComponent)]))
        let backup = directory.appendingPathComponent("External.micabackup")
        try await repository.exportBackup(to: backup)
        let iterator = FileManager.default.enumerator(at: backup, includingPropertiesForKeys: nil)!
        let names = iterator.compactMap { ($0 as? URL)?.lastPathComponent }
        XCTAssertFalse(names.contains("external-secret.txt"))
        _ = try await repository.restoreBackup(from: backup)
        let restored = try await repository.item(id: item.id)
        XCTAssertNil(restored?.files.first?.archivedPath)
    }

    func testRelocateMissingFileAndTitleSearch() async throws {
        let (repository, directory) = try fixture(); defer { try? FileManager.default.removeItem(at: directory) }
        let ref = FileReference(originalPath: "/missing/old.txt", name: "old.txt")
        let item = try await repository.upsert(ClipDraft(kind: .file, title: "Old", records: [], files: [ref]))
        let replacement = directory.appendingPathComponent("replacement.txt")
        try Data("replacement".utf8).write(to: replacement)
        try await repository.relocateFile(itemID: item.id, fileID: ref.id, url: replacement)
        let hits = try await repository.search(SearchQuery(text: "replacement.txt"))
        XCTAssertEqual(hits.map(\.id), [item.id])
        XCTAssertEqual(repository.resolvedFileURL(hits[0].files[0])?.resolvingSymlinksInPath(), replacement.resolvingSymlinksInPath())
    }

    func testImageAndArchivedFileSurviveBackupWithOriginalDeleted() async throws {
        let (repository, directory) = try fixture(); defer { try? FileManager.default.removeItem(at: directory) }
        let sourceImage = directory.appendingPathComponent("original.png")
        try pngFixture().write(to: sourceImage)
        let pixels = try Data(contentsOf: sourceImage)
        let preview = try pngFixture(width: 300, height: 100)
        let record = ClipboardRecord(representations: [ClipboardRepresentation(type: "public.png", data: pixels)])
        let image = try await repository.upsert(ClipDraft(kind: .image, title: "Image", records: [record], imageData: preview))
        try FileManager.default.removeItem(at: sourceImage)
        XCTAssertFalse(FileManager.default.fileExists(atPath: sourceImage.path))
        let persistedRecords = try await MicaRepository(root: repository.root).records(for: image.id)
        XCTAssertEqual(persistedRecords, [record])
        try await repository.updateOCR(id: image.id, text: "识别结果", state: .complete)
        let external = directory.appendingPathComponent("report.txt")
        try Data("archived report".utf8).write(to: external)
        let file = try await repository.upsert(ClipDraft(kind: .file, title: "Report", records: [], files: [FileReference(originalPath: external.path, name: "report.txt")]))
        try await repository.archiveFiles(itemID: file.id)
        try FileManager.default.removeItem(at: external)
        let backup = directory.appendingPathComponent("Assets.micabackup")
        try await repository.exportBackup(to: backup)
        try await repository.clearHistory(includePinned: true)
        _ = try await repository.restoreBackup(from: backup)
        let restoredImage = try await repository.item(id: image.id)
        XCTAssertEqual(try Data(contentsOf: repository.resourceURL(for: restoredImage!.previewPath!)), preview)
        XCTAssertEqual(restoredImage?.ocrText, "识别结果")
        XCTAssertEqual(restoredImage?.ocrState, .complete)
        let records = try await repository.records(for: image.id)
        XCTAssertEqual(records, [record])
        let original = try XCTUnwrap(records.first?.representations.first?.data)
        let decoder = try XCTUnwrap(CGImageSourceCreateWithData(original as CFData, nil))
        let decoded = try XCTUnwrap(CGImageSourceCreateImageAtIndex(decoder, 0, nil))
        XCTAssertEqual(decoded.width, 1800)
        XCTAssertEqual(decoded.height, 600)
        XCTAssertNotEqual(original, preview, "Restoring must retain the full image rather than only its thumbnail")
        let restoredFile = try await repository.item(id: file.id)
        let resolved = try XCTUnwrap(repository.resolvedFileURL(restoredFile!.files[0]))
        XCTAssertEqual(try String(contentsOf: resolved, encoding: .utf8), "archived report")
    }

    func testManifestTraversalAndUnsafeResourceLinksRejected() async throws {
        let (repository, directory) = try fixture(); defer { try? FileManager.default.removeItem(at: directory) }
        let item = try await repository.upsert(.text("live data"))
        let backup = directory.appendingPathComponent("Traversal.micabackup")
        try await repository.exportBackup(to: backup)
        let manifestURL = backup.appendingPathComponent("manifest.json")
        var manifest = try JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as! [String: Any]
        var files = manifest["files"] as! [String: String]
        files["../outside.txt"] = "untrusted"; manifest["files"] = files
        try JSONSerialization.data(withJSONObject: manifest).write(to: manifestURL)
        do { _ = try await repository.restoreBackup(from: backup); XCTFail("Traversal manifest accepted") } catch {}
        let after = try await repository.item(id: item.id)
        XCTAssertNotNil(after)
        let outside = directory.appendingPathComponent("outside.txt")
        try Data("outside".utf8).write(to: outside)
        let link = repository.root.appendingPathComponent("assets/escape")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        XCTAssertEqual(repository.resourceURL(for: "assets/escape").lastPathComponent, ".invalid-resource")
    }

    func testBookmarkTracksFileRename() async throws {
        let (repository, directory) = try fixture(); defer { try? FileManager.default.removeItem(at: directory) }
        let original = directory.appendingPathComponent("before.txt")
        try Data("moved content".utf8).write(to: original)
        let bookmark = try original.bookmarkData(options: [.minimalBookmark], includingResourceValuesForKeys: nil, relativeTo: nil)
        let ref = FileReference(originalPath: original.path, name: "before.txt", bookmark: bookmark)
        let moved = directory.appendingPathComponent("after.txt")
        try FileManager.default.moveItem(at: original, to: moved)
        let resolved = try XCTUnwrap(repository.resolvedFileURL(ref))
        XCTAssertEqual(try String(contentsOf: resolved, encoding: .utf8), "moved content")
        XCTAssertEqual(resolved.lastPathComponent, "after.txt")
    }

    func testStorageTotalsStayAccurateAcrossIncrementalMutationsAndRestore() async throws {
        let (repository, directory) = try fixture(); defer { try? FileManager.default.removeItem(at: directory) }
        func assertTotal() async throws {
            let stats = try await repository.stats()
            func actualBytes() throws -> Int64 {
                var actual: Int64 = 0
                let iterator = FileManager.default.enumerator(at: repository.root, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey])!
                for case let url as URL in iterator {
                    let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                    if values.isRegularFile == true { actual += Int64(values.fileSize ?? 0) }
                }
                return actual
            }
            XCTAssertEqual(stats.byteCount, try actualBytes())
        }
        try await assertTotal()
        let text = try await repository.upsert(.text("a cached total"))
        try await assertTotal()
        let fileURL = directory.appendingPathComponent("asset.bin")
        try Data(repeating: 17, count: 12_345).write(to: fileURL)
        let file = try await repository.upsert(ClipDraft(kind: .file, title: "Asset", records: [], files: [FileReference(originalPath: fileURL.path, name: fileURL.lastPathComponent)]))
        try await repository.archiveFiles(itemID: file.id)
        try await assertTotal()
        let backup = directory.appendingPathComponent("Totals.micabackup")
        try await repository.exportBackup(to: backup)
        try await repository.delete(ids: [file.id, text.id])
        try await assertTotal()
        _ = try await repository.restoreBackup(from: backup)
        try await assertTotal()
    }

    func testCancelledQueuedWritesCannotChangeLibraryOrSettings() async throws {
        let (repository, directory) = try fixture(); defer { try? FileManager.default.removeItem(at: directory) }
        let item = try await repository.upsert(.text("keep this"))
        let originalSettings = MicaSettings()
        try await repository.saveSettings(originalSettings)
        let gate = RepositoryTestGate()
        let write = Task { await gate.wait(); return try await repository.upsert(.text("cancelled write")) }
        var settings = originalSettings; settings.retentionDays = 7
        let value = settings
        let settingWrite = Task { await gate.wait(); try await repository.saveSettings(value) }
        let ocrWrite = Task { await gate.wait(); try await repository.updateOCR(id: item.id, text: "stale OCR", state: .complete) }
        write.cancel(); settingWrite.cancel(); ocrWrite.cancel()
        await gate.open()
        do { _ = try await write.value; XCTFail("Cancelled capture was stored") } catch is CancellationError {} catch { throw error }
        do { try await settingWrite.value; XCTFail("Cancelled settings were stored") } catch is CancellationError {} catch { throw error }
        do { try await ocrWrite.value; XCTFail("Cancelled OCR was stored") } catch is CancellationError {} catch { throw error }
        let items = try await repository.search(SearchQuery())
        let persistedSettings = try await repository.loadSettings()
        XCTAssertEqual(items.map(\.id), [item.id]); XCTAssertEqual(items.first?.ocrText, "")
        XCTAssertEqual(persistedSettings, originalSettings)
    }

    func testArchiveDoesNotOverwriteConcurrentRename() async throws {
        let (repository, directory) = try fixture(); defer { try? FileManager.default.removeItem(at: directory) }
        let folder = directory.appendingPathComponent("many-files")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for index in 0..<300 { try Data(repeating: 1, count: 128).write(to: folder.appendingPathComponent("file-\(index)")) }
        let item = try await repository.upsert(ClipDraft(kind: .file, title: "Before", records: [], files: [FileReference(originalPath: folder.path, name: folder.lastPathComponent)]))
        let archive = Task { try await repository.archiveFiles(itemID: item.id) }
        for _ in 0..<200 {
            if (try? FileManager.default.contentsOfDirectory(atPath: directory.path).contains(where: { $0.hasPrefix(".mica-archive-") })) == true { break }
            try await Task.sleep(for: .milliseconds(1))
        }
        try await repository.updateTitle(id: item.id, title: "Renamed during archive")
        _ = try await repository.upsert(.text("search stays available"))
        try await archive.value
        let stored = try await repository.item(id: item.id)
        XCTAssertEqual(stored?.title, "Renamed during archive")
        XCTAssertNotNil(stored?.files.first?.archivedPath)
    }

    func testRestorePreventsInFlightArchiveFromWritingIntoRestoredLibrary() async throws {
        let (repository, directory) = try fixture(); defer { try? FileManager.default.removeItem(at: directory) }
        let folder = directory.appendingPathComponent("restore-race-files")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for index in 0..<300 { try Data(repeating: 1, count: 128).write(to: folder.appendingPathComponent("file-\(index)")) }
        let item = try await repository.upsert(ClipDraft(kind: .file, title: "Before backup", records: [], files: [FileReference(originalPath: folder.path, name: folder.lastPathComponent)]))
        let backup = directory.appendingPathComponent("BeforeArchive.micabackup")
        try await repository.exportBackup(to: backup)
        let archive = Task { try await repository.archiveFiles(itemID: item.id) }
        for _ in 0..<200 {
            if (try? FileManager.default.contentsOfDirectory(atPath: directory.path).contains(where: { $0.hasPrefix(".mica-archive-") })) == true { break }
            try await Task.sleep(for: .milliseconds(1))
        }
        _ = try await repository.restoreBackup(from: backup)
        do { try await archive.value } catch RepositoryError.invalidData { /* the old archive is deliberately invalidated */ }
        let restored = try await repository.item(id: item.id)
        XCTAssertNil(restored?.files.first?.archivedPath)
        XCTAssertFalse(FileManager.default.fileExists(atPath: repository.root.appendingPathComponent("assets/\(item.id.uuidString)/files").path))
    }

    func testFiftyThousandSearchPerformance() async throws {
        let (repository, directory) = try fixture(); defer { try? FileManager.default.removeItem(at: directory) }
        // Bulk fixture inserts avoid conflating filesystem ingestion with search latency.
        var connection: OpaquePointer?
        XCTAssertEqual(sqlite3_open(repository.root.appendingPathComponent("mica.sqlite").path, &connection), SQLITE_OK)
        defer { sqlite3_close(connection) }
        func sql(_ text: String) throws {
            guard sqlite3_exec(connection, text, nil, nil, nil) == SQLITE_OK else { throw RepositoryError.database(String(cString: sqlite3_errmsg(connection))) }
        }
        try sql("BEGIN IMMEDIATE")
        var clips: OpaquePointer?; var fts: OpaquePointer?
        XCTAssertEqual(sqlite3_prepare_v2(connection, "INSERT INTO clips(id,fingerprint,kind,source,copied,metadata,search_text) VALUES (?,?,'text','benchmark',?,?,?)", -1, &clips, nil), SQLITE_OK)
        XCTAssertEqual(sqlite3_prepare_v2(connection, "INSERT INTO clips_fts(id,body) VALUES (?,?)", -1, &fts, nil), SQLITE_OK)
        defer { sqlite3_finalize(clips); sqlite3_finalize(fts) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        let encoder = JSONEncoder()
        for index in 0..<50_000 {
            let text = index.isMultiple(of: 100) ? "benchmark needle 中文记录 \(index)" : "ordinary clipboard entry \(index)"
            let id = UUID()
            let item = ClipItem(id: id, kind: .text, title: text, text: text, fingerprint: "fixture-\(index)")
            let metadata = try encoder.encode(item)
            sqlite3_bind_text(clips, 1, id.uuidString, -1, transient)
            sqlite3_bind_text(clips, 2, item.fingerprint, -1, transient)
            sqlite3_bind_double(clips, 3, Double(index))
            _ = metadata.withUnsafeBytes { sqlite3_bind_blob(clips, 4, $0.baseAddress, Int32(metadata.count), transient) }
            sqlite3_bind_text(clips, 5, text, -1, transient)
            XCTAssertEqual(sqlite3_step(clips), SQLITE_DONE); sqlite3_reset(clips); sqlite3_clear_bindings(clips)
            sqlite3_bind_text(fts, 1, id.uuidString, -1, transient)
            sqlite3_bind_text(fts, 2, text, -1, transient)
            XCTAssertEqual(sqlite3_step(fts), SQLITE_DONE); sqlite3_reset(fts); sqlite3_clear_bindings(fts)
        }
        try sql("COMMIT")
        _ = try await repository.search(SearchQuery(text: "benchmark needle"))
        var timings: [Double] = []
        for index in 0..<20 {
            let start = ContinuousClock.now
            let hits = try await repository.search(SearchQuery(text: index.isMultiple(of: 2) ? "benchmark needle" : "中文"))
            XCTAssertEqual(hits.count, 200)
            let elapsed = start.duration(to: .now)
            let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
            timings.append(seconds * 1000)
        }
        timings.sort()
        let p95 = timings[18]
        print("Mica search 50,000 items P95: \(String(format: "%.2f", p95)) ms")
        XCTAssertLessThan(p95, 250)
    }
}

private actor RepositoryTestGate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { waiters.append($0) }
    }
    func open() { isOpen = true; for waiter in waiters { waiter.resume() }; waiters.removeAll() }
}
