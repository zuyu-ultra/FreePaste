import Foundation
import CryptoKit
import CSQLite
import UniformTypeIdentifiers

public enum RepositoryError: LocalizedError, Sendable {
    case database(String), invalidData(String), missingItem, missingFile(String), unsafePath, incompatibleBackup
    public var errorDescription: String? {
        switch self {
        case .database(let message): "Database: \(message)"
        case .invalidData(let message): "Invalid data: \(message)"
        case .missingItem: "This item no longer exists."
        case .missingFile(let name): "File unavailable: \(name)"
        case .unsafePath: "Unsafe resource path or symbolic link."
        case .incompatibleBackup: "This backup is damaged or was created by an incompatible version of FreePaste."
        }
    }
}

private enum SQLValue {
    case text(String), integer(Int64), real(Double), blob(Data), null
    var string: String { if case .text(let v) = self { return v }; return "" }
    var int: Int64 { if case .integer(let v) = self { return v }; return 0 }
    var double: Double? {
        switch self { case .real(let value): value; case .integer(let value): Double(value); default: nil }
    }
    var data: Data { if case .blob(let v) = self { return v }; return Data() }
}

// Instances are confined to MicaRepository. Sendable also permits actor teardown.
private final class Database: @unchecked Sendable {
    private(set) var handle: OpaquePointer?
    init(url: URL, readOnly: Bool = false) throws {
        let flags = readOnly ? SQLITE_OPEN_READONLY : SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE
        guard sqlite3_open_v2(url.path, &handle, flags | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "Cannot open database"
            if let handle { sqlite3_close(handle) }; handle = nil
            throw RepositoryError.database(message)
        }
        sqlite3_busy_timeout(handle, 5000)
        if !readOnly {
            try execute("PRAGMA journal_mode=WAL")
            try execute("PRAGMA foreign_keys=ON")
            try execute("PRAGMA synchronous=NORMAL")
        }
    }
    deinit { if let handle { sqlite3_close(handle) } }
    func close() { if let handle { sqlite3_close(handle) }; handle = nil }
    private func prepare(_ sql: String, _ bindings: [SQLValue]) throws -> OpaquePointer {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw RepositoryError.database(handle.map { String(cString: sqlite3_errmsg($0)) } ?? "Database closed")
        }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (offset, value) in bindings.enumerated() {
            let index = Int32(offset + 1)
            let result: Int32
            switch value {
            case .text(let text): result = sqlite3_bind_text(statement, index, text, -1, transient)
            case .integer(let value): result = sqlite3_bind_int64(statement, index, value)
            case .real(let value): result = sqlite3_bind_double(statement, index, value)
            case .blob(let data): result = data.withUnsafeBytes { sqlite3_bind_blob(statement, index, $0.baseAddress, Int32(data.count), transient) }
            case .null: result = sqlite3_bind_null(statement, index)
            }
            guard result == SQLITE_OK else { sqlite3_finalize(statement); throw RepositoryError.database("Parameter binding failed") }
        }
        return statement
    }
    func execute(_ sql: String, _ bindings: [SQLValue] = []) throws {
        let statement = try prepare(sql, bindings); defer { sqlite3_finalize(statement) }
        let result = sqlite3_step(statement)
        guard result == SQLITE_DONE || result == SQLITE_ROW else { throw RepositoryError.database(String(cString: sqlite3_errmsg(handle))) }
    }
    func rows(_ sql: String, _ bindings: [SQLValue] = []) throws -> [[String: SQLValue]] {
        let statement = try prepare(sql, bindings); defer { sqlite3_finalize(statement) }
        var rows: [[String: SQLValue]] = []
        while true {
            let result = sqlite3_step(statement)
            if result == SQLITE_DONE { break }
            guard result == SQLITE_ROW else { throw RepositoryError.database(String(cString: sqlite3_errmsg(handle))) }
            var row: [String: SQLValue] = [:]
            for column in 0..<sqlite3_column_count(statement) {
                let key = String(cString: sqlite3_column_name(statement, column))
                switch sqlite3_column_type(statement, column) {
                case SQLITE_TEXT: row[key] = .text(String(cString: sqlite3_column_text(statement, column)))
                case SQLITE_INTEGER: row[key] = .integer(sqlite3_column_int64(statement, column))
                case SQLITE_FLOAT: row[key] = .real(sqlite3_column_double(statement, column))
                case SQLITE_BLOB:
                    let count = Int(sqlite3_column_bytes(statement, column))
                    row[key] = sqlite3_column_blob(statement, column).map { .blob(Data(bytes: $0, count: count)) } ?? .blob(Data())
                default: row[key] = .null
                }
            }
            rows.append(row)
        }
        return rows
    }
    func transaction<T>(_ work: () throws -> T) throws -> T {
        try execute("BEGIN IMMEDIATE")
        do { let result = try work(); try execute("COMMIT"); return result }
        catch { try? execute("ROLLBACK"); throw error }
    }
    func copy(to url: URL) throws {
        let destination = try Database(url: url)
        guard let backup = sqlite3_backup_init(destination.handle, "main", handle, "main") else { throw RepositoryError.database("Cannot begin backup") }
        let result = sqlite3_backup_step(backup, -1)
        let finish = sqlite3_backup_finish(backup)
        guard result == SQLITE_DONE, finish == SQLITE_OK else { throw RepositoryError.database("Cannot complete backup") }
        try destination.execute("PRAGMA wal_checkpoint(TRUNCATE)")
        try destination.execute("PRAGMA journal_mode=DELETE")
        destination.close()
        // macOS SQLite may keep empty persistent WAL sidecars after close. The
        // checkpoint above has merged all pages into the standalone database.
        for suffix in ["-wal", "-shm"] {
            let sidecar = URL(fileURLWithPath: url.path + suffix)
            if FileManager.default.fileExists(atPath: sidecar.path) { try FileManager.default.removeItem(at: sidecar) }
        }
    }
    func migrate() throws {
        let version = try rows("PRAGMA user_version").first?["user_version"]?.int ?? 0
        guard version <= 2 else { throw RepositoryError.invalidData("Database belongs to a newer FreePaste version") }
        if version == 0 {
            try transaction {
                try execute("CREATE TABLE clips (id TEXT PRIMARY KEY, fingerprint TEXT UNIQUE NOT NULL, kind TEXT NOT NULL, source TEXT NOT NULL, copied REAL NOT NULL, metadata BLOB NOT NULL, search_text TEXT NOT NULL)")
                try execute("CREATE INDEX clips_copied ON clips(copied DESC)")
                try execute("CREATE INDEX clips_source ON clips(source)")
                try execute("CREATE VIRTUAL TABLE clips_fts USING fts5(id UNINDEXED, body, tokenize='trigram')")
                try execute("CREATE TABLE boards (id TEXT PRIMARY KEY, name TEXT NOT NULL, color TEXT NOT NULL, position INTEGER NOT NULL)")
                try execute("CREATE TABLE memberships (clip TEXT NOT NULL REFERENCES clips(id) ON DELETE CASCADE, board TEXT NOT NULL REFERENCES boards(id) ON DELETE CASCADE, position INTEGER NOT NULL, PRIMARY KEY(clip,board))")
                try execute("CREATE INDEX memberships_board ON memberships(board,position)")
                try execute("PRAGMA user_version=1")
            }
        }
        if version < 2 {
            try transaction {
                // Usage has its own timestamp: reusing a clip must not rewrite
                // when or where it was originally copied.
                try execute("ALTER TABLE clips ADD COLUMN last_used REAL")
                try execute("CREATE INDEX clips_recent ON clips(MAX(copied,COALESCE(last_used,copied)) DESC,id)")
                try execute("PRAGMA user_version=2")
            }
        }
        // This derived index is compatible with existing version-1 libraries and
        // backups. It keeps startup OCR batches independent of library size.
        try execute("CREATE INDEX IF NOT EXISTS clips_pending_ocr ON clips(json_extract(CAST(metadata AS TEXT), '$.createdAt'), id) WHERE kind='image' AND json_extract(CAST(metadata AS TEXT), '$.ocrState')='pending'")
    }
}

private struct BackupManifest: Codable {
    var version: Int
    var createdAt: Date
    var files: [String: String]
}

public actor MicaRepository {
    public nonisolated let root: URL
    private var db: Database
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    private let fm = FileManager.default
    private var cachedAssetBytes: Int64?
    private var libraryGeneration = 0

    public init(root: URL) throws {
        self.root = root.standardizedFileURL.resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: self.root.appendingPathComponent("assets"), withIntermediateDirectories: true)
        self.db = try Database(url: self.root.appendingPathComponent("mica.sqlite"))
        try self.db.migrate()
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: self.root.path)
    }

    public nonisolated func resourceURL(for path: String) -> URL {
        guard Self.isSafePath(path) else { return root.appendingPathComponent(".invalid-resource") }
        let candidate = root.appendingPathComponent(path).standardizedFileURL
        // Resolve existing links, including any parent symlink, before allowing access.
        let resolvedRoot = root.resolvingSymlinksInPath().path + "/"
        guard candidate.resolvingSymlinksInPath().path.hasPrefix(resolvedRoot) else { return root.appendingPathComponent(".invalid-resource") }
        return candidate
    }
    private nonisolated static func isSafePath(_ path: String) -> Bool {
        !path.isEmpty && !path.hasPrefix("/") && !path.contains("\\") && !path.contains("\0") && !path.split(separator: "/", omittingEmptySubsequences: false).contains(where: { $0 == ".." || $0 == "." || $0.isEmpty })
    }
    public nonisolated func resolvedFileURL(_ ref: FileReference) -> URL? {
        if let archived = ref.archivedPath {
            let url = resourceURL(for: archived)
            if FileManager.default.fileExists(atPath: url.path) { return url }
        }
        if let bookmark = ref.bookmark {
            var stale = false
            if let url = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting], relativeTo: nil, bookmarkDataIsStale: &stale), FileManager.default.fileExists(atPath: url.path) { return url }
        }
        let original = URL(fileURLWithPath: ref.originalPath)
        return FileManager.default.fileExists(atPath: original.path) ? original : nil
    }
    private func payloadPath(_ id: UUID) -> String { "assets/\(id.uuidString)/records.json" }
    private func encode(_ item: ClipItem) throws -> Data { try encoder.encode(item) }
    private func decode(_ row: [String: SQLValue]) throws -> ClipItem {
        guard let data = row["metadata"]?.data else { throw RepositoryError.invalidData("Missing item") }
        var item = try decoder.decode(ClipItem.self, from: data)
        // Usage is updated without rewriting large metadata blobs. The indexed
        // column is authoritative even when an older metadata snapshot is saved.
        item.lastUsedAt = row["last_used"]?.double.map { Date(timeIntervalSince1970: $0) }
        return item
    }
    private func indexedText(_ item: ClipItem) -> String {
        [item.title, item.text, item.ocrText, item.sourceName, item.sourceBundleID, item.files.map(\.name).joined(separator: " ")].joined(separator: "\n")
    }
    private func save(_ item: ClipItem) throws {
        let search = indexedText(item)
        try db.execute("UPDATE clips SET kind=?,source=?,copied=?,metadata=?,search_text=? WHERE id=?", [.text(item.kind.rawValue), .text(item.sourceBundleID), .real(item.copiedAt.timeIntervalSince1970), .blob(try encode(item)), .text(search), .text(item.id.uuidString)])
        try db.execute("DELETE FROM clips_fts WHERE id=?", [.text(item.id.uuidString)])
        try db.execute("INSERT INTO clips_fts(id,body) VALUES (?,?)", [.text(item.id.uuidString), .text(search)])
    }
    private nonisolated static func fingerprint(_ draft: ClipDraft) -> String {
        var hash = SHA256()
        func add(_ data: Data) {
            var size = UInt64(data.count).bigEndian
            withUnsafeBytes(of: &size) { hash.update(data: Data($0)) }
            hash.update(data: data)
        }
        add(Data(draft.kind.rawValue.utf8))
        let plainTypes = ["public.utf8-plain-text", "NSStringPboardType", "public.plain-text",
                          "public.utf16-external-plain-text", "public.utf16-plain-text"]
        let bookkeepingTypes: Set<String> = ["org.nspasteboard.source", "org.nspasteboard.AutoGeneratedType",
                                              "org.nspasteboard.TransientType", "org.nspasteboard.ConcealedType",
                                              "org.chromium.internal.source-rfh-token", "org.chromium.source-url"]
        let plainAliases: Set<String> = ["public.text", "com.apple.traditional-mac-plain-text", "com.trolltech.anymime.text--plain"]
        let qtEmptyFormats: Set<String> = ["com.trolltech.anymime.WeChat_RichEdit_Format", "com.trolltech.anymime.QQ_Unicode_RichEdit_Format"]
        let richTypes: Set<String> = ["public.rtf", "public.rtfd", "com.apple.flat-rtfd", "public.html",
                                     "NeXT Rich Text Format v1.0 pasteboard type", "Apple HTML pasteboard type"]
        let aliases = ["NeXT Rich Text Format v1.0 pasteboard type": "public.rtf",
                       "Apple HTML pasteboard type": "public.html", "NSURLPboardType": "public.url"]
        // Clipboard providers may advertise the same representations in a new
        // order, or provide a different plain-text encoding on a second copy.
        // Record order remains meaningful (for example, a selection of files).
        for record in draft.records {
            add(Data("record".utf8))
            var values = Set<ClipboardRepresentation>()
            let hasContent = record.representations.contains { !bookkeepingTypes.contains($0.type) }
            let knownUTF8 = plainTypes.filter { !$0.contains("utf16") }.compactMap { name in
                record.representations.first { $0.type == name }.flatMap { String(data: $0.data, encoding: .utf8) }
            }.first
            let isPlainOnly = draft.kind == .text && knownUTF8 != nil && !record.representations.contains { richTypes.contains($0.type) }
            for representation in record.representations {
                if hasContent && bookkeepingTypes.contains(representation.type) { continue }
                if isPlainOnly {
                    // Qt advertises empty RichEdit capabilities and a changing
                    // numeric routing ID alongside ordinary text. They carry no
                    // payload to paste. Unknown or nonempty private data stays.
                    if representation.data.isEmpty {
                        let tagNames = UTType(representation.type)?.tags.first { $0.key.rawValue == "com.apple.nspboard-type" }?.value ?? []
                        if qtEmptyFormats.contains(representation.type) || tagNames.contains(where: qtEmptyFormats.contains) { continue }
                    }
                    if representation.type == "com.trolltech.anymime.x-application-mimetype-xwechat",
                       representation.data.count == 10, representation.data.allSatisfy({ (48...57).contains($0) }) { continue }
                }
                if plainAliases.contains(representation.type), let knownUTF8,
                   representation.data == Data(knownUTF8.utf8) {
                    values.insert(.init(type: "public.utf8-plain-text", data: Data(knownUTF8.utf8)))
                } else if plainTypes.contains(representation.type) {
                    var text: String?
                    if representation.type.contains("utf16") {
                        let hasBOM = representation.data.starts(with: [0xFF, 0xFE]) || representation.data.starts(with: [0xFE, 0xFF])
                        if !hasBOM, let knownUTF8 {
                            // Qt's native UTF-16 is often BOM-less little-endian;
                            // Foundation's generic UTF-16 decoder assumes big-endian.
                            // Match the explicit UTF-8 representation before falling
                            // back, so different text never gets silently equated.
                            text = [String.Encoding.utf16LittleEndian, .utf16BigEndian]
                                .compactMap { String(data: representation.data, encoding: $0) }.first { $0 == knownUTF8 }
                        }
                        if text == nil { text = String(data: representation.data, encoding: .utf16) }
                    } else { text = String(data: representation.data, encoding: .utf8) }
                    if let text { values.insert(.init(type: "public.utf8-plain-text", data: Data(text.utf8))) }
                    else { values.insert(representation) }
                } else {
                    // Keep unknown/private content formats and the actual RTF /
                    // HTML bytes. Equal visible text can have different formatting.
                    values.insert(.init(type: aliases[representation.type] ?? representation.type, data: representation.data))
                }
            }
            for representation in values.sorted(by: {
                $0.type == $1.type ? $0.data.lexicographicallyPrecedes($1.data) : $0.type < $1.type
            }) {
                add(Data(representation.type.utf8)); add(representation.data)
            }
        }
        if draft.records.isEmpty {
            add(Data(draft.text.utf8))
            if let image = draft.imageData { add(image) }
            for file in draft.files { add(Data(file.originalPath.utf8)) }
        }
        return "v3:" + hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Upgrade pre-canonical fingerprints once, without reading payloads on the
    /// main actor or on subsequent launches. Existing backups need no rewrite.
    @discardableResult
    public func consolidateDuplicates() async throws -> Int {
        struct Candidate: Sendable {
            var id: UUID
            var oldFingerprint: String
            var item: ClipItem
        }
        let candidates = try db.rows("SELECT metadata,last_used FROM clips WHERE fingerprint NOT LIKE 'v3:%'").map(decode).map {
            Candidate(id: $0.id, oldFingerprint: $0.fingerprint, item: $0)
        }
        guard !candidates.isEmpty else { return 0 }
        let generation = libraryGeneration
        let directory = root
        let work = Task.detached(priority: .utility) { () throws -> [(Candidate, String)] in
            let decoder = JSONDecoder()
            var result: [(Candidate, String)] = []
            for candidate in candidates {
                try Task.checkCancellation()
                let path = "assets/\(candidate.id.uuidString)/records.json"
                let url = directory.appendingPathComponent(path)
                // A missing payload must not turn a damaged entry into an empty
                // duplicate. Leave it intact so the normal missing-file UI works.
                guard url.resolvingSymlinksInPath().path.hasPrefix(directory.path + "/"),
                      let payload = try? Data(contentsOf: url),
                      let records = try? decoder.decode([ClipboardRecord].self, from: payload) else { continue }
                let item = candidate.item
                let image: Data?
                if records.isEmpty, let path = item.previewPath, Self.isSafePath(path) {
                    let imageURL = directory.appendingPathComponent(path)
                    image = imageURL.resolvingSymlinksInPath().path.hasPrefix(directory.path + "/") ? try? Data(contentsOf: imageURL) : nil
                } else { image = nil }
                let draft = ClipDraft(kind: item.kind, title: item.title, text: item.text,
                    records: records, files: item.files, imageData: image, colorHex: item.colorHex)
                result.append((candidate, Self.fingerprint(draft)))
            }
            return result
        }
        let hashes = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
        try Task.checkCancellation()
        guard generation == libraryGeneration else { return 0 }
        var removed = 0
        for (candidate, canonical) in hashes {
            try Task.checkCancellation()
            guard var current = try item(id: candidate.id), current.fingerprint == candidate.oldFingerprint else { continue }
            if let row = try db.rows("SELECT metadata,last_used FROM clips WHERE fingerprint=? AND id!=?", [.text(canonical), .text(current.id.uuidString)]).first {
                let other = try decode(row)
                try mergeDuplicate(current, into: other)
                removed += 1
            } else {
                current.fingerprint = canonical
                try db.transaction {
                    try db.execute("UPDATE clips SET fingerprint=? WHERE id=?", [.text(canonical), .text(current.id.uuidString)])
                    try save(current)
                }
            }
        }
        return removed
    }

    private func mergeDuplicate(_ duplicate: ClipItem, into original: ClipItem) throws {
        guard var keeper = try item(id: original.id), let duplicate = try item(id: duplicate.id) else { return }
        let latest = duplicate.copiedAt > keeper.copiedAt ? duplicate : keeper
        keeper.copiedAt = latest.copiedAt; keeper.sourceBundleID = latest.sourceBundleID; keeper.sourceName = latest.sourceName
        keeper.createdAt = min(keeper.createdAt, duplicate.createdAt)
        let used = [keeper.lastUsedAt, duplicate.lastUsedAt].compactMap { $0 }.max()
        keeper.lastUsedAt = used
        // A deliberately named or pinned version carries the user's curation.
        func hasCustomTitle(_ item: ClipItem) -> Bool {
            if item.kind == .file, item.files.count == 1, item.title == item.files.first?.name { return false }
            return item.title != String(item.text.prefix(80))
        }
        let keeperHasCustomTitle = hasCustomTitle(keeper)
        let duplicateHasCustomTitle = hasCustomTitle(duplicate)
        if (!keeperHasCustomTitle && duplicateHasCustomTitle) || (keeper.boardIDs.isEmpty && !duplicate.boardIDs.isEmpty) {
            keeper.title = duplicate.title
        }
        if keeper.ocrText.isEmpty && !duplicate.ocrText.isEmpty { keeper.ocrText = duplicate.ocrText; keeper.ocrState = duplicate.ocrState }
        var copied: [URL] = []
        do {
            for ref in duplicate.files where ref.archivedPath != nil {
                guard let index = keeper.files.firstIndex(where: { $0.originalPath == ref.originalPath }),
                      keeper.files[index].archivedPath == nil, let archived = ref.archivedPath else { continue }
                let source = resourceURL(for: archived)
                let relative = "assets/\(keeper.id.uuidString)/files/\(UUID().uuidString)/\(source.lastPathComponent)"
                let destination = resourceURL(for: relative)
                try Self.assertNoLinks(source)
                try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fm.copyItem(at: source, to: destination); copied.append(destination)
                keeper.files[index].archivedPath = relative
            }
            try db.transaction {
                try save(keeper)
                try db.execute("UPDATE clips SET last_used=? WHERE id=?", [used.map { .real($0.timeIntervalSince1970) } ?? .null, .text(keeper.id.uuidString)])
                try db.execute("INSERT OR IGNORE INTO memberships(clip,board,position) SELECT ?,board,position FROM memberships WHERE clip=?", [.text(keeper.id.uuidString), .text(duplicate.id.uuidString)])
                try db.execute("DELETE FROM clips_fts WHERE id=?", [.text(duplicate.id.uuidString)])
                try db.execute("DELETE FROM clips WHERE id=?", [.text(duplicate.id.uuidString)])
            }
        } catch { for url in copied { try? fm.removeItem(at: url) }; throw error }
        try? fm.removeItem(at: resourceURL(for: "assets/\(duplicate.id.uuidString)"))
        cachedAssetBytes = nil
    }

    public func upsert(_ draft: ClipDraft) throws -> ClipItem {
        try Task.checkCancellation()
        let fingerprint = Self.fingerprint(draft)
        if let existing = try db.rows("SELECT metadata,last_used FROM clips WHERE fingerprint=?", [.text(fingerprint)]).first {
            var item = try decode(existing)
            item.copiedAt = draft.copiedAt; item.sourceBundleID = draft.sourceBundleID; item.sourceName = draft.sourceName
            try db.transaction { try save(item) }
            return try self.item(id: item.id) ?? item
        }
        let id = UUID()
        let directory = resourceURL(for: "assets/\(id.uuidString)")
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        do {
            let payload = try encoder.encode(draft.records)
            try payload.write(to: resourceURL(for: payloadPath(id)), options: .atomic)
            var previewPath: String?
            if let imageData = draft.imageData {
                previewPath = "assets/\(id.uuidString)/image"
                try imageData.write(to: resourceURL(for: previewPath!), options: .atomic)
            }
            let item = ClipItem(id: id, kind: draft.kind, title: draft.title, text: draft.text, sourceBundleID: draft.sourceBundleID, sourceName: draft.sourceName, createdAt: draft.copiedAt, copiedAt: draft.copiedAt, fingerprint: fingerprint, previewPath: previewPath, colorHex: draft.colorHex, byteCount: Int64(payload.count + (draft.imageData?.count ?? 0)), ocrState: draft.kind == .image ? .pending : .none, files: draft.files)
            let search = indexedText(item)
            try Task.checkCancellation()
            try db.transaction {
                try db.execute("INSERT INTO clips(id,fingerprint,kind,source,copied,metadata,search_text) VALUES (?,?,?,?,?,?,?)", [.text(id.uuidString), .text(fingerprint), .text(item.kind.rawValue), .text(item.sourceBundleID), .real(item.copiedAt.timeIntervalSince1970), .blob(try encode(item)), .text(search)])
                try db.execute("INSERT INTO clips_fts(id,body) VALUES (?,?)", [.text(id.uuidString), .text(search)])
            }
            if let bytes = cachedAssetBytes { cachedAssetBytes = bytes + Int64(payload.count + (draft.imageData?.count ?? 0)) }
            return item
        } catch { try? fm.removeItem(at: directory); throw error }
    }

    public func search(_ query: SearchQuery) throws -> [ClipItem] {
        try Task.checkCancellation()
        var clauses: [String] = []; var bindings: [SQLValue] = []
        let text = query.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty {
            // A single quoted FTS phrase makes all user punctuation literal. Two-character
            // queries use escaped LIKE, since trigram indexes cannot answer them.
            if text.unicodeScalars.count >= 3 {
                clauses.append("c.id IN (SELECT id FROM clips_fts WHERE clips_fts MATCH ?)")
                bindings.append(.text("\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""))
            } else {
                clauses.append("c.search_text LIKE ? ESCAPE '\\'")
                let escaped = text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "%", with: "\\%").replacingOccurrences(of: "_", with: "\\_")
                bindings.append(.text("%" + escaped + "%"))
            }
        }
        if let kind = query.kind { clauses.append("c.kind=?"); bindings.append(.text(kind.rawValue)) }
        if let source = query.sourceBundleID { clauses.append("c.source=?"); bindings.append(.text(source)) }
        if let date = query.fromDate { clauses.append("c.copied>=?"); bindings.append(.real(date.timeIntervalSince1970)) }
        if let date = query.toDate { clauses.append("c.copied<=?"); bindings.append(.real(date.timeIntervalSince1970)) }
        if let boardID = query.boardID { clauses.append("EXISTS(SELECT 1 FROM memberships m WHERE m.clip=c.id AND m.board=?)"); bindings.append(.text(boardID.uuidString)) }
        if query.favoritesOnly { clauses.append("EXISTS(SELECT 1 FROM memberships m WHERE m.clip=c.id)") }
        let whereSQL = clauses.isEmpty ? "" : " WHERE " + clauses.joined(separator: " AND ")
        let order: String
        if let boardID = query.boardID { order = "(SELECT position FROM memberships WHERE clip=c.id AND board=?) ASC,c.copied DESC"; bindings.append(.text(boardID.uuidString)) }
        else { order = "MAX(c.copied,COALESCE(c.last_used,c.copied)) DESC,c.id" }
        bindings.append(.integer(Int64(max(1, min(query.limit, 100_000)))))
        bindings.append(.integer(Int64(max(0, query.offset))))
        var items = try db.rows("SELECT c.metadata,c.last_used FROM clips c" + whereSQL + " ORDER BY " + order + " LIMIT ? OFFSET ?", bindings).map(decode)
        try hydrateBoards(&items)
        return items
    }
    /// Fetch the oldest unfinished images independently of visible search filters.
    /// After completing or failing a batch, request the next batch without an
    /// offset: completed entries leave this result set as their OCR state changes.
    public func pendingOCRItems(limit: Int = 32) throws -> [ClipItem] {
        try Task.checkCancellation()
        guard limit > 0 else { return [] }
        var items = try db.rows("SELECT metadata,last_used FROM clips WHERE kind='image' AND json_extract(CAST(metadata AS TEXT), '$.ocrState')='pending' ORDER BY json_extract(CAST(metadata AS TEXT), '$.createdAt'),id LIMIT ?", [.integer(Int64(min(limit, 1_000)))]).map(decode)
        try hydrateBoards(&items)
        return items
    }
    private func hydrateBoards(_ items: inout [ClipItem]) throws {
        guard !items.isEmpty else { return }
        var memberships: [String: [UUID]] = [:]
        // Chunked bound queries avoid SQLite's variable limit without N+1 reads.
        for start in stride(from: 0, to: items.count, by: 400) {
            let batch = items[start..<min(start + 400, items.count)]
            let marks = Array(repeating: "?", count: batch.count).joined(separator: ",")
            for row in try db.rows("SELECT m.clip,m.board FROM memberships m JOIN boards b ON b.id=m.board WHERE m.clip IN (\(marks)) ORDER BY b.position,b.name", batch.map { .text($0.id.uuidString) }) {
                if let id = UUID(uuidString: row["board"]?.string ?? "") { memberships[row["clip"]?.string ?? "", default: []].append(id) }
            }
        }
        for index in items.indices { items[index].boardIDs = memberships[items[index].id.uuidString] ?? [] }
    }
    public func item(id: UUID) throws -> ClipItem? {
        try Task.checkCancellation()
        guard let row = try db.rows("SELECT metadata,last_used FROM clips WHERE id=?", [.text(id.uuidString)]).first else { return nil }
        var items = [try decode(row)]; try hydrateBoards(&items); return items[0]
    }
    public func records(for id: UUID) throws -> [ClipboardRecord] {
        try Task.checkCancellation()
        guard try item(id: id) != nil else { throw RepositoryError.missingItem }
        return try decoder.decode([ClipboardRecord].self, from: Data(contentsOf: resourceURL(for: payloadPath(id))))
    }
    /// Promote a successfully copied or pasted clip in history without changing
    /// its content, copy date, source, or manually arranged pinboard positions.
    /// Call only after a `.copiedOnly` or `.sent` paste outcome, never on failure.
    public func recordUse(id: UUID, at date: Date = Date()) throws {
        try Task.checkCancellation()
        try db.execute("UPDATE clips SET last_used=MAX(COALESCE(last_used,?),?) WHERE id=?", [
            .real(date.timeIntervalSince1970), .real(date.timeIntervalSince1970), .text(id.uuidString)
        ])
        guard try db.rows("SELECT changes() AS count").first?["count"]?.int == 1 else { throw RepositoryError.missingItem }
    }
    public func updateTitle(id: UUID, title: String) throws {
        try Task.checkCancellation()
        guard var item = try item(id: id) else { throw RepositoryError.missingItem }
        item.title = title; try db.transaction { try save(item) }
    }
    public func updateOCR(id: UUID, text: String, state: OCRState) throws {
        try Task.checkCancellation()
        guard var item = try item(id: id) else { throw RepositoryError.missingItem }
        item.ocrText = text; item.ocrState = state; try db.transaction { try save(item) }
    }

    public func createBoard(name: String, color: String) throws -> Pinboard {
        try Task.checkCancellation()
        let position = Int(try db.rows("SELECT COALESCE(MAX(position),-1)+1 AS position FROM boards").first?["position"]?.int ?? 0)
        let board = Pinboard(name: name, color: color, position: position)
        try db.execute("INSERT INTO boards(id,name,color,position) VALUES (?,?,?,?)", [.text(board.id.uuidString), .text(name), .text(color), .integer(Int64(position))]); return board
    }
    public func boards() throws -> [Pinboard] {
        try Task.checkCancellation()
        return try db.rows("SELECT b.*,COUNT(m.clip) AS count FROM boards b LEFT JOIN memberships m ON m.board=b.id GROUP BY b.id ORDER BY b.position,b.name").compactMap { row in
            guard let id = UUID(uuidString: row["id"]?.string ?? "") else { return nil }
            return Pinboard(id: id, name: row["name"]?.string ?? "", color: row["color"]?.string ?? "", position: Int(row["position"]?.int ?? 0), count: Int(row["count"]?.int ?? 0))
        }
    }
    public func updateBoard(_ board: Pinboard) throws {
        try Task.checkCancellation()
        try db.execute("UPDATE boards SET name=?,color=?,position=? WHERE id=?", [.text(board.name), .text(board.color), .integer(Int64(board.position)), .text(board.id.uuidString)])
    }
    public func deleteBoard(id: UUID) throws {
        try Task.checkCancellation(); try db.execute("DELETE FROM boards WHERE id=?", [.text(id.uuidString)]) }
    public func setBoards(itemIDs: [UUID], boardIDs: [UUID]) throws {
        try Task.checkCancellation()
        try db.transaction {
            for id in itemIDs { try db.execute("DELETE FROM memberships WHERE clip=?", [.text(id.uuidString)]) }
            for boardID in Set(boardIDs) { try addMemberships(itemIDs, boardID: boardID) }
        }
    }
    private func addMemberships(_ ids: [UUID], boardID: UUID) throws {
        var position = try db.rows("SELECT COALESCE(MAX(position),-1)+1 AS position FROM memberships WHERE board=?", [.text(boardID.uuidString)]).first?["position"]?.int ?? 0
        for id in ids {
            try db.execute("INSERT OR IGNORE INTO memberships(clip,board,position) VALUES (?,?,?)", [.text(id.uuidString), .text(boardID.uuidString), .integer(position)]); position += 1
        }
    }
    public func addToBoard(itemIDs: [UUID], boardID: UUID) throws {
        try Task.checkCancellation(); try db.transaction { try addMemberships(itemIDs, boardID: boardID) } }
    public func removeFromBoard(itemIDs: [UUID], boardID: UUID) throws {
        try Task.checkCancellation()
        try db.transaction { for id in itemIDs { try db.execute("DELETE FROM memberships WHERE clip=? AND board=?", [.text(id.uuidString), .text(boardID.uuidString)]) } }
    }
    public func reorderItems(boardID: UUID, itemIDs: [UUID]) throws {
        try Task.checkCancellation()
        try db.transaction {
            var unique = Set<UUID>()
            let supplied = itemIDs.filter { unique.insert($0).inserted }
            let remaining = try db.rows("SELECT clip FROM memberships WHERE board=? ORDER BY position", [.text(boardID.uuidString)]).compactMap { UUID(uuidString: $0["clip"]?.string ?? "") }.filter { !unique.contains($0) }
            for (position, id) in (supplied + remaining).enumerated() { try db.execute("UPDATE memberships SET position=? WHERE board=? AND clip=?", [.integer(Int64(position)), .text(boardID.uuidString), .text(id.uuidString)]) }
        }
    }
    public func delete(ids: [UUID]) throws {
        try Task.checkCancellation()
        try db.transaction { for id in ids {
            try db.execute("DELETE FROM clips_fts WHERE id=?", [.text(id.uuidString)])
            try db.execute("DELETE FROM clips WHERE id=?", [.text(id.uuidString)])
        } }
        for id in ids {
            let directory = resourceURL(for: "assets/\(id.uuidString)")
            guard fm.fileExists(atPath: directory.path) else { continue }
            var removedBytes: Int64 = 0
            if cachedAssetBytes != nil {
                do { removedBytes = try Self.directoryBytes(directory) }
                catch { cachedAssetBytes = nil }
            }
            do {
                try fm.removeItem(at: directory)
                if let bytes = cachedAssetBytes { cachedAssetBytes = max(0, bytes - removedBytes) }
            } catch { cachedAssetBytes = nil }
        }
    }
    @discardableResult
    public func prune(retentionDays: Int, now: Date = Date()) throws -> Int {
        try Task.checkCancellation()
        guard retentionDays > 0 else { return 0 }
        let cutoff = now.addingTimeInterval(-Double(retentionDays) * 86400)
        let ids = try db.rows("SELECT id FROM clips WHERE MAX(copied,COALESCE(last_used,copied))<? AND NOT EXISTS(SELECT 1 FROM memberships WHERE clip=clips.id)", [.real(cutoff.timeIntervalSince1970)]).compactMap { UUID(uuidString: $0["id"]?.string ?? "") }
        try delete(ids: ids)
        return ids.count
    }
    public func clearHistory(includePinned: Bool = false) throws {
        try Task.checkCancellation()
        let filter = includePinned ? "" : " WHERE NOT EXISTS(SELECT 1 FROM memberships WHERE clip=clips.id)"
        let ids = try db.rows("SELECT id FROM clips" + filter).compactMap { UUID(uuidString: $0["id"]?.string ?? "") }
        try delete(ids: ids)
    }
    public func sources() throws -> [SourceApplication] {
        try Task.checkCancellation()
        return try db.rows("SELECT metadata,last_used FROM clips GROUP BY source ORDER BY source").map { row in
            let item = try decode(row); return SourceApplication(bundleID: item.sourceBundleID, name: item.sourceName)
        }
    }
    public func stats() throws -> StorageStats {
        try Task.checkCancellation()
        let count = Int(try db.rows("SELECT COUNT(*) AS count FROM clips").first?["count"]?.int ?? 0)
        if cachedAssetBytes == nil { cachedAssetBytes = try Self.directoryBytes(root.appendingPathComponent("assets")) }
        var bytes = cachedAssetBytes ?? 0
        let thumbnails = root.appendingPathComponent("thumbnails")
        if fm.fileExists(atPath: thumbnails.path) { bytes += try Self.directoryBytes(thumbnails) }
        // Only four metadata files are inspected on ordinary refreshes. Asset
        // totals are updated incrementally; a new library or restore scans once.
        for name in ["mica.sqlite", "mica.sqlite-wal", "mica.sqlite-shm", "settings.json"] {
            let url = root.appendingPathComponent(name)
            if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize { bytes += Int64(size) }
        }
        return StorageStats(itemCount: count, byteCount: bytes)
    }
    /// Detailed, on-demand accounting. The resource scan runs outside this
    /// actor so a large archive does not block search or incoming clipboard data.
    public func storageUsage(retentionDays: Int, now: Date = Date()) async throws -> StorageUsage {
        struct Entry: Sendable { var id: String; var pinned: Bool; var expired: Bool }
        let cutoff = now.addingTimeInterval(-Double(max(0, retentionDays)) * 86400).timeIntervalSince1970
        let entries = try db.rows("SELECT id,MAX(copied,COALESCE(last_used,copied)) AS activity,EXISTS(SELECT 1 FROM memberships WHERE clip=clips.id) AS pinned FROM clips").map {
            Entry(id: $0["id"]?.string ?? "", pinned: ($0["pinned"]?.int ?? 0) != 0,
                  expired: retentionDays > 0 && ($0["activity"]?.double ?? now.timeIntervalSince1970) < cutoff)
        }
        let directory = root
        let generation = libraryGeneration
        let work = Task.detached(priority: .utility) { () throws -> StorageUsage in
            let fm = FileManager.default
            var usage = StorageUsage(itemCount: entries.count)
            let bytes: (String) throws -> Int64 = { path in
                let url = directory.appendingPathComponent(path)
                guard url.resolvingSymlinksInPath().path.hasPrefix(directory.path + "/"),
                      fm.fileExists(atPath: url.path) else { return 0 }
                return try Self.directoryBytes(url)
            }
            usage.contentBytes = try bytes("assets")
            // Thumbnails currently live only in NSCache. Count this directory if
            // an older/future build has generated a disk cache, never as content.
            usage.thumbnailBytes = try bytes("thumbnails")
            for entry in entries {
                try Task.checkCancellation()
                if entry.pinned { usage.pinnedCount += 1; continue }
                usage.unpinnedCount += 1
                let size = try bytes("assets/\(entry.id)")
                usage.unpinnedBytes += size
                if entry.expired { usage.expiredCount += 1; usage.expiredBytes += size }
            }
            return usage
        }
        var usage = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
        try Task.checkCancellation()
        guard generation == libraryGeneration else {
            throw RepositoryError.invalidData("The library changed while storage was being measured")
        }
        for name in ["mica.sqlite", "mica.sqlite-wal", "mica.sqlite-shm"] {
            usage.databaseBytes += Self.fileBytes(root.appendingPathComponent(name))
        }
        usage.otherBytes = Self.fileBytes(root.appendingPathComponent("settings.json"))
        usage.totalBytes = usage.databaseBytes + usage.contentBytes + usage.thumbnailBytes + usage.otherBytes
        return usage
    }

    /// Explicit user cleanup also returns freed SQLite pages to the filesystem.
    /// Automatic expiration deliberately skips VACUUM to keep capture responsive.
    public func cleanupHistory(scope: HistoryCleanupScope, retentionDays: Int, now: Date = Date()) async throws -> HistoryCleanupResult {
        let before = try await storageUsage(retentionDays: retentionDays, now: now)
        try Task.checkCancellation()
        let ids: [UUID]
        switch scope {
        case .expired:
            if retentionDays > 0 {
                let cutoff = now.addingTimeInterval(-Double(retentionDays) * 86400)
                ids = try db.rows("SELECT id FROM clips WHERE MAX(copied,COALESCE(last_used,copied))<? AND NOT EXISTS(SELECT 1 FROM memberships WHERE clip=clips.id)", [.real(cutoff.timeIntervalSince1970)]).compactMap { UUID(uuidString: $0["id"]?.string ?? "") }
            } else { ids = [] }
        case .allUnpinned:
            ids = try db.rows("SELECT id FROM clips WHERE NOT EXISTS(SELECT 1 FROM memberships WHERE clip=clips.id)").compactMap { UUID(uuidString: $0["id"]?.string ?? "") }
        }
        try delete(ids: ids)
        // Clean only resource directories whose owner has already been deleted;
        // external references and pinned item directories are never traversed.
        let liveIDs = Set(try db.rows("SELECT id FROM clips").compactMap { $0["id"]?.string })
        let assets = resourceURL(for: "assets")
        for child in try fm.contentsOfDirectory(at: assets, includingPropertiesForKeys: [.isSymbolicLinkKey]) {
            guard UUID(uuidString: child.lastPathComponent) != nil, !liveIDs.contains(child.lastPathComponent) else { continue }
            try fm.removeItem(at: child)
        }
        cachedAssetBytes = nil
        try db.execute("PRAGMA wal_checkpoint(TRUNCATE)")
        try db.execute("VACUUM")
        try db.execute("PRAGMA wal_checkpoint(TRUNCATE)")
        let after = try await storageUsage(retentionDays: retentionDays, now: now)
        return .init(removedCount: ids.count, freedBytes: max(0, before.totalBytes - after.totalBytes))
    }

    private nonisolated static func fileBytes(_ url: URL) -> Int64 {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isSymbolicLinkKey]), values.isSymbolicLink != true else { return 0 }
        return Int64(values.fileSize ?? 0)
    }
    private nonisolated static func directoryBytes(_ directory: URL) throws -> Int64 {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey]
        let values: URLResourceValues
        do { values = try directory.resourceValues(forKeys: keys) }
        catch where Self.isMissingFile(error) { return 0 }
        if values.isSymbolicLink == true { return 0 }
        if values.isRegularFile == true { return Int64(values.fileSize ?? 0) }
        var bytes: Int64 = 0
        if let iterator = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: Array(keys)) {
            for case let url as URL in iterator {
                try Task.checkCancellation()
                let values: URLResourceValues
                do { values = try url.resourceValues(forKeys: keys) }
                catch where Self.isMissingFile(error) { continue }
                // FileManager does not descend symbolic links. Calling
                // skipDescendants on a link can skip the next real directory's
                // children, depending on enumeration order.
                if values.isSymbolicLink == true { continue }
                if values.isRegularFile == true { bytes += Int64(values.fileSize ?? 0) }
            }
        }
        return bytes
    }
    private nonisolated static func isMissingFile(_ error: Error) -> Bool {
        let value = error as NSError
        return (value.domain == NSCocoaErrorDomain && [NSFileNoSuchFileError, NSFileReadNoSuchFileError].contains(value.code)) ||
               (value.domain == NSPOSIXErrorDomain && value.code == Int(ENOENT))
    }
    public func loadSettings() throws -> MicaSettings {
        try Task.checkCancellation()
        let url = root.appendingPathComponent("settings.json")
        guard fm.fileExists(atPath: url.path) else { return MicaSettings() }
        return try decoder.decode(MicaSettings.self, from: Data(contentsOf: url))
    }
    public func saveSettings(_ settings: MicaSettings) throws {
        try Task.checkCancellation(); try encoder.encode(settings).write(to: root.appendingPathComponent("settings.json"), options: .atomic) }

    private struct ArchiveAsset: Sendable {
        let reference: FileReference
        let source: URL
        let staged: URL
        let relativePath: String
    }

    public func archiveFiles(itemID: UUID) async throws {
        try Task.checkCancellation()
        guard let original = try item(id: itemID) else { throw RepositoryError.missingItem }
        let generation = libraryGeneration
        let staging = root.deletingLastPathComponent().appendingPathComponent(".mica-archive-\(UUID().uuidString)")
        var assets: [ArchiveAsset] = []
        for ref in original.files where ref.archivedPath == nil {
            guard let source = resolvedFileURL(ref) else { throw RepositoryError.missingFile(ref.name) }
            let path = "assets/\(itemID.uuidString)/files/\(ref.id.uuidString)/\(source.lastPathComponent)"
            assets.append(ArchiveAsset(reference: ref, source: source, staged: staging.appendingPathComponent(ref.id.uuidString), relativePath: path))
        }
        guard !assets.isEmpty else { return }
        try fm.createDirectory(at: staging, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: staging) }
        let prepared = assets
        // Copy outside the actor and outside the live store. Searches and incoming
        // clipboard records continue while large files are copied.
        let copy = Task.detached(priority: .utility) { () throws -> Int64 in
            var bytes: Int64 = 0
            for asset in prepared {
                try Task.checkCancellation()
                try Self.assertNoLinks(asset.source)
                try FileManager.default.copyItem(at: asset.source, to: asset.staged)
                bytes += try Self.directoryBytes(asset.staged)
            }
            return bytes
        }
        let addedBytes = try await withTaskCancellationHandler {
            try await copy.value
        } onCancel: { copy.cancel() }
        try Task.checkCancellation()
        guard generation == libraryGeneration else { throw RepositoryError.invalidData("The library changed while files were being archived") }
        guard var current = try item(id: itemID) else { throw RepositoryError.missingItem }
        for asset in assets {
            guard let ref = current.files.first(where: { $0.id == asset.reference.id }),
                  ref.originalPath == asset.reference.originalPath, ref.archivedPath == nil else {
                throw RepositoryError.invalidData("A file reference changed while it was being archived")
            }
        }
        var moved: [URL] = []
        do {
            for asset in assets {
                let destination = resourceURL(for: asset.relativePath)
                try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fm.moveItem(at: asset.staged, to: destination); moved.append(destination)
                if let index = current.files.firstIndex(where: { $0.id == asset.reference.id }) { current.files[index].archivedPath = asset.relativePath }
            }
            try Task.checkCancellation()
            try db.transaction { try save(current) }
            if let bytes = cachedAssetBytes { cachedAssetBytes = bytes + addedBytes }
        } catch { for url in moved { try? fm.removeItem(at: url) }; throw error }
    }
    public func relocateFile(itemID: UUID, fileID: UUID, url: URL) throws {
        try Task.checkCancellation()
        guard var item = try item(id: itemID), let index = item.files.firstIndex(where: { $0.id == fileID }) else { throw RepositoryError.missingItem }
        guard fm.fileExists(atPath: url.path) else { throw RepositoryError.missingFile(url.lastPathComponent) }
        item.files[index].originalPath = url.path; item.files[index].name = url.lastPathComponent
        item.files[index].bookmark = try? url.bookmarkData(options: [.minimalBookmark], includingResourceValuesForKeys: nil, relativeTo: nil)
        try db.transaction { try save(item) }
    }

    private nonisolated static func assertNoLinks(_ url: URL) throws {
        let keys: Set<URLResourceKey> = [.isSymbolicLinkKey, .isDirectoryKey, .isRegularFileKey]
        let values = try url.resourceValues(forKeys: keys)
        if values.isSymbolicLink == true || (values.isDirectory != true && values.isRegularFile != true) { throw RepositoryError.unsafePath }
        if values.isDirectory == true, let iterator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys)) {
            for case let child as URL in iterator {
                let childValues = try child.resourceValues(forKeys: keys)
                if childValues.isSymbolicLink == true || (childValues.isDirectory != true && childValues.isRegularFile != true) { throw RepositoryError.unsafePath }
            }
        }
    }
    private nonisolated static func hashFile(_ url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url); defer { try? handle.close() }
        var hash = SHA256()
        while let data = try handle.read(upToCount: 1024 * 1024), !data.isEmpty { hash.update(data: data) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
    private nonisolated static func fileMap(_ directory: URL) throws -> [String: String] {
        try assertNoLinks(directory)
        var files: [String: String] = [:]
        // URL enumeration may expand /var to /private/var on macOS. Enumerating
        // relative paths avoids deriving manifest keys from different aliases.
        guard let iterator = FileManager.default.enumerator(atPath: directory.path) else { throw RepositoryError.incompatibleBackup }
        for case let relative as String in iterator {
            try Task.checkCancellation()
            guard isSafePath(relative) else { throw RepositoryError.unsafePath }
            let url = directory.appendingPathComponent(relative)
            if try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true, relative != "manifest.json" {
                files[relative] = try hashFile(url)
            }
        }
        return files
    }
    public func exportBackup(to url: URL) throws {
        try Task.checkCancellation()
        let destination = url.standardizedFileURL.resolvingSymlinksInPath()
        guard destination != root, !destination.path.hasPrefix(root.path + "/"), !root.path.hasPrefix(destination.path + "/") else { throw RepositoryError.unsafePath }
        let staging = destination.deletingLastPathComponent().appendingPathComponent(".mica-backup-\(UUID().uuidString)")
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }
        try db.copy(to: staging.appendingPathComponent("mica.sqlite"))
        try encoder.encode(loadSettings()).write(to: staging.appendingPathComponent("settings.json"), options: .atomic)
        let assets = root.appendingPathComponent("assets")
        try Self.assertNoLinks(assets)
        try fm.copyItem(at: assets, to: staging.appendingPathComponent("assets"))
        let manifest = BackupManifest(version: 1, createdAt: Date(), files: try Self.fileMap(staging))
        try encoder.encode(manifest).write(to: staging.appendingPathComponent("manifest.json"), options: .atomic)
        try Task.checkCancellation()
        if fm.fileExists(atPath: destination.path) {
            let old = destination.deletingLastPathComponent().appendingPathComponent(".mica-old-backup-\(UUID().uuidString)")
            try fm.moveItem(at: destination, to: old)
            do { try fm.moveItem(at: staging, to: destination); try? fm.removeItem(at: old) }
            catch { try? fm.moveItem(at: old, to: destination); throw error }
        } else { try fm.moveItem(at: staging, to: destination) }
    }
    private func validateBackup(_ directory: URL) throws {
        try Self.assertNoLinks(directory)
        let manifestURL = directory.appendingPathComponent("manifest.json")
        guard let manifestData = try? Data(contentsOf: manifestURL), manifestData.count < 32 * 1024 * 1024, let manifest = try? decoder.decode(BackupManifest.self, from: manifestData), manifest.version == 1 else { throw RepositoryError.incompatibleBackup }
        guard manifest.files.keys.allSatisfy({ Self.isSafePath($0) && ($0 == "mica.sqlite" || $0 == "settings.json" || $0.hasPrefix("assets/")) }), manifest.files["mica.sqlite"] != nil, manifest.files["settings.json"] != nil else { throw RepositoryError.incompatibleBackup }
        guard try Self.fileMap(directory) == manifest.files else { throw RepositoryError.incompatibleBackup }
        _ = try decoder.decode(MicaSettings.self, from: Data(contentsOf: directory.appendingPathComponent("settings.json")))
        let check = try Database(url: directory.appendingPathComponent("mica.sqlite"), readOnly: true)
        defer { check.close() }
        let schemaVersion = try check.rows("PRAGMA user_version").first?["user_version"]?.int ?? 0
        guard try check.rows("PRAGMA quick_check").first?["quick_check"]?.string == "ok", (1...2).contains(schemaVersion) else { throw RepositoryError.incompatibleBackup }
        if schemaVersion == 2 { _ = try check.rows("SELECT last_used FROM clips LIMIT 1") }
        guard try check.rows("PRAGMA foreign_key_check").isEmpty else { throw RepositoryError.incompatibleBackup }
        _ = try check.rows("SELECT id,body FROM clips_fts LIMIT 1")
        _ = try check.rows("SELECT id,name,color,position FROM boards LIMIT 1")
        for row in try check.rows("SELECT id,metadata FROM clips") {
            let item = try decode(row)
            guard row["id"]?.string == item.id.uuidString else { throw RepositoryError.incompatibleBackup }
            let paths = [payloadPath(item.id)] + [item.previewPath].compactMap { $0 } + item.files.compactMap(\.archivedPath)
            for path in paths {
                guard Self.isSafePath(path), path.hasPrefix("assets/\(item.id.uuidString)/"), fm.fileExists(atPath: directory.appendingPathComponent(path).path) else { throw RepositoryError.incompatibleBackup }
            }
            _ = try decoder.decode([ClipboardRecord].self, from: Data(contentsOf: directory.appendingPathComponent(payloadPath(item.id))))
        }
    }
    public func restoreBackup(from url: URL) throws -> URL {
        try Task.checkCancellation()
        let source = url.standardizedFileURL.resolvingSymlinksInPath()
        guard source != root, !source.path.hasPrefix(root.path + "/"), !root.path.hasPrefix(source.path + "/") else { throw RepositoryError.unsafePath }
        // Copy first so validation and use operate on the same private snapshot.
        let parent = root.deletingLastPathComponent()
        let staging = parent.appendingPathComponent(".mica-restore-\(UUID().uuidString)")
        try Self.assertNoLinks(source)
        try fm.copyItem(at: source, to: staging)
        defer { try? fm.removeItem(at: staging) }
        try validateBackup(staging)
        try Task.checkCancellation()
        let rollback = parent.appendingPathComponent("Mica-before-restore-\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString.prefix(8)).micabackup")
        try exportBackup(to: rollback)
        // The live store is moved aside only after validation and rollback creation.
        let previous = parent.appendingPathComponent(".mica-previous-\(UUID().uuidString)")
        try db.execute("PRAGMA wal_checkpoint(TRUNCATE)")
        libraryGeneration += 1
        db.close()
        do {
            try fm.moveItem(at: root, to: previous)
            do { try fm.moveItem(at: staging, to: root) }
            catch { try fm.moveItem(at: previous, to: root); throw error }
            db = try Database(url: root.appendingPathComponent("mica.sqlite"))
            try db.migrate()
            cachedAssetBytes = nil
            try? fm.removeItem(at: root.appendingPathComponent("manifest.json"))
            try? fm.removeItem(at: previous)
            try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
            return rollback
        } catch {
            if fm.fileExists(atPath: previous.path) {
                try? fm.removeItem(at: root)
                try? fm.moveItem(at: previous, to: root)
            }
            db = try Database(url: root.appendingPathComponent("mica.sqlite"))
            throw error
        }
    }
}
