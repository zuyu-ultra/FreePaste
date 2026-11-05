import XCTest
import AppKit
@testable import Mica
import MicaCore

final class AppModelTests: XCTestCase, @unchecked Sendable {
    @MainActor func testSuccessfulCopyPromotesHistoryAndMissingCopyDoesNot() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("mica-recency-model-\(UUID())")
        let board = NSPasteboard(name: .init("mica-recency-\(UUID())"))
        defer { try? FileManager.default.removeItem(at: root); board.releaseGlobally() }
        let model = try AppModel(root: root, demoMode: true, pasteboard: board)
        let old = try await model.repository.upsert(.text("Earlier clip"))
        let new = try await model.repository.upsert(.text("Recent clip"))
        model.items = try await model.repository.search(.init())
        XCTAssertEqual(model.items.first?.id, new.id)
        let result = await model.copyItem(id: old.id)
        XCTAssertEqual(result, .copiedOnly)
        XCTAssertEqual(model.items.first?.id, old.id)
        XCTAssertEqual(board.string(forType: .string), "Earlier clip")
        let failure = await model.copyItem(id: UUID())
        guard case .failed = failure else { return XCTFail("Missing clip must fail") }
        let order = try await model.repository.search(.init())
        XCTAssertEqual(order.map(\.id), [old.id, new.id])
        XCTAssertEqual(order.first?.copiedAt, old.copiedAt)
    }

    @MainActor func testMaintenanceRemovesExpiredCardsAndUpdatesVisibleCount() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("vestigio-retention-model-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let model = try AppModel(root: root, demoMode: true)
        let now = Date()
        var oldDraft = ClipDraft.text("Expired history")
        oldDraft.copiedAt = now.addingTimeInterval(-40 * 86400)
        let old = try await model.repository.upsert(oldDraft)
        var pinnedDraft = ClipDraft.text("Keep this favorite")
        pinnedDraft.copiedAt = oldDraft.copiedAt
        let pinned = try await model.repository.upsert(pinnedDraft)
        let favorite = try await model.repository.createBoard(name: "Keep", color: "#FC6B2D")
        try await model.repository.addToBoard(itemIDs: [pinned.id], boardID: favorite.id)
        let recent = try await model.repository.upsert(.text("Recent history"))
        model.items = try await model.repository.search(.init())
        model.selectedIDs = [old.id]
        model.settings.retentionDays = 7
        let removed = try await model.runRetentionMaintenance(now: now)
        XCTAssertEqual(removed, 1)
        XCTAssertEqual(Set(model.items.map(\.id)), [pinned.id, recent.id])
        XCTAssertEqual(model.totalCount, 2)
        XCTAssertTrue(model.selectedIDs.isEmpty)
        XCTAssertGreaterThan(model.storageBytes, 0)
        let second = try await model.runRetentionMaintenance(now: now)
        XCTAssertEqual(second, 0)
    }

    @MainActor func testManualCleanupRefreshesHistoryAndKeepsCollections() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("vestigio-cleanup-model-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let model = try AppModel(root: root, demoMode: true)
        let favorite = try await model.repository.createBoard(name: "Keep", color: "#FC6B2D")
        let pinned = try await model.repository.upsert(.text("Pinned"))
        try await model.repository.addToBoard(itemIDs: [pinned.id], boardID: favorite.id)
        _ = try await model.repository.upsert(.text("Disposable history"))
        model.items = try await model.repository.search(.init())
        let result = try await model.cleanHistory(scope: .allUnpinned)
        XCTAssertEqual(result.removedCount, 1)
        XCTAssertEqual(model.items.map(\.id), [pinned.id])
        XCTAssertEqual(model.totalCount, 1)
        model.setStorageVisible(false)
    }

    @MainActor func testRangeSelectionAndQueueOrderFollowVisibleItems() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("mica-model-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let model = try AppModel(root: root, demoMode: true)
        let clips = (0..<5).map { ClipItem(kind: .text, title: "Clip \($0)") }
        model.items = clips
        model.select(clips[1]); model.select(clips[4], range: true)
        XCTAssertEqual(model.selectedIDs, Set(clips[1...4].map(\.id)))
        model.select(clips[3], extend: true)
        XCTAssertEqual(model.selectedIDs.count, 3)
        model.beginQueue()
        XCTAssertEqual(model.queue.items, [clips[1].id, clips[2].id, clips[4].id])
        model.queueSkip(); model.queueReverse()
        XCTAssertEqual(model.queue.current, clips[4].id)
        model.endQueue(); XCTAssertEqual(model.queue.remaining, 0)
    }
}
