import Foundation
import CryptoKit
import CSQLite
import Darwin
import UniformTypeIdentifiers

public enum RepositoryError: LocalizedError, Sendable {
    case database(String), invalidData(String), missingItem, missingFile(String), unsafePath, incompatibleBackup
    public var errorDescription: String? {
        switch self {
        case .database(let m): "Database: \(m)"; case .invalidData(let m): "Invalid data: \(m)"
        case .missingItem: "This item no longer exists."; case .missingFile(let n): "File unavailable: \(n)"
        case .unsafePath: "Unsafe resource path or symbolic link."; case .incompatibleBackup: "This backup is damaged or was created by an incompatible version of FreePaste."
        }
    }
}

private enum Bind { case text(String), int(Int64), real(Double), blob(Data), null }

private final class SQLiteDB: @unchecked Sendable {
    private(set) var handle: OpaquePointer?; private var cache: [String: OpaquePointer] = [:]
    private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init(url: URL, readOnly: Bool = false) throws {
        guard sqlite3_open_v2(url.path, &handle, (readOnly ? SQLITE_OPEN_READONLY : SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE) | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK else {
            let m = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "Cannot open database"; close(); throw RepositoryError.database(m)
        }
        sqlite3_busy_timeout(handle, 5000)
        for p in ["temp_store=MEMORY", "cache_size=-16000", "mmap_size=268435456"] + (readOnly ? [] : ["journal_mode=WAL", "foreign_keys=ON", "synchronous=NORMAL"]) { try exec("PRAGMA \(p)") }
    }
    deinit { close() }
    func close() { cache.values.forEach { sqlite3_finalize($0) }; cache.removeAll(); if let h = handle { sqlite3_close(h) }; handle = nil }
    private func errmsg() -> String { handle.map { String(cString: sqlite3_errmsg($0)) } ?? "Database closed" }
    private func prepare(_ sql: String, _ binds: [Bind], cached: Bool) throws -> OpaquePointer {
        let s: OpaquePointer
        if cached, let c = cache[sql] { s = c; sqlite3_reset(c); sqlite3_clear_bindings(c) } else {
            var raw: OpaquePointer?; guard sqlite3_prepare_v2(handle, sql, -1, &raw, nil) == SQLITE_OK, let raw else { throw RepositoryError.database(errmsg()) }
            s = raw; if cached { cache[sql] = s }
        }
        for (i, v) in binds.enumerated() {
            let idx = Int32(i + 1)
            let rc: Int32 = switch v {
            case .text(let x): sqlite3_bind_text(s, idx, x, -1, transient); case .int(let x): sqlite3_bind_int64(s, idx, x)
            case .real(let x): sqlite3_bind_double(s, idx, x); case .null: sqlite3_bind_null(s, idx)
            case .blob(let x): x.withUnsafeBytes { sqlite3_bind_blob(s, idx, $0.baseAddress, Int32(x.count), transient) }
            }
            guard rc == SQLITE_OK else { if !cached { sqlite3_finalize(s) }; throw RepositoryError.database("Parameter binding failed") }
        }
        return s
    }
    private func release(_ s: OpaquePointer, _ cached: Bool) { if cached { sqlite3_reset(s); sqlite3_clear_bindings(s) } else { sqlite3_finalize(s) } }
    func exec(_ sql: String, _ binds: [Bind] = [], cached: Bool = true) throws {
        let s = try prepare(sql, binds, cached: cached); defer { release(s, cached) }
        let rc = sqlite3_step(s); guard rc == SQLITE_DONE || rc == SQLITE_ROW else { throw RepositoryError.database(errmsg()) }
    }
    func query<T>(_ sql: String, _ binds: [Bind] = [], cached: Bool = true, read: (OpaquePointer) throws -> T) throws -> [T] {
        let s = try prepare(sql, binds, cached: cached); defer { release(s, cached) }
        var out: [T] = []; while true { let rc = sqlite3_step(s); if rc == SQLITE_DONE { break }; guard rc == SQLITE_ROW else { throw RepositoryError.database(errmsg()) }; out.append(try read(s)) }; return out
    }
    func scalarInt(_ sql: String, _ binds: [Bind] = []) throws -> Int64 { try query(sql, binds) { sqlite3_column_int64($0, 0) }.first ?? 0 }
    func scalarText(_ sql: String, _ binds: [Bind] = []) throws -> String? { try query(sql, binds) { Self.text($0, 0) }.first }
    func dataVersion() -> Int64 { (try? scalarInt("PRAGMA data_version")) ?? -1 }
    func changes() -> Int { Int(sqlite3_changes(handle)) }
    static func text(_ s: OpaquePointer, _ c: Int32) -> String { sqlite3_column_text(s, c).map { String(cString: $0) } ?? "" }
    static func int(_ s: OpaquePointer, _ c: Int32) -> Int64 { sqlite3_column_int64(s, c) }
    static func optDouble(_ s: OpaquePointer, _ c: Int32) -> Double? { sqlite3_column_type(s, c) == SQLITE_NULL ? nil : sqlite3_column_double(s, c) }
    static func blob(_ s: OpaquePointer, _ c: Int32) -> Data { let n = Int(sqlite3_column_bytes(s, c)); return sqlite3_column_blob(s, c).map { Data(bytes: $0, count: n) } ?? Data() }
    func transaction<T>(_ work: () throws -> T) throws -> T { try exec("BEGIN IMMEDIATE"); do { let r = try work(); try exec("COMMIT"); return r } catch { try? exec("ROLLBACK"); throw error } }
    func copy(to url: URL) throws {
        let dst = try SQLiteDB(url: url); guard let b = sqlite3_backup_init(dst.handle, "main", handle, "main") else { throw RepositoryError.database("Cannot begin backup") }
        let s = sqlite3_backup_step(b, -1), f = sqlite3_backup_finish(b); guard s == SQLITE_DONE, f == SQLITE_OK else { throw RepositoryError.database("Cannot complete backup") }
        try dst.exec("PRAGMA wal_checkpoint(TRUNCATE)"); try dst.exec("PRAGMA journal_mode=DELETE"); dst.close()
        for ext in ["-wal", "-shm"] where FileManager.default.fileExists(atPath: url.path + ext) { try FileManager.default.removeItem(atPath: url.path + ext) }
    }
    func migrate() throws {
        let v = try scalarInt("PRAGMA user_version"); guard v <= 2 else { throw RepositoryError.invalidData("Database belongs to a newer FreePaste version") }
        if v == 0 {
            try transaction {
                for s in ["CREATE TABLE clips (id TEXT PRIMARY KEY, fingerprint TEXT UNIQUE NOT NULL, kind TEXT NOT NULL, source TEXT NOT NULL, copied REAL NOT NULL, metadata BLOB NOT NULL, search_text TEXT NOT NULL)",
                          "CREATE INDEX clips_copied ON clips(copied DESC)", "CREATE INDEX clips_source ON clips(source)", "CREATE VIRTUAL TABLE clips_fts USING fts5(id UNINDEXED, body, tokenize='trigram')",
                          "CREATE TABLE boards (id TEXT PRIMARY KEY, name TEXT NOT NULL, color TEXT NOT NULL, position INTEGER NOT NULL)",
                          "CREATE TABLE memberships (clip TEXT NOT NULL REFERENCES clips(id) ON DELETE CASCADE, board TEXT NOT NULL REFERENCES boards(id) ON DELETE CASCADE, position INTEGER NOT NULL, PRIMARY KEY(clip,board))",
                          "CREATE INDEX memberships_board ON memberships(board,position)", "PRAGMA user_version=1"] { try exec(s) }
            }
        }
        if v < 2 { try transaction { try exec("ALTER TABLE clips ADD COLUMN last_used REAL"); try exec("CREATE INDEX clips_recent ON clips(MAX(copied,COALESCE(last_used,copied)) DESC,id)"); try exec("PRAGMA user_version=2") } }
        try exec("CREATE INDEX IF NOT EXISTS clips_pending_ocr ON clips(json_extract(CAST(metadata AS TEXT), '$.createdAt'), id) WHERE kind='image' AND json_extract(CAST(metadata AS TEXT), '$.ocrState')='pending'")
    }
}

/// Native CoreFoundation Pinyin & initials indexer with run-level caching (0 ns overhead on ASCII).
public enum PinyinCoder {
    public struct Encoded: Equatable, Sendable { public let full, starts, initials: [UInt8] }
    private static func isCJK(_ v: UInt32) -> Bool { (0x4E00...0x9FFF).contains(v) || (0x3400...0x4DBF).contains(v) || (0xF900...0xFAFF).contains(v) }
    public static func isASCIIAlpha(_ b: [UInt8]) -> Bool { b.count >= 2 && b.allSatisfy { $0 >= 97 && $0 <= 122 } }

    public static func encode(_ s: String, cache: inout [String: Encoded]) -> Encoded {
        guard s.utf8.contains(where: { $0 >= 0xE3 }) else { return .init(full: [], starts: [], initials: []) }
        var full: [UInt8] = [], starts: [UInt8] = [], initials: [UInt8] = [], run = ""
        func flush() {
            guard !run.isEmpty else { return }
            let enc: Encoded = cache[run] ?? {
                let m = NSMutableString(string: run)
                CFStringTransform(m, nil, kCFStringTransformMandarinLatin, false)
                CFStringTransform(m, nil, kCFStringTransformStripDiacritics, false)
                var f: [UInt8] = [], st: [UInt8] = [], ini: [UInt8] = []
                for syl in (m as String).lowercased().split(whereSeparator: { !$0.isASCII || !$0.isLetter }) {
                    guard let first = syl.utf8.first else { continue }
                    ini.append(first)
                    for (idx, b) in syl.utf8.enumerated() { f.append(b); st.append(idx == 0 ? 1 : 0) }
                }
                let e = Encoded(full: f, starts: st, initials: ini); cache[run] = e; return e
            }()
            if !enc.full.isEmpty {
                if !full.isEmpty { full.append(10); starts.append(0); initials.append(10) }
                full.append(contentsOf: enc.full); starts.append(contentsOf: enc.starts); initials.append(contentsOf: enc.initials)
            }
            run.removeAll(keepingCapacity: true)
        }
        for sc in s.unicodeScalars { if isCJK(sc.value) { run.unicodeScalars.append(sc) } else { flush() } }
        flush()
        return .init(full: full, starts: starts, initials: initials)
    }

    public static func matches(_ encoded: Encoded, needle: [UInt8]) -> Bool {
        guard !encoded.full.isEmpty, isASCIIAlpha(needle) else { return false }
        if containsBytes(encoded.initials, needle) { return true }
        return containsAtSyllableStart(encoded.full, starts: encoded.starts, needle: needle)
    }

    static func containsBytes(_ hay: [UInt8], _ needle: [UInt8]) -> Bool {
        needle.isEmpty || (needle.count <= hay.count && hay.withUnsafeBufferPointer { h in needle.withUnsafeBufferPointer { n in memmem(h.baseAddress, h.count, n.baseAddress, n.count) != nil } })
    }

    static func containsAtSyllableStart(_ hay: [UInt8], starts: [UInt8], needle: [UInt8]) -> Bool {
        guard needle.count <= hay.count, !needle.isEmpty else { return false }
        return hay.withUnsafeBufferPointer { h in
            needle.withUnsafeBufferPointer { n in
                guard let base = h.baseAddress, let np = n.baseAddress else { return false }
                var off = 0
                while off + needle.count <= hay.count {
                    guard let found = memmem(base.advanced(by: off), hay.count - off, np, needle.count) else { return false }
                    let pos = base.distance(to: found.assumingMemoryBound(to: UInt8.self))
                    if starts[pos] == 1 { return true }
                    off = pos + 1
                }
                return false
            }
        }
    }
}

/// Synchronized in-memory inverted bigram + Pinyin + recency index with C `memmem` verification.
private struct HotIndex {
    struct Entry {
        var idString: String; var copiedEpoch, activityEpoch: Double; var item: ClipItem
        var foldedBytes, foldedSource: [UInt8]; var pinyin, sourcePinyin: PinyinCoder.Encoded
    }
    var dataVersion: Int64, entries: [Entry?] = [], idToSlot: [UUID: Int32] = [:], recencyOrder: [Int32] = []
    var bigrams: [UInt64: [Int32]] = [:], unigrams: [UInt32: [Int32]] = [:], boardMembers: [UUID: [UUID]] = [:], pinyinCache: [String: PinyinCoder.Encoded] = [:], liveCount = 0, slotsInRecencyOrder = true

    static func foldBytes(_ s: String) -> [UInt8] {
        if s.utf8.allSatisfy({ $0 < 128 }) { var b = Array(s.utf8); for i in b.indices where b[i] >= 65 && b[i] <= 90 { b[i] &+= 32 }; return b }
        return Array(s.lowercased().utf8)
    }
    private mutating func makeEntry(_ item: ClipItem, copiedEpoch: Double, searchText: String) -> Entry {
        let bytes = Self.foldBytes(searchText), act = max(copiedEpoch, item.lastUsedAt?.timeIntervalSince1970 ?? copiedEpoch)
        let src = item.sourceName + "\n" + item.sourceBundleID
        return .init(idString: item.id.uuidString, copiedEpoch: copiedEpoch, activityEpoch: act, item: item,
                     foldedBytes: bytes, foldedSource: Self.foldBytes(src),
                     pinyin: PinyinCoder.encode(searchText, cache: &pinyinCache),
                     sourcePinyin: PinyinCoder.encode(item.sourceName, cache: &pinyinCache))
    }
    private mutating func indexTerms(_ slot: Int32, _ entry: Entry) {
        var u: Set<UInt32> = [], b: Set<UInt64> = []
        func scan(_ bytes: [UInt8], unigram: Bool) {
            var prev: UInt32?
            for sc in String(decoding: bytes, as: UTF8.self).unicodeScalars {
                let v = sc.value
                if unigram, v >= 128, u.insert(v).inserted { unigrams[v, default: []].append(slot) }
                if let p = prev, p != 10, v != 10, b.insert((UInt64(p) << 32) | UInt64(v)).inserted { bigrams[(UInt64(p) << 32) | UInt64(v), default: []].append(slot) }
                prev = v
            }
        }
        scan(entry.foldedBytes, unigram: true)
        if !entry.pinyin.full.isEmpty { scan(entry.pinyin.full, unigram: false); scan(entry.pinyin.initials, unigram: false) }
    }
    private func precedes(_ a: Int32, _ b: Int32) -> Bool {
        guard let ea = entries[Int(a)], let eb = entries[Int(b)] else { return a < b }
        return ea.activityEpoch != eb.activityEpoch ? ea.activityEpoch > eb.activityEpoch : ea.idString < eb.idString
    }
    private mutating func reposition(_ slot: Int32) {
        if let i = recencyOrder.firstIndex(of: slot) { recencyOrder.remove(at: i) }
        var lo = 0, hi = recencyOrder.count; while lo < hi { let m = (lo + hi) >> 1; if precedes(recencyOrder[m], slot) { lo = m + 1 } else { hi = m } }; recencyOrder.insert(slot, at: lo)
    }
    mutating func bulkLoad(_ raw: [(ClipItem, Double, String)]) {
        let sorted = raw.sorted { let a = max($0.1, $0.0.lastUsedAt?.timeIntervalSince1970 ?? $0.1), b = max($1.1, $1.0.lastUsedAt?.timeIntervalSince1970 ?? $1.1); return a != b ? a > b : $0.0.id.uuidString < $1.0.id.uuidString }
        entries.reserveCapacity(sorted.count); recencyOrder.reserveCapacity(sorted.count); idToSlot.reserveCapacity(sorted.count)
        for (i, (item, copied, search)) in sorted.enumerated() {
            let slot = Int32(i), entry = makeEntry(item, copiedEpoch: copied, searchText: search)
            entries.append(entry); idToSlot[item.id] = slot; recencyOrder.append(slot); indexTerms(slot, entry)
        }
        liveCount = sorted.count; slotsInRecencyOrder = true
    }
    mutating func upsert(_ item: ClipItem, copiedEpoch: Double, searchText: String) {
        let entry = makeEntry(item, copiedEpoch: copiedEpoch, searchText: searchText); slotsInRecencyOrder = false
        let slot: Int32
        if let existing = idToSlot[item.id] { slot = existing; let old = entries[Int(slot)]?.foldedBytes; entries[Int(slot)] = entry; if old != entry.foldedBytes { indexTerms(slot, entry) } }
        else { slot = Int32(entries.count); entries.append(entry); idToSlot[item.id] = slot; liveCount += 1; indexTerms(slot, entry) }
        reposition(slot)
    }
    mutating func remove(_ id: UUID) { guard let slot = idToSlot.removeValue(forKey: id) else { return }; entries[Int(slot)] = nil; liveCount -= 1; if let i = recencyOrder.firstIndex(of: slot) { recencyOrder.remove(at: i) } }
    mutating func recordUse(_ id: UUID, at date: Date) {
        guard let slot = idToSlot[id], var e = entries[Int(slot)] else { return }
        let updated = max(e.item.lastUsedAt ?? date, date); e.item.lastUsedAt = updated; e.activityEpoch = max(e.copiedEpoch, updated.timeIntervalSince1970)
        entries[Int(slot)] = e; slotsInRecencyOrder = false; reposition(slot)
    }
    func search(_ q: SearchQuery) -> [ClipItem] {
        let limit = max(1, min(q.limit, 100_000)), offset = max(0, q.offset), needed = offset + limit
        let parsed = ParsedSearchQuery.parse(q.text)
        if parsed.kindConflict { return [] }
        if let qk = q.kind, let pk = parsed.kind, qk != pk { return [] }
        let effKind = q.kind ?? parsed.kind, effFav = q.favoritesOnly || parsed.favoritesOnly
        let needles = parsed.terms.map(Self.foldBytes).filter { !$0.isEmpty }
        let appNeedles = parsed.appTerms.map(Self.foldBytes).filter { !$0.isEmpty }
        let fromT = q.fromDate?.timeIntervalSince1970, toT = q.toDate?.timeIntervalSince1970
        func ok(_ e: Entry) -> Bool {
            guard (effKind == nil || e.item.kind == effKind), (q.sourceBundleID == nil || e.item.sourceBundleID == q.sourceBundleID),
                  (fromT == nil || e.copiedEpoch >= fromT!), (toT == nil || e.copiedEpoch <= toT!),
                  (q.boardID == nil || e.item.boardIDs.contains(q.boardID!)), (!effFav || !e.item.boardIDs.isEmpty) else { return false }
            for a in appNeedles where !PinyinCoder.containsBytes(e.foldedSource, a) && !PinyinCoder.matches(e.sourcePinyin, needle: a) { return false }
            for n in needles where !PinyinCoder.containsBytes(e.foldedBytes, n) && !PinyinCoder.matches(e.pinyin, needle: n) { return false }
            return true
        }
        func take(_ slots: [Int32]) -> [ClipItem] {
            var out: [ClipItem] = []; out.reserveCapacity(min(limit, 256)); var skip = 0
            for s in slots { guard let e = entries[Int(s)], ok(e) else { continue }; if skip < offset { skip += 1; continue }; out.append(e.item); if out.count >= limit { break } }; return out
        }
        if let bid = q.boardID { return take((boardMembers[bid] ?? []).compactMap { idToSlot[$0] }) }
        if !needles.isEmpty {
            var best: [Int32]?
            for needle in needles {
                let sc = Array(String(decoding: needle, as: UTF8.self).unicodeScalars)
                if sc.count >= 2 {
                    for i in 0..<(sc.count - 1) {
                        guard let l = bigrams[(UInt64(sc[i].value) << 32) | UInt64(sc[i + 1].value)], !l.isEmpty else { return [] }
                        if best == nil || l.count < best!.count { best = l }
                    }
                } else if let s = sc.first, s.value >= 128 {
                    guard let l = unigrams[s.value], !l.isEmpty else { return [] }
                    if best == nil || l.count < best!.count { best = l }
                }
            }
            if let list = best, list.count <= max(512, liveCount / 4) {
                if slotsInRecencyOrder { return take(list) }
                var hits = list.filter { entries[Int($0)].map(ok) == true }; hits.sort { precedes($0, $1) }
                return hits.count <= offset ? [] : hits[offset..<min(hits.count, needed)].compactMap { entries[Int($0)]?.item }
            }
        }
        return take(recencyOrder)
    }
}

private struct BackupManifest: Codable { var version: Int; var createdAt: Date; var files: [String: String] }

public actor MicaRepository {
    public nonisolated let root: URL
    private var db: SQLiteDB, cachedAssetBytes: Int64?, libraryGeneration = 0, index: HotIndex?
    private let encoder = JSONEncoder(), decoder = JSONDecoder(), fm = FileManager.default
    private static let actSQL = "MAX(copied,COALESCE(last_used,copied))", unpinSQL = "NOT EXISTS(SELECT 1 FROM memberships WHERE clip=clips.id)"

    public init(root: URL) throws {
        self.root = root.standardizedFileURL.resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: self.root.appendingPathComponent("assets"), withIntermediateDirectories: true)
        self.db = try SQLiteDB(url: self.root.appendingPathComponent("mica.sqlite"))
        try self.db.migrate(); try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: self.root.path)
    }

    public nonisolated func resourceURL(for path: String) -> URL {
        guard Self.isSafePath(path) else { return root.appendingPathComponent(".invalid-resource") }
        let c = root.appendingPathComponent(path).standardizedFileURL
        return c.resolvingSymlinksInPath().path.hasPrefix(root.resolvingSymlinksInPath().path + "/") ? c : root.appendingPathComponent(".invalid-resource")
    }
    public nonisolated static func isSafePath(_ p: String) -> Bool { !p.isEmpty && !p.hasPrefix("/") && !p.contains("\\") && !p.contains("\0") && !p.split(separator: "/", omittingEmptySubsequences: false).contains(where: { $0 == ".." || $0 == "." || $0.isEmpty }) }
    public nonisolated func resolvedFileURL(_ ref: FileReference) -> URL? {
        if let a = ref.archivedPath { let u = resourceURL(for: a); if FileManager.default.fileExists(atPath: u.path) { return u } }
        if let b = ref.bookmark { var stale = false; if let u = try? URL(resolvingBookmarkData: b, options: [.withoutUI, .withoutMounting], relativeTo: nil, bookmarkDataIsStale: &stale), FileManager.default.fileExists(atPath: u.path) { return u } }
        let o = URL(fileURLWithPath: ref.originalPath); return FileManager.default.fileExists(atPath: o.path) ? o : nil
    }

    private func payloadPath(_ id: UUID) -> String { "assets/\(id.uuidString)/records.json" }
    private func decodeItem(_ meta: Data, lastUsed: Double?) throws -> ClipItem { var i = try decoder.decode(ClipItem.self, from: meta); i.lastUsedAt = lastUsed.map { Date(timeIntervalSince1970: $0) }; return i }
    private func fetchClips(_ clause: String, _ binds: [Bind] = []) throws -> [ClipItem] { try db.query("SELECT metadata,last_used FROM clips \(clause)", binds, read: { try self.decodeItem(SQLiteDB.blob($0, 0), lastUsed: SQLiteDB.optDouble($0, 1)) }) }
    private func indexedText(_ i: ClipItem) -> String { [i.title, i.text, i.ocrText, i.sourceName, i.sourceBundleID, i.files.map(\.name).joined(separator: " ")].joined(separator: "\n") }
    private func save(_ i: ClipItem) throws {
        let s = indexedText(i)
        try db.exec("UPDATE clips SET kind=?,source=?,copied=?,metadata=?,search_text=? WHERE id=?", [.text(i.kind.rawValue), .text(i.sourceBundleID), .real(i.copiedAt.timeIntervalSince1970), .blob(try encoder.encode(i)), .text(s), .text(i.id.uuidString)])
        try db.exec("DELETE FROM clips_fts WHERE id=?", [.text(i.id.uuidString)]); try db.exec("INSERT INTO clips_fts(id,body) VALUES (?,?)", [.text(i.id.uuidString), .text(s)])
    }
    private func syncIndex(_ i: ClipItem) { index?.upsert(i, copiedEpoch: i.copiedAt.timeIntervalSince1970, searchText: indexedText(i)); index?.dataVersion = db.dataVersion() }
    private func ensureIndex() throws {
        let ver = db.dataVersion(); if let idx = index, idx.dataVersion == ver { return }
        var idx = HotIndex(dataVersion: ver), boardMap: [String: [UUID]] = [:]
        for (c, b) in try db.query("SELECT m.clip,m.board FROM memberships m JOIN boards b ON b.id=m.board ORDER BY b.position,b.name", read: { (SQLiteDB.text($0, 0), SQLiteDB.text($0, 1)) }) { if let bid = UUID(uuidString: b) { boardMap[c, default: []].append(bid) } }
        for (b, c) in try db.query("SELECT m.board,m.clip FROM memberships m JOIN clips c ON c.id=m.clip ORDER BY m.board,m.position ASC,c.copied DESC", read: { (SQLiteDB.text($0, 0), SQLiteDB.text($0, 1)) }) { if let bid = UUID(uuidString: b), let cid = UUID(uuidString: c) { idx.boardMembers[bid, default: []].append(cid) } }
        idx.bulkLoad(try db.query("SELECT copied,last_used,metadata,search_text FROM clips") { s in var item = try self.decodeItem(SQLiteDB.blob(s, 2), lastUsed: SQLiteDB.optDouble(s, 1)); item.boardIDs = boardMap[item.id.uuidString] ?? []; return (item, SQLiteDB.optDouble(s, 0) ?? 0, SQLiteDB.text(s, 3)) })
        index = idx
    }
    private func dbItem(id: UUID) throws -> ClipItem? { guard let i = try fetchClips("WHERE id=?", [.text(id.uuidString)]).first else { return nil }; var a = [i]; try hydrateBoards(&a); return a[0] }
    private func hydrateBoards(_ items: inout [ClipItem]) throws {
        guard !items.isEmpty else { return }; var map: [String: [UUID]] = [:]
        for start in stride(from: 0, to: items.count, by: 400) {
            let batch = items[start..<min(start + 400, items.count)], marks = Array(repeating: "?", count: batch.count).joined(separator: ",")
            for (c, b) in try db.query("SELECT m.clip,m.board FROM memberships m JOIN boards b ON b.id=m.board WHERE m.clip IN (\(marks)) ORDER BY b.position,b.name", batch.map { .text($0.id.uuidString) }, cached: false, read: { (SQLiteDB.text($0, 0), SQLiteDB.text($0, 1)) }) { if let bid = UUID(uuidString: b) { map[c, default: []].append(bid) } }
        }
        for i in items.indices { items[i].boardIDs = map[items[i].id.uuidString] ?? [] }
    }
    private func mutateItem(id: UUID, _ edit: (inout ClipItem) throws -> Void) throws { try Task.checkCancellation(); guard var cur = try item(id: id) else { throw RepositoryError.missingItem }; try edit(&cur); try db.transaction { try save(cur) }; syncIndex(cur) }

    private static let plainTypes = ["public.utf8-plain-text", "NSStringPboardType", "public.plain-text", "public.utf16-external-plain-text", "public.utf16-plain-text"]
    private static let bookkeeping: Set<String> = ["org.nspasteboard.source", "org.nspasteboard.AutoGeneratedType", "org.nspasteboard.TransientType", "org.nspasteboard.ConcealedType", "org.chromium.internal.source-rfh-token", "org.chromium.source-url"]
    private static let plainAliases: Set<String> = ["public.text", "com.apple.traditional-mac-plain-text", "com.trolltech.anymime.text--plain"]
    private static let qtEmpty: Set<String> = ["com.trolltech.anymime.WeChat_RichEdit_Format", "com.trolltech.anymime.QQ_Unicode_RichEdit_Format"]
    private static let richTypes: Set<String> = ["public.rtf", "public.rtfd", "com.apple.flat-rtfd", "public.html", "NeXT Rich Text Format v1.0 pasteboard type", "Apple HTML pasteboard type"]
    private static let aliases = ["NeXT Rich Text Format v1.0 pasteboard type": "public.rtf", "Apple HTML pasteboard type": "public.html", "NSURLPboardType": "public.url"]
    private static let hexDigits = Array("0123456789abcdef".utf8), recordMarker = Data("record".utf8)
    private nonisolated static func hex(_ d: SHA256.Digest) -> String { var o: [UInt8] = []; o.reserveCapacity(64); for b in d { o.append(hexDigits[Int(b >> 4)]); o.append(hexDigits[Int(b & 0xF)]) }; return String(decoding: o, as: UTF8.self) }

    public nonisolated static func fingerprint(_ draft: ClipDraft) -> String {
        var hash = SHA256()
        func add(_ d: Data) { var n = UInt64(d.count).bigEndian; withUnsafeBytes(of: &n) { hash.update(bufferPointer: $0) }; hash.update(data: d) }
        func addS(_ s: String) { add(Data(s.utf8)) }; addS(draft.kind.rawValue)
        for rec in draft.records {
            add(recordMarker); var vals = Set<ClipboardRepresentation>()
            let hasContent = rec.representations.contains { !bookkeeping.contains($0.type) }
            let knownUTF8 = plainTypes.prefix(3).compactMap { t in rec.representations.first { $0.type == t }.flatMap { String(data: $0.data, encoding: .utf8) } }.first
            let plainOnly = draft.kind == .text && knownUTF8 != nil && !rec.representations.contains { richTypes.contains($0.type) }
            for rep in rec.representations {
                if hasContent && bookkeeping.contains(rep.type) { continue }
                if plainOnly {
                    if rep.data.isEmpty, qtEmpty.contains(rep.type) || (UTType(rep.type)?.tags.first { $0.key.rawValue == "com.apple.nspboard-type" }?.value ?? []).contains(where: qtEmpty.contains) { continue }
                    if rep.type == "com.trolltech.anymime.x-application-mimetype-xwechat", rep.data.count == 10, rep.data.allSatisfy({ $0 >= 48 && $0 <= 57 }) { continue }
                }
                if plainAliases.contains(rep.type), let knownUTF8, rep.data == Data(knownUTF8.utf8) { vals.insert(.init(type: "public.utf8-plain-text", data: Data(knownUTF8.utf8))) }
                else if plainTypes.contains(rep.type) {
                    var txt: String?
                    if rep.type.contains("utf16") {
                        let bom = rep.data.starts(with: [0xFF, 0xFE]) || rep.data.starts(with: [0xFE, 0xFF])
                        if !bom, let knownUTF8 { txt = [String.Encoding.utf16LittleEndian, .utf16BigEndian].compactMap { String(data: rep.data, encoding: $0) }.first { $0 == knownUTF8 } }
                        txt = txt ?? String(data: rep.data, encoding: .utf16)
                    } else { txt = String(data: rep.data, encoding: .utf8) }
                    vals.insert(txt.map { .init(type: "public.utf8-plain-text", data: Data($0.utf8)) } ?? rep)
                } else { vals.insert(.init(type: aliases[rep.type] ?? rep.type, data: rep.data)) }
            }
            for rep in vals.sorted(by: { $0.type == $1.type ? $0.data.lexicographicallyPrecedes($1.data) : $0.type < $1.type }) { addS(rep.type); add(rep.data) }
        }
        if draft.records.isEmpty { addS(draft.text); if let img = draft.imageData { add(img) }; for f in draft.files { addS(f.originalPath) } }
        return "v3:" + hex(hash.finalize())
    }

    @discardableResult public func consolidateDuplicates() async throws -> Int {
        let cands = try fetchClips("WHERE fingerprint NOT LIKE 'v3:%'"); guard !cands.isEmpty else { return 0 }
        let gen = libraryGeneration, dir = root
        let work = Task.detached(priority: .utility) { () throws -> [(ClipItem, String)] in
            let dec = JSONDecoder()
            return try cands.compactMap { c in
                try Task.checkCancellation(); let u = dir.appendingPathComponent("assets/\(c.id.uuidString)/records.json")
                guard u.resolvingSymlinksInPath().path.hasPrefix(dir.path + "/"), let d = try? Data(contentsOf: u), let recs = try? dec.decode([ClipboardRecord].self, from: d) else { return nil }
                let img: Data? = recs.isEmpty ? c.previewPath.flatMap { p in Self.isSafePath(p) && dir.appendingPathComponent(p).resolvingSymlinksInPath().path.hasPrefix(dir.path + "/") ? try? Data(contentsOf: dir.appendingPathComponent(p)) : nil } : nil
                return (c, Self.fingerprint(.init(kind: c.kind, title: c.title, text: c.text, records: recs, files: c.files, imageData: img, colorHex: c.colorHex)))
            }
        }
        let hashes = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
        try Task.checkCancellation(); guard gen == libraryGeneration else { return 0 }; var removed = 0
        for (c, fp) in hashes {
            try Task.checkCancellation(); guard var cur = try dbItem(id: c.id), cur.fingerprint == c.fingerprint else { continue }
            if let other = try fetchClips("WHERE fingerprint=? AND id!=?", [.text(fp), .text(cur.id.uuidString)]).first { try mergeDuplicate(cur, into: other); removed += 1 }
            else { cur.fingerprint = fp; try db.transaction { try db.exec("UPDATE clips SET fingerprint=? WHERE id=?", [.text(fp), .text(cur.id.uuidString)]); try save(cur) } }
        }
        index = nil; return removed
    }
    private static func hasCustomTitle(_ i: ClipItem) -> Bool {
        let t = i.title.trimmingCharacters(in: .whitespacesAndNewlines); guard !t.isEmpty else { return false }
        if i.kind == .file { return t != i.files.map(\.name).joined(separator: ", ") && t != (i.files.first?.name ?? "") }
        if i.kind == .image { return true }; let s = i.text.trimmingCharacters(in: .whitespacesAndNewlines)
        return t != String(i.text.prefix(80)) && t != String(s.prefix(100)) && t != s
    }
    private func mergeDuplicate(_ dup: ClipItem, into orig: ClipItem) throws {
        guard var k = try dbItem(id: orig.id), let d = try dbItem(id: dup.id) else { return }
        let latest = d.copiedAt > k.copiedAt ? d : k
        k.copiedAt = latest.copiedAt; k.sourceBundleID = latest.sourceBundleID; k.sourceName = latest.sourceName; k.createdAt = min(k.createdAt, d.createdAt)
        let used = [k.lastUsedAt, d.lastUsedAt].compactMap { $0 }.max(); k.lastUsedAt = used
        if !Self.hasCustomTitle(k) && (Self.hasCustomTitle(d) || (k.boardIDs.isEmpty && !d.boardIDs.isEmpty)) { k.title = d.title }
        if k.ocrText.isEmpty && !d.ocrText.isEmpty { k.ocrText = d.ocrText; k.ocrState = d.ocrState }
        var copied: [URL] = []
        do {
            for ref in d.files where ref.archivedPath != nil {
                guard let i = k.files.firstIndex(where: { $0.originalPath == ref.originalPath }), k.files[i].archivedPath == nil, let a = ref.archivedPath else { continue }
                let src = resourceURL(for: a), rel = "assets/\(k.id.uuidString)/files/\(UUID().uuidString)/\(src.lastPathComponent)"; guard Self.isSafePath(rel) else { throw RepositoryError.unsafePath }
                let dst = resourceURL(for: rel); try Self.assertNoLinks(src); try fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fm.copyItem(at: src, to: dst); copied.append(dst); k.files[i].archivedPath = rel
            }
            try db.transaction {
                try save(k); try db.exec("UPDATE clips SET last_used=? WHERE id=?", [used.map { .real($0.timeIntervalSince1970) } ?? .null, .text(k.id.uuidString)])
                try db.exec("INSERT OR IGNORE INTO memberships(clip,board,position) SELECT ?,board,position FROM memberships WHERE clip=?", [.text(k.id.uuidString), .text(d.id.uuidString)])
                try db.exec("DELETE FROM clips_fts WHERE id=?", [.text(d.id.uuidString)]); try db.exec("DELETE FROM clips WHERE id=?", [.text(d.id.uuidString)])
            }
        } catch { copied.forEach { try? fm.removeItem(at: $0) }; throw error }
        try? fm.removeItem(at: resourceURL(for: "assets/\(d.id.uuidString)")); cachedAssetBytes = nil; index = nil
    }

    public func upsert(_ draft: ClipDraft) throws -> ClipItem {
        try Task.checkCancellation(); let fp = Self.fingerprint(draft)
        if var ex = try fetchClips("WHERE fingerprint=?", [.text(fp)]).first {
            ex.copiedAt = draft.copiedAt; ex.sourceBundleID = draft.sourceBundleID; ex.sourceName = draft.sourceName
            try db.transaction { try save(ex) }; let h = try dbItem(id: ex.id) ?? ex; syncIndex(h); return h
        }
        let id = UUID(), dir = resourceURL(for: "assets/\(id.uuidString)"); try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        do {
            let payload = try encoder.encode(draft.records); try payload.write(to: resourceURL(for: payloadPath(id)), options: .atomic)
            let pPath: String? = try draft.imageData.map { let p = "assets/\(id.uuidString)/image"; try $0.write(to: resourceURL(for: p), options: .atomic); return p }
            let bytes = Int64(payload.count + (draft.imageData?.count ?? 0))
            let item = ClipItem(id: id, kind: draft.kind, title: draft.title, text: draft.text, sourceBundleID: draft.sourceBundleID, sourceName: draft.sourceName, createdAt: draft.copiedAt, copiedAt: draft.copiedAt, fingerprint: fp, previewPath: pPath, colorHex: draft.colorHex, byteCount: bytes, ocrState: draft.kind == .image ? .pending : .none, files: draft.files)
            let search = indexedText(item); try Task.checkCancellation()
            try db.transaction {
                try db.exec("INSERT INTO clips(id,fingerprint,kind,source,copied,metadata,search_text) VALUES (?,?,?,?,?,?,?)", [.text(id.uuidString), .text(fp), .text(item.kind.rawValue), .text(item.sourceBundleID), .real(item.copiedAt.timeIntervalSince1970), .blob(try encoder.encode(item)), .text(search)])
                try db.exec("INSERT INTO clips_fts(id,body) VALUES (?,?)", [.text(id.uuidString), .text(search)])
            }
            if let c = cachedAssetBytes { cachedAssetBytes = c + bytes }; syncIndex(item); return item
        } catch { try? fm.removeItem(at: dir); throw error }
    }

    public func search(_ q: SearchQuery) throws -> [ClipItem] { try Task.checkCancellation(); try ensureIndex(); return index?.search(q) ?? [] }
    public func snapshot(_ q: SearchQuery) throws -> LibrarySnapshot { try Task.checkCancellation(); return LibrarySnapshot(items: try search(q), boards: try boards(), sources: try sources(), stats: try stats()) }
    public func pendingOCRItems(limit: Int = 32) throws -> [ClipItem] {
        try Task.checkCancellation(); guard limit > 0 else { return [] }
        var a = try fetchClips("WHERE kind='image' AND json_extract(CAST(metadata AS TEXT), '$.ocrState')='pending' ORDER BY json_extract(CAST(metadata AS TEXT), '$.createdAt'),id LIMIT ?", [.int(Int64(min(limit, 1_000)))])
        try hydrateBoards(&a); return a
    }
    public func item(id: UUID) throws -> ClipItem? { try Task.checkCancellation(); if let idx = index, idx.dataVersion == db.dataVersion(), let s = idx.idToSlot[id], let e = idx.entries[Int(s)] { return e.item }; return try dbItem(id: id) }
    public func records(for id: UUID) throws -> [ClipboardRecord] { try Task.checkCancellation(); guard try item(id: id) != nil else { throw RepositoryError.missingItem }; return try decoder.decode([ClipboardRecord].self, from: Data(contentsOf: resourceURL(for: payloadPath(id)))) }
    public func recordUse(id: UUID, at date: Date = Date()) throws {
        try Task.checkCancellation(); let ts = date.timeIntervalSince1970
        try db.exec("UPDATE clips SET last_used=MAX(COALESCE(last_used,?),?) WHERE id=?", [.real(ts), .real(ts), .text(id.uuidString)])
        guard db.changes() == 1 else { throw RepositoryError.missingItem }; index?.recordUse(id, at: date); index?.dataVersion = db.dataVersion()
    }
    public func updateTitle(id: UUID, title: String) throws { try mutateItem(id: id) { $0.title = title } }
    public func updateOCR(id: UUID, text: String, state: OCRState) throws { try mutateItem(id: id) { $0.ocrText = text; $0.ocrState = state } }

    public func createBoard(name: String, color: String) throws -> Pinboard {
        try Task.checkCancellation(); let pos = Int(try db.scalarInt("SELECT COALESCE(MAX(position),-1)+1 FROM boards")), b = Pinboard(name: name, color: color, position: pos)
        try db.exec("INSERT INTO boards(id,name,color,position) VALUES (?,?,?,?)", [.text(b.id.uuidString), .text(name), .text(color), .int(Int64(pos))]); index = nil; return b
    }
    public func boards() throws -> [Pinboard] {
        try Task.checkCancellation()
        return try db.query("SELECT b.id,b.name,b.color,b.position,COUNT(m.clip) FROM boards b LEFT JOIN memberships m ON m.board=b.id GROUP BY b.id ORDER BY b.position,b.name") { s in
            UUID(uuidString: SQLiteDB.text(s, 0)).map { Pinboard(id: $0, name: SQLiteDB.text(s, 1), color: SQLiteDB.text(s, 2), position: Int(SQLiteDB.int(s, 3)), count: Int(SQLiteDB.int(s, 4))) }
        }.compactMap { $0 }
    }
    public func updateBoard(_ b: Pinboard) throws { try Task.checkCancellation(); try db.exec("UPDATE boards SET name=?,color=?,position=? WHERE id=?", [.text(b.name), .text(b.color), .int(Int64(b.position)), .text(b.id.uuidString)]); index = nil }
    public func deleteBoard(id: UUID) throws { try Task.checkCancellation(); try db.exec("DELETE FROM boards WHERE id=?", [.text(id.uuidString)]); index = nil }
    private func addMemberships(_ ids: [UUID], boardID: UUID) throws {
        var pos = try db.scalarInt("SELECT COALESCE(MAX(position),-1)+1 FROM memberships WHERE board=?", [.text(boardID.uuidString)])
        for id in ids { try db.exec("INSERT OR IGNORE INTO memberships(clip,board,position) VALUES (?,?,?)", [.text(id.uuidString), .text(boardID.uuidString), .int(pos)]); pos += 1 }
    }
    public func setBoards(itemIDs: [UUID], boardIDs: [UUID]) throws { try Task.checkCancellation(); try db.transaction { for id in itemIDs { try db.exec("DELETE FROM memberships WHERE clip=?", [.text(id.uuidString)]) }; for b in Set(boardIDs) { try addMemberships(itemIDs, boardID: b) } }; index = nil }
    public func addToBoard(itemIDs: [UUID], boardID: UUID) throws { try Task.checkCancellation(); try db.transaction { try addMemberships(itemIDs, boardID: boardID) }; index = nil }
    public func removeFromBoard(itemIDs: [UUID], boardID: UUID) throws { try Task.checkCancellation(); try db.transaction { for id in itemIDs { try db.exec("DELETE FROM memberships WHERE clip=? AND board=?", [.text(id.uuidString), .text(boardID.uuidString)]) } }; index = nil }
    public func reorderItems(boardID: UUID, itemIDs: [UUID]) throws {
        try Task.checkCancellation(); try db.transaction {
            var seen = Set<UUID>(); let sup = itemIDs.filter { seen.insert($0).inserted }
            let rest = try db.query("SELECT clip FROM memberships WHERE board=? ORDER BY position", [.text(boardID.uuidString)], read: { UUID(uuidString: SQLiteDB.text($0, 0)) }).compactMap { $0 }.filter { !seen.contains($0) }
            for (p, id) in (sup + rest).enumerated() { try db.exec("UPDATE memberships SET position=? WHERE board=? AND clip=?", [.int(Int64(p)), .text(boardID.uuidString), .text(id.uuidString)]) }
        }; index = nil
    }

    public func delete(ids: [UUID]) throws {
        try Task.checkCancellation(); guard !ids.isEmpty else { return }
        try db.transaction { for id in ids { try db.exec("DELETE FROM clips_fts WHERE id=?", [.text(id.uuidString)]); try db.exec("DELETE FROM clips WHERE id=?", [.text(id.uuidString)]) } }
        for id in ids {
            index?.remove(id); let dir = resourceURL(for: "assets/\(id.uuidString)"); guard fm.fileExists(atPath: dir.path) else { continue }
            var rem: Int64 = 0; if cachedAssetBytes != nil { do { rem = try Self.directoryBytes(dir).0 } catch { cachedAssetBytes = nil } }
            do { try fm.removeItem(at: dir); if let b = cachedAssetBytes { cachedAssetBytes = max(0, b - rem) } } catch { cachedAssetBytes = nil }
        }
        index?.dataVersion = db.dataVersion()
    }
    private func unpinnedIDs(olderThan cutoff: Date?) throws -> [UUID] {
        try db.query("SELECT id FROM clips WHERE " + (cutoff == nil ? Self.unpinSQL : "\(Self.actSQL)<? AND \(Self.unpinSQL)"), cutoff.map { [.real($0.timeIntervalSince1970)] } ?? [], read: { UUID(uuidString: SQLiteDB.text($0, 0)) }).compactMap { $0 }
    }
    @discardableResult public func prune(retentionDays: Int, now: Date = Date()) throws -> Int { try prune(retentionInterval: Double(retentionDays) * 86400, now: now) }
    @discardableResult public func prune(retentionInterval: TimeInterval, now: Date = Date()) throws -> Int { try Task.checkCancellation(); return retentionInterval > 0 ? try prune(olderThan: now.addingTimeInterval(-retentionInterval)) : 0 }
    @discardableResult public func prune(olderThan cutoff: Date) throws -> Int { try Task.checkCancellation(); let ids = try unpinnedIDs(olderThan: cutoff); try delete(ids: ids); return ids.count }
    public func countUnpinned(olderThan cutoff: Date) throws -> Int { try Task.checkCancellation(); return Int(try db.scalarInt("SELECT COUNT(*) FROM clips WHERE \(Self.actSQL)<? AND \(Self.unpinSQL)", [.real(cutoff.timeIntervalSince1970)])) }
    public func nextExpirationDate(retentionInterval: TimeInterval) throws -> Date? { try Task.checkCancellation(); guard retentionInterval > 0, let t = try db.query("SELECT MIN(\(Self.actSQL)) FROM clips WHERE \(Self.unpinSQL)", read: { SQLiteDB.optDouble($0, 0) }).first ?? nil else { return nil }; return Date(timeIntervalSince1970: t + retentionInterval) }
    public func clearHistory(includePinned: Bool = false) throws { try Task.checkCancellation(); try delete(ids: includePinned ? try db.query("SELECT id FROM clips", read: { UUID(uuidString: SQLiteDB.text($0, 0)) }).compactMap { $0 } : try unpinnedIDs(olderThan: nil)) }
    public func sources() throws -> [SourceApplication] { try Task.checkCancellation(); return try db.query("SELECT source, json_extract(CAST(metadata AS TEXT), '$.sourceName') FROM clips GROUP BY source ORDER BY source") { SourceApplication(bundleID: SQLiteDB.text($0, 0), name: SQLiteDB.text($0, 1)) } }
    public func stats() throws -> StorageStats {
        try Task.checkCancellation(); let count = Int(try db.scalarInt("SELECT COUNT(*) FROM clips"))
        if cachedAssetBytes == nil { cachedAssetBytes = try Self.directoryBytes(root.appendingPathComponent("assets")).0 }
        var bytes = cachedAssetBytes ?? 0; let thumbs = root.appendingPathComponent("thumbnails"); if fm.fileExists(atPath: thumbs.path) { bytes += try Self.directoryBytes(thumbs).0 }
        for n in ["mica.sqlite", "mica.sqlite-wal", "mica.sqlite-shm", "settings.json"] { bytes += Self.fileBytes(root.appendingPathComponent(n)) }
        return StorageStats(itemCount: count, byteCount: bytes)
    }
    public func storageUsage(retentionDays: Int, now: Date = Date()) async throws -> StorageUsage { try await storageUsage(retentionInterval: Double(retentionDays) * 86400, now: now) }
    public func storageUsage(retentionInterval: TimeInterval, now: Date = Date()) async throws -> StorageUsage {
        struct Row: Sendable { var id: String; var pinned, expired: Bool }
        let cutoff = now.addingTimeInterval(-max(0, retentionInterval)).timeIntervalSince1970
        let rows = try db.query("SELECT id,\(Self.actSQL),EXISTS(SELECT 1 FROM memberships WHERE clip=clips.id) FROM clips") { Row(id: SQLiteDB.text($0, 0), pinned: SQLiteDB.int($0, 2) != 0, expired: retentionInterval > 0 && (SQLiteDB.optDouble($0, 1) ?? now.timeIntervalSince1970) < cutoff) }
        let dir = root, gen = libraryGeneration
        let work = Task.detached(priority: .utility) { () throws -> StorageUsage in
            var u = StorageUsage(itemCount: rows.count); let (content, buckets) = try Self.directoryBytes(dir.appendingPathComponent("assets"), bucketed: true); u.contentBytes = content
            let thumbs = dir.appendingPathComponent("thumbnails"); if FileManager.default.fileExists(atPath: thumbs.path) { u.thumbnailBytes = try Self.directoryBytes(thumbs).0 }
            for r in rows { try Task.checkCancellation(); if r.pinned { u.pinnedCount += 1; continue }; u.unpinnedCount += 1; let sz = buckets[r.id] ?? 0; u.unpinnedBytes += sz; if r.expired { u.expiredCount += 1; u.expiredBytes += sz } }; return u
        }
        var u = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
        try Task.checkCancellation(); guard gen == libraryGeneration else { throw RepositoryError.invalidData("The library changed while storage was being measured") }
        for n in ["mica.sqlite", "mica.sqlite-wal", "mica.sqlite-shm"] { u.databaseBytes += Self.fileBytes(root.appendingPathComponent(n)) }
        u.otherBytes = Self.fileBytes(root.appendingPathComponent("settings.json")); u.totalBytes = u.databaseBytes + u.contentBytes + u.thumbnailBytes + u.otherBytes; return u
    }
    public func cleanupHistory(scope: HistoryCleanupScope, retentionDays: Int, now: Date = Date()) async throws -> HistoryCleanupResult { try await cleanupHistory(scope: scope, retentionInterval: Double(retentionDays) * 86400, now: now) }
    public func cleanupHistory(scope: HistoryCleanupScope, retentionInterval: TimeInterval, now: Date = Date()) async throws -> HistoryCleanupResult {
        let before = try await storageUsage(retentionInterval: retentionInterval, now: now); try Task.checkCancellation()
        let ids: [UUID] = switch scope {
        case .expired: retentionInterval > 0 ? try unpinnedIDs(olderThan: now.addingTimeInterval(-retentionInterval)) : []
        case .olderThan(let c): try unpinnedIDs(olderThan: c)
        case .allUnpinned: try unpinnedIDs(olderThan: nil)
        case .everything: try db.query("SELECT id FROM clips", read: { UUID(uuidString: SQLiteDB.text($0, 0)) }).compactMap { $0 }
        }
        try delete(ids: ids); let live = Set(try db.query("SELECT id FROM clips", read: { SQLiteDB.text($0, 0) }))
        for c in try fm.contentsOfDirectory(at: resourceURL(for: "assets"), includingPropertiesForKeys: [.isSymbolicLinkKey]) where UUID(uuidString: c.lastPathComponent) != nil && !live.contains(c.lastPathComponent) { try fm.removeItem(at: c) }
        cachedAssetBytes = nil; try db.exec("PRAGMA wal_checkpoint(TRUNCATE)"); try db.exec("VACUUM"); try db.exec("PRAGMA wal_checkpoint(TRUNCATE)"); index = nil
        let after = try await storageUsage(retentionInterval: retentionInterval, now: now); return .init(removedCount: ids.count, freedBytes: max(0, before.totalBytes - after.totalBytes))
    }

    private nonisolated static func fileBytes(_ u: URL) -> Int64 { guard let v = try? u.resourceValues(forKeys: [.fileSizeKey, .isSymbolicLinkKey]), v.isSymbolicLink != true else { return 0 }; return Int64(v.fileSize ?? 0) }
    private nonisolated static func directoryBytes(_ dir: URL, bucketed: Bool = false) throws -> (Int64, [String: Int64]) {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey]
        let v: URLResourceValues; do { v = try dir.resourceValues(forKeys: keys) } catch where isMissingFile(error) { return (0, [:]) }
        if v.isSymbolicLink == true { return (0, [:]) }; if v.isRegularFile == true { return (Int64(v.fileSize ?? 0), [:]) }
        let prefix = bucketed ? dir.resolvingSymlinksInPath().path + "/" : ""; var total: Int64 = 0, buckets: [String: Int64] = [:]
        if let it = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: Array(keys)) {
            for case let u as URL in it {
                try Task.checkCancellation(); let cv: URLResourceValues; do { cv = try u.resourceValues(forKeys: keys) } catch where isMissingFile(error) { continue }
                if cv.isSymbolicLink == true || cv.isRegularFile != true { continue }; let sz = Int64(cv.fileSize ?? 0); total += sz
                if bucketed { let p = u.resolvingSymlinksInPath().path; if p.hasPrefix(prefix), let sl = p.dropFirst(prefix.count).firstIndex(of: "/") { buckets[String(p.dropFirst(prefix.count)[..<sl]), default: 0] += sz } }
            }
        }
        return (total, buckets)
    }
    private nonisolated static func isMissingFile(_ e: Error) -> Bool { let n = e as NSError; return (n.domain == NSCocoaErrorDomain && [NSFileNoSuchFileError, NSFileReadNoSuchFileError].contains(n.code)) || (n.domain == NSPOSIXErrorDomain && n.code == Int(ENOENT)) }
    public func loadSettings() throws -> MicaSettings { try Task.checkCancellation(); let u = root.appendingPathComponent("settings.json"); return fm.fileExists(atPath: u.path) ? try decoder.decode(MicaSettings.self, from: Data(contentsOf: u)) : MicaSettings() }
    public func saveSettings(_ s: MicaSettings) throws { try Task.checkCancellation(); try encoder.encode(s).write(to: root.appendingPathComponent("settings.json"), options: .atomic) }

    public func archiveFiles(itemID: UUID) async throws {
        struct Asset: Sendable { let ref: FileReference; let src, staged: URL; let rel: String }
        try Task.checkCancellation(); guard let orig = try item(id: itemID) else { throw RepositoryError.missingItem }
        let gen = libraryGeneration, staging = root.deletingLastPathComponent().appendingPathComponent(".mica-archive-\(UUID().uuidString)")
        let assets: [Asset] = try orig.files.filter { $0.archivedPath == nil }.map { ref in
            guard let src = resolvedFileURL(ref) else { throw RepositoryError.missingFile(ref.name) }
            let rel = "assets/\(itemID.uuidString)/files/\(ref.id.uuidString)/\(src.lastPathComponent)"; guard Self.isSafePath(rel) else { throw RepositoryError.unsafePath }
            return .init(ref: ref, src: src, staged: staging.appendingPathComponent(ref.id.uuidString), rel: rel)
        }
        guard !assets.isEmpty else { return }
        try fm.createDirectory(at: staging, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]); defer { try? fm.removeItem(at: staging) }
        let copy = Task.detached(priority: .utility) { () throws -> Int64 in var b: Int64 = 0; for a in assets { try Task.checkCancellation(); try Self.assertNoLinks(a.src); try FileManager.default.copyItem(at: a.src, to: a.staged); b += try Self.directoryBytes(a.staged).0 }; return b }
        let added = try await withTaskCancellationHandler { try await copy.value } onCancel: { copy.cancel() }
        try Task.checkCancellation(); guard gen == libraryGeneration else { throw RepositoryError.invalidData("The library changed while files were being archived") }
        guard var cur = try item(id: itemID) else { throw RepositoryError.missingItem }
        for a in assets { guard let r = cur.files.first(where: { $0.id == a.ref.id }), r.originalPath == a.ref.originalPath, r.archivedPath == nil else { throw RepositoryError.invalidData("A file reference changed while it was being archived") } }
        var moved: [URL] = []
        do {
            for a in assets { let dst = resourceURL(for: a.rel); try fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true); try fm.moveItem(at: a.staged, to: dst); moved.append(dst); if let i = cur.files.firstIndex(where: { $0.id == a.ref.id }) { cur.files[i].archivedPath = a.rel } }
            try Task.checkCancellation(); try db.transaction { try save(cur) }; if let b = cachedAssetBytes { cachedAssetBytes = b + added }; syncIndex(cur)
        } catch { moved.forEach { try? fm.removeItem(at: $0) }; throw error }
    }
    public func relocateFile(itemID: UUID, fileID: UUID, url: URL) throws {
        try mutateItem(id: itemID) { cur in
            guard let i = cur.files.firstIndex(where: { $0.id == fileID }) else { throw RepositoryError.missingItem }; guard fm.fileExists(atPath: url.path) else { throw RepositoryError.missingFile(url.lastPathComponent) }
            cur.files[i].originalPath = url.path; cur.files[i].name = url.lastPathComponent; cur.files[i].bookmark = try? url.bookmarkData(options: [.minimalBookmark], includingResourceValuesForKeys: nil, relativeTo: nil)
        }
    }
    private func assertDisjoint(_ url: URL) throws -> URL { let u = url.standardizedFileURL.resolvingSymlinksInPath(); guard u != root, !u.path.hasPrefix(root.path + "/"), !root.path.hasPrefix(u.path + "/") else { throw RepositoryError.unsafePath }; return u }
    private nonisolated static func assertNoLinks(_ url: URL) throws {
        let keys: Set<URLResourceKey> = [.isSymbolicLinkKey, .isDirectoryKey, .isRegularFileKey]
        func chk(_ u: URL) throws -> URLResourceValues { let v = try u.resourceValues(forKeys: keys); if v.isSymbolicLink == true || (v.isDirectory != true && v.isRegularFile != true) { throw RepositoryError.unsafePath }; return v }
        if try chk(url).isDirectory == true, let it = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys)) { for case let c as URL in it { _ = try chk(c) } }
    }
    private nonisolated static func fileMap(_ dir: URL) throws -> [String: String] {
        try assertNoLinks(dir); var map: [String: String] = [:]; guard let it = FileManager.default.enumerator(atPath: dir.path) else { throw RepositoryError.incompatibleBackup }
        for case let rel as String in it {
            try Task.checkCancellation(); guard isSafePath(rel) else { throw RepositoryError.unsafePath }; let u = dir.appendingPathComponent(rel)
            if try u.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true, rel != "manifest.json" {
                let h = try FileHandle(forReadingFrom: u); defer { try? h.close() }; var sha = SHA256(); while let d = try h.read(upToCount: 1024 * 1024), !d.isEmpty { sha.update(data: d) }; map[rel] = hex(sha.finalize())
            }
        }
        return map
    }
    public func exportBackup(to url: URL) throws {
        try Task.checkCancellation(); let dst = try assertDisjoint(url), st = dst.deletingLastPathComponent().appendingPathComponent(".mica-backup-\(UUID().uuidString)")
        try fm.createDirectory(at: st, withIntermediateDirectories: true); defer { try? fm.removeItem(at: st) }
        try db.copy(to: st.appendingPathComponent("mica.sqlite")); try encoder.encode(loadSettings()).write(to: st.appendingPathComponent("settings.json"), options: .atomic)
        let assets = root.appendingPathComponent("assets"); try Self.assertNoLinks(assets); try fm.copyItem(at: assets, to: st.appendingPathComponent("assets"))
        try encoder.encode(BackupManifest(version: 1, createdAt: Date(), files: try Self.fileMap(st))).write(to: st.appendingPathComponent("manifest.json"), options: .atomic); try Task.checkCancellation()
        if fm.fileExists(atPath: dst.path) {
            let old = dst.deletingLastPathComponent().appendingPathComponent(".mica-old-backup-\(UUID().uuidString)"); try fm.moveItem(at: dst, to: old)
            do { try fm.moveItem(at: st, to: dst); try? fm.removeItem(at: old) } catch { try? fm.moveItem(at: old, to: dst); throw error }
        } else { try fm.moveItem(at: st, to: dst) }
    }
    private func validateBackup(_ dir: URL) throws {
        try Self.assertNoLinks(dir)
        guard let md = try? Data(contentsOf: dir.appendingPathComponent("manifest.json")), md.count < 32 * 1024 * 1024, let m = try? decoder.decode(BackupManifest.self, from: md), m.version == 1,
              m.files.keys.allSatisfy({ Self.isSafePath($0) && ($0 == "mica.sqlite" || $0 == "settings.json" || $0.hasPrefix("assets/")) }),
              m.files["mica.sqlite"] != nil, m.files["settings.json"] != nil, try Self.fileMap(dir) == m.files else { throw RepositoryError.incompatibleBackup }
        _ = try decoder.decode(MicaSettings.self, from: Data(contentsOf: dir.appendingPathComponent("settings.json")))
        let chk = try SQLiteDB(url: dir.appendingPathComponent("mica.sqlite"), readOnly: true); defer { chk.close() }
        let ver = try chk.scalarInt("PRAGMA user_version")
        guard try chk.scalarText("PRAGMA quick_check") == "ok", (1...2).contains(ver), try chk.query("PRAGMA foreign_key_check", read: { _ in 1 }).isEmpty else { throw RepositoryError.incompatibleBackup }
        for q in (ver == 2 ? ["SELECT last_used FROM clips LIMIT 1"] : []) + ["SELECT id,body FROM clips_fts LIMIT 1", "SELECT id,name,color,position FROM boards LIMIT 1"] { _ = try chk.query(q, read: { _ in 1 }) }
        for (idStr, meta) in try chk.query("SELECT id,metadata FROM clips", read: { (SQLiteDB.text($0, 0), SQLiteDB.blob($0, 1)) }) {
            let item = try decodeItem(meta, lastUsed: nil); guard idStr == item.id.uuidString else { throw RepositoryError.incompatibleBackup }
            for p in [payloadPath(item.id)] + [item.previewPath].compactMap({ $0 }) + item.files.compactMap(\.archivedPath) { guard Self.isSafePath(p), p.hasPrefix("assets/\(item.id.uuidString)/"), fm.fileExists(atPath: dir.appendingPathComponent(p).path) else { throw RepositoryError.incompatibleBackup } }
            _ = try decoder.decode([ClipboardRecord].self, from: Data(contentsOf: dir.appendingPathComponent(payloadPath(item.id))))
        }
    }
    public func restoreBackup(from url: URL) throws -> URL {
        try Task.checkCancellation(); let src = try assertDisjoint(url), parent = root.deletingLastPathComponent(), st = parent.appendingPathComponent(".mica-restore-\(UUID().uuidString)")
        try Self.assertNoLinks(src); try fm.copyItem(at: src, to: st); defer { try? fm.removeItem(at: st) }; try validateBackup(st); try Task.checkCancellation()
        let rollback = parent.appendingPathComponent("Mica-before-restore-\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString.prefix(8)).micabackup")
        try exportBackup(to: rollback); let prev = parent.appendingPathComponent(".mica-previous-\(UUID().uuidString)")
        try db.exec("PRAGMA wal_checkpoint(TRUNCATE)"); libraryGeneration += 1; index = nil; db.close()
        do {
            try fm.moveItem(at: root, to: prev)
            do { try fm.moveItem(at: st, to: root) } catch { try fm.moveItem(at: prev, to: root); throw error }
            db = try SQLiteDB(url: root.appendingPathComponent("mica.sqlite")); try db.migrate(); cachedAssetBytes = nil
            try? fm.removeItem(at: root.appendingPathComponent("manifest.json")); try? fm.removeItem(at: prev); try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path); return rollback
        } catch {
            if fm.fileExists(atPath: prev.path) { try? fm.removeItem(at: root); try? fm.moveItem(at: prev, to: root) }; db = try SQLiteDB(url: root.appendingPathComponent("mica.sqlite")); throw error
        }
    }
}
