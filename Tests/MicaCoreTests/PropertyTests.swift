import XCTest
import Foundation
import CSQLite
@testable import MicaCore

/// Deterministic seeded SplitMix64 PRNG so every property test failure is 100% reproducible.
private struct SeededRNG {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
    mutating func int(_ bound: Int) -> Int { Int(next() % UInt64(max(1, bound))) }
    mutating func bool() -> Bool { (next() & 1) == 1 }
    mutating func pick<T>(_ a: [T]) -> T { a[int(a.count)] }
    mutating func shuffle<T>(_ a: [T]) -> [T] {
        var out = a
        if out.count > 1 { for i in stride(from: out.count - 1, through: 1, by: -1) { out.swapAt(i, int(i + 1)) } }
        return out
    }
    mutating func text(maxLen: Int = 40) -> String {
        let pool = Array("abcXYZ019 _-./:\"*'()克莱因蓝剪贴板历史测试🔥👨‍👩‍👧‍👦é")
        let n = 1 + int(maxLen)
        return String((0..<n).map { _ in pool[int(pool.count)] })
    }
}

final class PropertyTests: XCTestCase {
    private func tempRoot(_ tag: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("mica-prop-\(tag)-\(UUID().uuidString)")
    }

    // MARK: - 1. Canonical v3 Fingerprint Equivalence & Distinctness
    func testProperty_CanonicalFingerprintEquivalenceAndDistinctness() {
        var rng = SeededRNG(state: 0xC0FFEE01)
        let utf8Aliases = ["public.utf8-plain-text", "NSStringPboardType", "public.plain-text", "public.text", "com.apple.traditional-mac-plain-text", "com.trolltech.anymime.text--plain"]
        let noiseTypes = ["org.nspasteboard.source", "org.chromium.source-url", "org.chromium.internal.source-rfh-token"]

        for trial in 0..<120 {
            let body = rng.text(maxLen: 48)
            let base = ClipDraft.text(body)
            let baseFP = MicaRepository.fingerprint(base)
            XCTAssertTrue(baseFP.hasPrefix("v3:"), "trial \(trial)")

            var reps: [ClipboardRepresentation] = [
                .init(type: "public.utf8-plain-text", data: Data(body.utf8)),
                .init(type: rng.pick(utf8Aliases), data: Data(body.utf8)),
                .init(type: "public.utf16-plain-text", data: body.data(using: .utf16LittleEndian)!),
                .init(type: "public.utf16-external-plain-text", data: Data([0xFF, 0xFE]) + body.data(using: .utf16LittleEndian)!),
                .init(type: rng.pick(noiseTypes), data: Data("src-\(trial)".utf8)),
                .init(type: "com.trolltech.anymime.WeChat_RichEdit_Format", data: Data()),
                .init(type: "com.trolltech.anymime.x-application-mimetype-xwechat", data: Data(String(format: "%010d", 1_700_000_000 + trial).utf8))
            ]
            if rng.bool() { reps.append(reps[0]) }
            let noisy = ClipDraft(kind: .text, title: "other", text: body, records: [.init(representations: rng.shuffle(reps))])
            XCTAssertEqual(MicaRepository.fingerprint(noisy), baseFP, "Canonical equivalence broken at trial \(trial)")

            let rich = ClipDraft(kind: .richText, title: base.title, text: body, records: [.init(representations: base.records[0].representations + [.init(type: "public.html", data: Data("<b>\(body)</b>".utf8))])])
            XCTAssertNotEqual(MicaRepository.fingerprint(rich), baseFP, "Rich formatting must stay distinct at trial \(trial)")

            let privateRep = ClipDraft(kind: .text, title: base.title, text: body, records: [.init(representations: base.records[0].representations + [.init(type: "com.custom.private", data: Data([1, 2, 3]))])])
            XCTAssertNotEqual(MicaRepository.fingerprint(privateRep), baseFP, "Private content must stay distinct at trial \(trial)")

            let body2 = body + "!"
            let recA = ClipboardRecord(representations: [.init(type: "public.utf8-plain-text", data: Data(body.utf8))])
            let recB = ClipboardRecord(representations: [.init(type: "public.utf8-plain-text", data: Data(body2.utf8))])
            XCTAssertNotEqual(
                MicaRepository.fingerprint(.init(kind: .text, title: "ab", text: body, records: [recA, recB])),
                MicaRepository.fingerprint(.init(kind: .text, title: "ba", text: body, records: [recB, recA])),
                "Multi-record order must be preserved at trial \(trial)"
            )
        }
    }

    // MARK: - 2. Minute-Precision Retention & Exact Date/Minute Cleanup Invariant
    func testProperty_MinuteRetentionAndCustomCutoffExactIff() async throws {
        var rng = SeededRNG(state: 0xC0FFEE02)
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        for trial in 0..<25 {
            let root = tempRoot("ret-\(trial)")
            defer { try? FileManager.default.removeItem(at: root) }
            let repo = try MicaRepository(root: root)
            let board = try await repo.createBoard(name: "Keep", color: "#1426E8")
            let retentionMinutes = rng.pick([1, 2, 5, 15, 45, 60, 180, 1440, 4320])
            let interval = Double(retentionMinutes) * 60

            struct ModelClip { let id: UUID; let activity: Date; let pinned: Bool }
            var oracle: [ModelClip] = []
            for i in 0..<18 {
                let offsetSec: Double = i == 0 ? -interval // exact boundary: MUST survive!
                    : i == 1 ? -(interval + 0.5)           // 0.5s past cutoff: MUST expire if unpinned
                    : -Double(rng.int(retentionMinutes * 120))
                let copiedAt = now.addingTimeInterval(offsetSec)
                var draft = ClipDraft.text("clip-\(trial)-\(i)-\(rng.int(99999))")
                draft.copiedAt = copiedAt
                let item = try await repo.upsert(draft)
                var activity = copiedAt
                if rng.bool() {
                    let usedAt = now.addingTimeInterval(-Double(rng.int(retentionMinutes * 120)))
                    try await repo.recordUse(id: item.id, at: usedAt)
                    activity = max(copiedAt, usedAt)
                }
                let pinned = rng.int(3) == 0
                if pinned { try await repo.addToBoard(itemIDs: [item.id], boardID: board.id) }
                oracle.append(.init(id: item.id, activity: activity, pinned: pinned))
            }

            let cutoff = now.addingTimeInterval(-interval)
            let expectedExpired = Set(oracle.filter { !$0.pinned && $0.activity < cutoff }.map(\.id))
            let expectedKept = Set(oracle.map(\.id)).subtracting(expectedExpired)

            // Forever (0) must remove nothing
            let foreverRemoved = try await repo.prune(retentionInterval: 0, now: now)
            XCTAssertEqual(foreverRemoved, 0)

            // Pre-count must match exact expired unpinned count
            let preCount = try await repo.countUnpinned(olderThan: cutoff)
            XCTAssertEqual(preCount, expectedExpired.count, "trial \(trial)")

            let removed = try await repo.prune(retentionInterval: interval, now: now)
            XCTAssertEqual(removed, expectedExpired.count, "trial \(trial)")
            let remaining = Set((try await repo.search(.init(limit: 100))).map(\.id))
            XCTAssertEqual(remaining, expectedKept, "Strict boundary & pin immunity failed at trial \(trial)")

            // Idempotence at same timestamp
            let second = try await repo.prune(retentionInterval: interval, now: now)
            XCTAssertEqual(second, 0)

            // Next expiration date equals min surviving unpinned activity + interval
            let minSurviving = oracle.filter { !$0.pinned && expectedKept.contains($0.id) }.map(\.activity).min()
            let nextExp = try await repo.nextExpirationDate(retentionInterval: interval)
            if let minSurviving {
                XCTAssertEqual(try XCTUnwrap(nextExp).timeIntervalSince1970, minSurviving.timeIntervalSince1970 + interval, accuracy: 1e-4)
            } else {
                XCTAssertNil(nextExp)
            }

            // Custom manual date/minute cleanup removes older unpinned and keeps pinned
            let customCutoff = now.addingTimeInterval(-Double(rng.int(max(1, retentionMinutes * 30))))
            let manualExpected = oracle.filter { !$0.pinned && expectedKept.contains($0.id) && $0.activity < customCutoff }.count
            let cleanup = try await repo.cleanupHistory(scope: .olderThan(customCutoff), retentionInterval: interval, now: now)
            XCTAssertEqual(cleanup.removedCount, manualExpected)
            let afterManual = try await repo.search(.init(limit: 100))
            for pinnedClip in oracle where pinnedClip.pinned {
                XCTAssertTrue(afterManual.contains(where: { $0.id == pinnedClip.id }), "Pinned clip lost at trial \(trial)")
            }
        }
    }

    // MARK: - 3. Differential Property Test: HotIndex Search ≡ Brute-Force Oracle (including raw SQLite writes!)
    func testProperty_DifferentialSearchHotIndexMatchesOracle() async throws {
        var rng = SeededRNG(state: 0xC0FFEE03)
        let root = tempRoot("diff-search")
        defer { try? FileManager.default.removeItem(at: root) }
        let repo = try MicaRepository(root: root)
        let b1 = try await repo.createBoard(name: "Design", color: "#1426E8")
        let b2 = try await repo.createBoard(name: "Code", color: "#0F8A6E")
        let sources = [("com.apple.Safari", "Safari"), ("com.apple.Notes", "Notes"), ("com.figma.Desktop", "Figma")]
        let baseTime = Date(timeIntervalSince1970: 1_750_000_000)

        var oracle: [UUID: ClipItem] = [:]
        for i in 0..<80 {
            let src = rng.pick(sources)
            let txt = "Item \(i) " + rng.text(maxLen: 30) + (i % 7 == 0 ? " 克莱因蓝 Klein*Blue \"quoted\"" : "")
            var d = ClipDraft.text(txt, title: i % 5 == 0 ? "CustomTitle-\(i)" : String(txt.prefix(40)))
            d.kind = rng.pick([.text, .link, .color, .richText])
            d.sourceBundleID = src.0; d.sourceName = src.1
            d.copiedAt = baseTime.addingTimeInterval(Double(i * 37))
            let item = try await repo.upsert(d)
            oracle[item.id] = item
            if rng.int(4) == 0 {
                let u = baseTime.addingTimeInterval(Double(rng.int(5000)))
                try await repo.recordUse(id: item.id, at: u)
                let prevUsed = oracle[item.id]?.lastUsedAt
                oracle[item.id]?.lastUsedAt = max(prevUsed ?? u, u)
            }
            if rng.int(5) == 0 {
                let b = rng.bool() ? b1.id : b2.id
                try await repo.addToBoard(itemIDs: [item.id], boardID: b)
                oracle[item.id]?.boardIDs.append(b)
            }
        }
        // Mutate some titles, OCR, and delete some items
        let allIDs = Array(oracle.keys)
        for id in allIDs.prefix(8) {
            try await repo.updateTitle(id: id, title: "Renamed 特别标题 \(id.uuidString.prefix(4))")
            oracle[id]?.title = "Renamed 特别标题 \(id.uuidString.prefix(4))"
            try await repo.updateOCR(id: id, text: "OCR_TOKEN_\(id.uuidString.prefix(4))", state: .complete)
            oracle[id]?.ocrText = "OCR_TOKEN_\(id.uuidString.prefix(4))"
            oracle[id]?.ocrState = .complete
        }
        let toDelete = Array(allIDs.suffix(6))
        try await repo.delete(ids: toDelete)
        toDelete.forEach { oracle.removeValue(forKey: $0) }

        // Prime HotIndex, then mutate SQLite directly via external connection to test PRAGMA data_version auto-invalidation!
        _ = try await repo.search(.init(text: "Klein"))
        let extItem = ClipItem(kind: .text, title: "ExternalSQLiteRow", text: "external_direct_write_marker 外部写入", sourceBundleID: "com.apple.Safari", sourceName: "Safari", createdAt: baseTime.addingTimeInterval(9999), copiedAt: baseTime.addingTimeInterval(9999), fingerprint: "v3:ext-\(UUID().uuidString)")
        var rawDB: OpaquePointer?
        XCTAssertEqual(sqlite3_open(root.appendingPathComponent("mica.sqlite").path, &rawDB), SQLITE_OK)
        defer { sqlite3_close(rawDB) }
        var stmt: OpaquePointer?
        let meta = try JSONEncoder().encode(extItem)
        let searchTxt = [extItem.title, extItem.text, "", extItem.sourceName, extItem.sourceBundleID, ""].joined(separator: "\n")
        XCTAssertEqual(sqlite3_prepare_v2(rawDB, "INSERT INTO clips(id,fingerprint,kind,source,copied,metadata,search_text) VALUES (?,?,?,?,?,?,?)", -1, &stmt, nil), SQLITE_OK)
        let tr = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(stmt, 1, extItem.id.uuidString, -1, tr)
        sqlite3_bind_text(stmt, 2, extItem.fingerprint, -1, tr)
        sqlite3_bind_text(stmt, 3, extItem.kind.rawValue, -1, tr)
        sqlite3_bind_text(stmt, 4, extItem.sourceBundleID, -1, tr)
        sqlite3_bind_double(stmt, 5, extItem.copiedAt.timeIntervalSince1970)
        meta.withUnsafeBytes { _ = sqlite3_bind_blob(stmt, 6, $0.baseAddress, Int32($0.count), tr) }
        sqlite3_bind_text(stmt, 7, searchTxt, -1, tr)
        XCTAssertEqual(sqlite3_step(stmt), SQLITE_DONE)
        sqlite3_finalize(stmt)
        oracle[extItem.id] = extItem

        var pyCache: [String: PinyinCoder.Encoded] = [:]
        func referenceSearch(_ q: SearchQuery) -> [UUID] {
            let parsed = ParsedSearchQuery.parse(q.text)
            if parsed.kindConflict { return [] }
            if let qk = q.kind, let pk = parsed.kind, qk != pk { return [] }
            let effKind = q.kind ?? parsed.kind, effFav = q.favoritesOnly || parsed.favoritesOnly
            let filtered = oracle.values.filter { item in
                if let k = effKind, item.kind != k { return false }
                if let s = q.sourceBundleID, item.sourceBundleID != s { return false }
                if let f = q.fromDate, item.copiedAt.timeIntervalSince1970 < f.timeIntervalSince1970 { return false }
                if let t = q.toDate, item.copiedAt.timeIntervalSince1970 > t.timeIntervalSince1970 { return false }
                if let b = q.boardID, !item.boardIDs.contains(b) { return false }
                if effFav && item.boardIDs.isEmpty { return false }
                let srcHay = (item.sourceName + "\n" + item.sourceBundleID).lowercased()
                let srcPy = PinyinCoder.encode(item.sourceName, cache: &pyCache)
                for a in parsed.appTerms {
                    let al = a.lowercased()
                    if !srcHay.contains(al) && !PinyinCoder.matches(srcPy, needle: Array(al.utf8)) { return false }
                }
                if !parsed.terms.isEmpty {
                    let full = [item.title, item.text, item.ocrText, item.sourceName, item.sourceBundleID, item.files.map(\.name).joined(separator: " ")].joined(separator: "\n")
                    let hay = full.lowercased(), py = PinyinCoder.encode(full, cache: &pyCache)
                    for term in parsed.terms {
                        let tl = term.lowercased()
                        if !hay.contains(tl) && !PinyinCoder.matches(py, needle: Array(tl.utf8)) { return false }
                    }
                }
                return true
            }.sorted {
                let a = $0.latestActivityDate.timeIntervalSince1970, b = $1.latestActivityDate.timeIntervalSince1970
                return a != b ? a > b : $0.id.uuidString < $1.id.uuidString
            }
            let off = max(0, q.offset), lim = max(1, q.limit)
            return off >= filtered.count ? [] : filtered[off..<min(filtered.count, off + lim)].map(\.id)
        }

        let probeTerms = ["", "a", "蓝", "克莱", "克莱因蓝", "kly", "kelai", "klyl", "克莱 blue", "blue 克莱", "link: 克莱", "app:safari 外部", "pin: kly", "klein*blue", "\"quoted\"", "OCR_TOKEN", "external_direct_write_marker", "外部", "特别", "Safari", "CustomTitle", "   ", "'OR 1=1--", "nonexistent_xyz_999"]
        for trial in 0..<120 {
            let q = SearchQuery(
                text: rng.pick(probeTerms),
                kind: rng.int(4) == 0 ? rng.pick([.text, .link, .color, .richText]) : nil,
                sourceBundleID: rng.int(4) == 0 ? rng.pick(sources).0 : nil,
                boardID: nil,
                fromDate: rng.int(5) == 0 ? baseTime.addingTimeInterval(Double(rng.int(2500))) : nil,
                toDate: rng.int(5) == 0 ? baseTime.addingTimeInterval(Double(1500 + rng.int(9000))) : nil,
                favoritesOnly: rng.int(5) == 0,
                limit: 1 + rng.int(30),
                offset: rng.int(10)
            )
            let actual = try await repo.search(q).map(\.id)
            let expected = referenceSearch(q)
            XCTAssertEqual(actual, expected, "Differential mismatch on trial \(trial) query=\(q)")
        }
    }

    // MARK: - 4. recordUse Monotonicity & Copy Metadata Immutability
    func testProperty_RecordUseMonotonicityAndCopyMetadataImmutability() async throws {
        var rng = SeededRNG(state: 0xC0FFEE04)
        let root = tempRoot("recuse")
        defer { try? FileManager.default.removeItem(at: root) }
        let repo = try MicaRepository(root: root)
        let origDate = Date(timeIntervalSince1970: 1_700_000_000)
        var d = ClipDraft.text("Immutable metadata clip")
        d.copiedAt = origDate; d.sourceBundleID = "com.apple.Notes"; d.sourceName = "Notes"
        let item = try await repo.upsert(d)

        var maxUsed: Date?
        for _ in 0..<40 {
            let t = origDate.addingTimeInterval(Double(rng.int(100_000) - 50_000))
            try await repo.recordUse(id: item.id, at: t)
            maxUsed = maxUsed.map { max($0, t) } ?? t
            let fetched = try await repo.item(id: item.id)
            let cur = try XCTUnwrap(fetched)
            XCTAssertEqual(cur.copiedAt.timeIntervalSince1970, origDate.timeIntervalSince1970, accuracy: 1e-6)
            XCTAssertEqual(cur.sourceBundleID, "com.apple.Notes")
            XCTAssertEqual(cur.sourceName, "Notes")
            XCTAssertEqual(try XCTUnwrap(cur.lastUsedAt).timeIntervalSince1970, maxUsed!.timeIntervalSince1970, accuracy: 1e-6)
        }
    }

    // MARK: - 5. Path Confinement & Anti-Traversal Invariant
    func testProperty_SafePathConfinementAndTraversalRejection() throws {
        var rng = SeededRNG(state: 0xC0FFEE05)
        let root = tempRoot("paths")
        defer { try? FileManager.default.removeItem(at: root) }
        let repo = try MicaRepository(root: root)
        let rootPrefix = repo.root.resolvingSymlinksInPath().path + "/"
        let evil = ["", "/", "/etc/passwd", "../secret", "assets/../secret", "assets/./a", "assets//a", "assets\\evil", "a\0b", ".", "..", "assets/ok/../../outside"]
        for p in evil {
            XCTAssertFalse(MicaRepository.isSafePath(p), "Must reject evil path: \(p)")
            XCTAssertEqual(repo.resourceURL(for: p).lastPathComponent, ".invalid-resource")
        }
        let tokens = ["a", "b", "..", ".", "", "x\\y", "z\0w", "assets", "file.png", "中文"]
        for _ in 0..<300 {
            let segs = (0..<(1 + rng.int(5))).map { _ in rng.pick(tokens) }
            let path = (rng.bool() ? "/" : "") + segs.joined(separator: "/")
            let resolved = repo.resourceURL(for: path).resolvingSymlinksInPath().path
            XCTAssertTrue(resolved.hasPrefix(rootPrefix), "Escaped root for path: \(path)")
            let expectedSafe = !path.isEmpty && !path.hasPrefix("/") && !path.contains("\\") && !path.contains("\0") && !segs.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." })
            XCTAssertEqual(MicaRepository.isSafePath(path), expectedSafe)
        }
    }

    // MARK: - 6. PasteQueue State Machine Invariants (incl. CE#1 duplicate deduplication)
    func testProperty_PasteQueueStateMachineInvariants() {
        var rng = SeededRNG(state: 0xC0FFEE06)
        let pool = (0..<12).map { _ in UUID() }
        var q = PasteQueue()

        for step in 0..<500 {
            let op = rng.int(7)
            let beforeConsumed = Array(q.items.prefix(q.position))
            switch op {
            case 0:
                // Deliberately pass duplicate UUIDs to verify CE#1 fix
                let ids = (0..<rng.int(10)).map { _ in rng.pick(pool) }
                q.begin(ids)
                XCTAssertEqual(q.position, 0)
            case 1: q.advance()
            case 2: q.previous()
            case 3:
                q.reverseRemaining()
                XCTAssertEqual(Array(q.items.prefix(q.position)), beforeConsumed, "step \(step)")
            case 4:
                q.remove(rng.pick(pool))
            case 5:
                let f = rng.int(max(1, q.items.count + 2)) - 1
                let t = rng.int(max(1, q.items.count + 2)) - 1
                q.move(from: f, to: t)
                XCTAssertEqual(Array(q.items.prefix(q.position)), beforeConsumed, "step \(step)")
            default: q.end()
            }
            // Universal state invariants
            XCTAssertGreaterThanOrEqual(q.position, 0, "step \(step)")
            XCTAssertLessThanOrEqual(q.position, q.items.count, "step \(step)")
            XCTAssertEqual(Set(q.items).count, q.items.count, "Duplicate UUID leaked into PasteQueue at step \(step)")
            XCTAssertEqual(q.remaining, q.items.count - q.position, "step \(step)")
            XCTAssertEqual(q.current, q.position < q.items.count ? q.items[q.position] : nil, "step \(step)")
        }
    }

    // MARK: - 7. Settings Minute-Retention Round-Trip & Legacy Compatibility
    func testProperty_SettingsMinuteRetentionRoundTripAndLegacyCompat() throws {
        var rng = SeededRNG(state: 0xC0FFEE07)
        for trial in 0..<100 {
            var s = MicaSettings()
            let mins = rng.pick([0, 1, 2, 5, 13, 15, 45, 60, 90, 1440, 2880, 7 * 1440, 30 * 1440, 10081])
            s.setRetention(minutes: mins)
            XCTAssertEqual(s.effectiveRetentionMinutes, mins, "trial \(trial)")
            XCTAssertEqual(s.retentionInterval, Double(mins) * 60, accuracy: 1e-6)
            if mins == 0 { XCTAssertEqual(s.retentionDays, 0); XCTAssertNil(s.retentionMinutes) }
            else if mins.isMultiple(of: 1440) { XCTAssertEqual(s.retentionDays, mins / 1440); XCTAssertNil(s.retentionMinutes) }
            else { XCTAssertEqual(s.retentionMinutes, mins) }

            let encoded = try JSONEncoder().encode(s)
            let decoded = try JSONDecoder().decode(MicaSettings.self, from: encoded)
            XCTAssertEqual(decoded, s, "Round-trip failed at trial \(trial)")
            XCTAssertEqual(decoded.effectiveRetentionMinutes, mins)

            // Legacy JSON without retentionMinutes falls back to retentionDays * 1440
            let days = rng.pick([0, 7, 30, 90])
            let legacy = try JSONDecoder().decode(MicaSettings.self, from: Data("{\"retentionDays\":\(days)}".utf8))
            XCTAssertNil(legacy.retentionMinutes)
            XCTAssertEqual(legacy.effectiveRetentionMinutes, days * 1440)
        }
    }

    // MARK: - 8. Legacy Consolidation Custom Title Preservation & Safe File Moves (CE#2 + CE#8)
    func testProperty_MergeDuplicatePreservesCustomTitleAndRejectsUnsafeFileNames() async throws {
        let root = tempRoot("merge-ce")
        defer { try? FileManager.default.removeItem(at: root) }
        let repo = try MicaRepository(root: root)
        let board = try await repo.createBoard(name: "Pinned", color: "#1426E8")

        // CE#2: Keeper has a custom title; duplicate is pinned with an auto-generated 90-char title (>80 chars).
        // Original bug falsely treated dup's 90-char title as custom and clobbered keeper's custom title!
        let longBody = String(repeating: "A", count: 120)
        var d1 = ClipDraft.text(longBody, title: "My Hand-Crafted Title")
        d1.copiedAt = Date(timeIntervalSince1970: 1000)
        let keeper = try await repo.upsert(d1)

        // Insert a legacy non-v3 duplicate directly via SQLite with 90-char auto-title and pinned board
        let dupID = UUID()
        let dupDir = root.appendingPathComponent("assets/\(dupID.uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dupDir, withIntermediateDirectories: true)
        try JSONEncoder().encode(d1.records).write(to: dupDir.appendingPathComponent("records.json"))
        let dupItem = ClipItem(id: dupID, kind: .text, title: String(longBody.prefix(100)), text: longBody, createdAt: Date(timeIntervalSince1970: 500), copiedAt: Date(timeIntervalSince1970: 2000), fingerprint: "legacy:fp-1")
        var rawDB: OpaquePointer?
        XCTAssertEqual(sqlite3_open(root.appendingPathComponent("mica.sqlite").path, &rawDB), SQLITE_OK)
        defer { sqlite3_close(rawDB) }
        var stmt: OpaquePointer?
        let tr = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        XCTAssertEqual(sqlite3_prepare_v2(rawDB, "INSERT INTO clips(id,fingerprint,kind,source,copied,metadata,search_text) VALUES (?,?,?,?,?,?,?)", -1, &stmt, nil), SQLITE_OK)
        sqlite3_bind_text(stmt, 1, dupID.uuidString, -1, tr)
        sqlite3_bind_text(stmt, 2, "legacy:fp-1", -1, tr)
        sqlite3_bind_text(stmt, 3, "text", -1, tr)
        sqlite3_bind_text(stmt, 4, "local.joey.mica", -1, tr)
        sqlite3_bind_double(stmt, 5, 2000)
        let meta = try JSONEncoder().encode(dupItem)
        meta.withUnsafeBytes { _ = sqlite3_bind_blob(stmt, 6, $0.baseAddress, Int32($0.count), tr) }
        sqlite3_bind_text(stmt, 7, longBody, -1, tr)
        XCTAssertEqual(sqlite3_step(stmt), SQLITE_DONE)
        sqlite3_finalize(stmt)
        try await repo.addToBoard(itemIDs: [dupID], boardID: board.id)

        let merged = try await repo.consolidateDuplicates()
        XCTAssertEqual(merged, 1)
        let fetchedSurvivor = try await repo.item(id: keeper.id)
        let survivor = try XCTUnwrap(fetchedSurvivor)
        XCTAssertEqual(survivor.title, "My Hand-Crafted Title", "Keeper's custom title must never be overwritten")
        XCTAssertEqual(survivor.boardIDs, [board.id], "Board membership from duplicate must be merged")
        XCTAssertEqual(survivor.createdAt.timeIntervalSince1970, 500, accuracy: 1e-4)
        XCTAssertEqual(survivor.copiedAt.timeIntervalSince1970, 2000, accuracy: 1e-4)

        // CE#8: File with backslash in name must fail safely with .unsafePath during archiveFiles
        let badDir = tempRoot("backslash-src")
        defer { try? FileManager.default.removeItem(at: badDir) }
        try FileManager.default.createDirectory(at: badDir, withIntermediateDirectories: true)
        let badFile = badDir.appendingPathComponent("bad\\name.txt")
        try Data("x".utf8).write(to: badFile)
        let fileClip = try await repo.upsert(ClipDraft(kind: .file, title: badFile.lastPathComponent, text: badFile.lastPathComponent, records: [.init(representations: [.init(type: "public.file-url", data: Data(badFile.absoluteString.utf8))])], files: [.init(originalPath: badFile.path, name: badFile.lastPathComponent)]))
        do {
            try await repo.archiveFiles(itemID: fileClip.id)
            XCTFail("Expected RepositoryError.unsafePath")
        } catch RepositoryError.unsafePath {
            // Expected
        }
    }

    // MARK: - 9. Storage Accounting Exactness & Symlink Isolation
    func testProperty_StorageAccountingExactnessAndSymlinkIsolation() async throws {
        var rng = SeededRNG(state: 0xC0FFEE09)
        let root = tempRoot("storage")
        let external = tempRoot("external")
        defer { try? FileManager.default.removeItem(at: root); try? FileManager.default.removeItem(at: external) }
        try FileManager.default.createDirectory(at: external, withIntermediateDirectories: true)
        let hugeExternal = external.appendingPathComponent("huge.bin")
        try Data(repeating: 0xAB, count: 200_000).write(to: hugeExternal)

        let repo = try MicaRepository(root: root)
        // Plant symlink inside assets pointing to 200KB external file
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("assets/evil-link"), withDestinationURL: hugeExternal)
        let b = try await repo.createBoard(name: "Keep", color: "#1426E8")

        var ids: [UUID] = []
        for i in 0..<20 {
            let item = try await repo.upsert(.text("Payload \(i) " + String(repeating: "x", count: 50 + rng.int(500))))
            ids.append(item.id)
            if rng.bool() { try await repo.addToBoard(itemIDs: [item.id], boardID: b.id) }
        }
        try await repo.delete(ids: Array(ids.prefix(5)))

        let st = try await repo.stats()
        let usage = try await repo.storageUsage(retentionInterval: 3600)
        XCTAssertEqual(st.itemCount, usage.itemCount)
        XCTAssertEqual(usage.pinnedCount + usage.unpinnedCount, usage.itemCount)
        XCTAssertEqual(st.byteCount, usage.totalBytes)
        XCTAssertLessThan(usage.contentBytes, 150_000, "External symlink target must never be counted")
    }

    // MARK: - 10. Multi-Term AND, Pinyin & Quick Prefix Search Invariants
    func testProperty_MultiTermPinyinAndQuickPrefixSearchInvariants() async throws {
        let root = tempRoot("pinyin-prefix")
        defer { try? FileManager.default.removeItem(at: root) }
        let repo = try MicaRepository(root: root)
        let board = try await repo.createBoard(name: "设计", color: "#1426E8")

        var d1 = ClipDraft.text("克莱因蓝 剪贴板设计规范", title: "克莱因蓝"); d1.sourceBundleID = "com.apple.Notes"; d1.sourceName = "备忘录"
        var d2 = ClipDraft.text("https://example.com/klein", title: "链接"); d2.kind = .link; d2.sourceBundleID = "com.apple.Safari"; d2.sourceName = "Safari"
        var d3 = ClipDraft.text("#1426E8", title: "Klein"); d3.kind = .color; d3.colorHex = "#1426E8"; d3.sourceBundleID = "com.figma.Desktop"; d3.sourceName = "Figma"
        var d4 = ClipDraft(kind: .image, title: "发票截图", records: [.init(representations: [.init(type: "public.png", data: Data([1, 2]))])], imageData: Data([1, 2]))
        d4.sourceBundleID = "com.tencent.xinWeChat"; d4.sourceName = "微信"

        let c1 = try await repo.upsert(d1), c2 = try await repo.upsert(d2), c3 = try await repo.upsert(d3), c4 = try await repo.upsert(d4)
        try await repo.addToBoard(itemIDs: [c1.id, c3.id], boardID: board.id)

        // Pinyin initials & full pinyin syllable-onset matching
        for q in ["kly", "klyl", "kelai", "laiyin", "jtb", "jiantie", "sjgf"] {
            let hits = try await repo.search(.init(text: q))
            XCTAssertEqual(hits.map(\.id), [c1.id], "Pinyin query failed: \(q)")
        }
        // Syllable-onset guard: mid-syllable substrings like "in" or "an" must NOT falsely match "克莱因蓝" (kelaiyinlan)
        let midSyllable = try await repo.search(.init(text: "aiyi"))
        XCTAssertTrue(midSyllable.isEmpty, "Mid-syllable substring must not false-match")

        // Multi-term AND commutativity & intersection monotonicity
        let ab = try await repo.search(.init(text: "克莱 规范")).map(\.id)
        let ba = try await repo.search(.init(text: "规范 克莱")).map(\.id)
        let aOnly = Set((try await repo.search(.init(text: "克莱"))).map(\.id))
        let bOnly = Set((try await repo.search(.init(text: "规范"))).map(\.id))
        XCTAssertEqual(ab, [c1.id])
        XCTAssertEqual(ab, ba, "Multi-term AND must be commutative")
        XCTAssertEqual(Set(ab), aOnly.intersection(bOnly), "Multi-term AND must equal intersection")

        // Quick filter prefixes (EN + ZH) + Pinyin app filter
        func ids(_ text: String, kind: ClipKind? = nil) async throws -> [UUID] { try await repo.search(.init(text: text, kind: kind)).map(\.id) }
        let rImg = try await ids("img: fpjt"); XCTAssertEqual(rImg, [c4.id])
        let rImgZH = try await ids("图片: 发票"); XCTAssertEqual(rImgZH, [c4.id])
        let rLink = try await ids("link: example"); XCTAssertEqual(rLink, [c2.id])
        let rColor = try await ids("color: 1426"); XCTAssertEqual(rColor, [c3.id])
        let rApp1 = try await ids("app:bwl kly"); XCTAssertEqual(rApp1, [c1.id])
        let rApp2 = try await ids("app:wx 发票"); XCTAssertEqual(rApp2, [c4.id])
        let rPin = try await ids("pin:"); XCTAssertEqual(Set(rPin), [c1.id, c3.id])
        // Conflicting kind filters return empty cleanly
        let rConf1 = try await ids("img: color:"); XCTAssertTrue(rConf1.isEmpty)
        let rConf2 = try await ids("img:", kind: .link); XCTAssertTrue(rConf2.isEmpty)
    }

    // MARK: - 11. Content Transformation Engine Round-Trips & Invariants
    func testProperty_ClipTransformsRoundTripsAndBounds() {
        var rng = SeededRNG(state: 0xC0FFEE11)
        // Color formats: valid hex -> HEX, RGB, HSL, SwiftUI, CSS with bounded components
        for _ in 0..<100 {
            let r = rng.int(256), g = rng.int(256), b = rng.int(256)
            let hex = String(format: "#%02X%02X%02X", r, g, b)
            let formats = ClipTransform.colorFormats(for: hex)
            XCTAssertEqual(formats.count, 5)
            XCTAssertEqual(formats[0].result, hex)
            XCTAssertEqual(formats[1].result, "rgb(\(r), \(g), \(b))")
            XCTAssertTrue(formats[2].result.hasPrefix("hsl("))
            XCTAssertTrue(formats[3].result.hasPrefix("Color(red: "))
        }
        XCTAssertEqual(ClipTransform.colorFormats(for: "#1426E8").first(where: { $0.id == "color.rgb" })?.result, "rgb(20, 38, 232)")
        XCTAssertTrue(ClipTransform.colorFormats(for: "not-a-color").isEmpty)

        // JSON pretty <-> minify semantic round-trip
        for i in 0..<40 {
            let raw = "{\"b\":\(i),\"a\":[\"克莱因蓝\",true,null]}"
            let pretty = ClipTransform.formatJSON(raw, pretty: true)
            let mini = pretty.flatMap { ClipTransform.formatJSON($0, pretty: false) }
            XCTAssertNotNil(pretty)
            XCTAssertEqual(mini, "{\"a\":[\"克莱因蓝\",true,null],\"b\":\(i)}")
            XCTAssertEqual(ClipTransform.formatJSON(mini!, pretty: true), pretty, "Pretty JSON must be idempotent")
        }
        XCTAssertNil(ClipTransform.formatJSON("plain text", pretty: true))

        // Unix timestamp seconds & milliseconds decode cleanly
        let sec = ClipTransform.decodeUnixTimestamp("1700000000", timeZone: TimeZone(secondsFromGMT: 0)!)
        XCTAssertEqual(sec?.local, "2023-11-14 22:13:20")
        XCTAssertEqual(sec?.iso, "2023-11-14T22:13:20Z")
        let ms = ClipTransform.decodeUnixTimestamp("1700000000500", timeZone: TimeZone(secondsFromGMT: 0)!)
        XCTAssertEqual(ms?.local, "2023-11-14 22:13:20")
        XCTAssertNil(ClipTransform.decodeUnixTimestamp("12345"))

        // Base64 encode <-> decode round-trip
        for _ in 0..<80 {
            let s = "hello " + rng.text(maxLen: 30)
            let b64 = Data(s.utf8).base64EncodedString()
            if b64.count >= 8 { XCTAssertEqual(ClipTransform.decodeBase64UTF8(b64), s) }
        }
        // Smart actions surface for JSON, URL-encoded, Base64, Color, Timestamp
        let jsonItem = ClipItem(kind: .text, title: "json", text: "{\"k\":1}")
        XCTAssertTrue(ClipTransform.actions(for: jsonItem).contains(where: { $0.id == "json.pretty" && $0.isSmart }))
        let urlItem = ClipItem(kind: .link, title: "url", text: "https://example.com/%E5%85%8B%E8%8E%B1%E5%9B%A0")
        XCTAssertEqual(ClipTransform.actions(for: urlItem).first(where: { $0.id == "url.decode" })?.result, "https://example.com/克莱因")
    }

    // MARK: - 12. RetentionTimeline Monotonicity, Minute Precision & .everything Cleanup
    func testProperty_RetentionTimelineAndEverythingCleanup() async throws {
        // Every minute 1...60 and every landmark round-trips exactly
        for m in 1...60 {
            let p = RetentionTimeline.position(for: m)
            XCTAssertGreaterThanOrEqual(p, 0); XCTAssertLessThanOrEqual(p, 1)
            XCTAssertEqual(RetentionTimeline.minutes(for: p), m, "Minute \(m) failed timeline round-trip")
        }
        for tick in RetentionTimeline.ticks {
            XCTAssertEqual(RetentionTimeline.minutes(for: tick.position), tick.minutes)
            XCTAssertEqual(RetentionTimeline.position(for: tick.minutes), tick.position, accuracy: 1e-9)
        }
        // Monotonic non-decreasing across [0, 0.94] and Forever snap on [0.95, 1.0]
        var prev = 0
        for step in 0...94 {
            let m = RetentionTimeline.minutes(for: Double(step) / 100.0)
            XCTAssertGreaterThanOrEqual(m, prev)
            prev = m
        }
        for step in 95...100 { XCTAssertEqual(RetentionTimeline.minutes(for: Double(step) / 100.0), 0) }
        // Non-finite progress never crashes or returns negative
        for bad in [Double.nan, .infinity, -.infinity, -10.0, 10.0] {
            XCTAssertGreaterThanOrEqual(RetentionTimeline.minutes(for: bad), 0)
        }
        // Step up from 1 minute reaches Forever (0), and stepping down returns cleanly to 1 minute
        var cur = 1, stepsUp = 0
        while cur != 0 && stepsUp < 200 { let next = RetentionTimeline.stepped(from: cur, delta: 1); XCTAssertNotEqual(next, cur); cur = next; stepsUp += 1 }
        XCTAssertEqual(cur, 0)
        var stepsDown = 0
        while cur != 1 && stepsDown < 200 { let next = RetentionTimeline.stepped(from: cur, delta: -1); XCTAssertNotEqual(next, cur); cur = next; stepsDown += 1 }
        XCTAssertEqual(cur, 1)

        // HistoryCleanupScope.everything removes BOTH pinned & unpinned clips while preserving external files
        let root = tempRoot("cleanup-all")
        let extFile = FileManager.default.temporaryDirectory.appendingPathComponent("mica-ext-keep-\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: root); try? FileManager.default.removeItem(at: extFile) }
        try Data("keep external".utf8).write(to: extFile)
        let repo = try MicaRepository(root: root)
        let board = try await repo.createBoard(name: "Pinned", color: "#1426E8")
        let p1 = try await repo.upsert(.text("Pinned clip"))
        let u1 = try await repo.upsert(.text("Unpinned clip"))
        let f1 = try await repo.upsert(ClipDraft(kind: .file, title: extFile.lastPathComponent, text: extFile.lastPathComponent, records: [], files: [.init(originalPath: extFile.path, name: extFile.lastPathComponent)]))
        try await repo.addToBoard(itemIDs: [p1.id, f1.id], boardID: board.id)
        _ = u1

        let res = try await repo.cleanupHistory(scope: .everything, retentionInterval: 0)
        XCTAssertEqual(res.removedCount, 3)
        let left = try await repo.search(.init(limit: 50))
        XCTAssertTrue(left.isEmpty)
        let st = try await repo.stats()
        XCTAssertEqual(st.itemCount, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: extFile.path), "External Finder file must never be deleted")
    }
}
