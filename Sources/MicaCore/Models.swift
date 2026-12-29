import Foundation

public enum ClipKind: String, Codable, CaseIterable, Sendable {
    case text, richText, link, image, file, color
    public var symbol: String {
        switch self { case .text: "text.alignleft"; case .richText: "textformat"; case .link: "link"; case .image: "photo"; case .file: "doc"; case .color: "paintpalette" }
    }
}
public enum OCRState: String, Codable, Sendable { case none, pending, complete, failed }
public enum PasteOutcome: Sendable, Equatable { case copiedOnly, sent, failed(String) }
public enum HistoryCleanupScope: Sendable, Equatable { case expired, allUnpinned, olderThan(Date), everything }

public struct ClipboardRepresentation: Codable, Hashable, Sendable {
    public var type: String; public var data: Data
    public init(type: String, data: Data) { self.type = type; self.data = data }
}
public struct ClipboardRecord: Codable, Hashable, Sendable {
    public var representations: [ClipboardRepresentation]
    public init(representations: [ClipboardRepresentation]) { self.representations = representations }
}
public struct FileReference: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID; public var originalPath, name: String; public var bookmark: Data?; public var archivedPath: String?
    public init(id: UUID = UUID(), originalPath: String, name: String, bookmark: Data? = nil, archivedPath: String? = nil) {
        self.id = id; self.originalPath = originalPath; self.name = name; self.bookmark = bookmark; self.archivedPath = archivedPath
    }
}
public struct ClipDraft: Sendable {
    public var kind: ClipKind; public var title, text, sourceBundleID, sourceName: String
    public var records: [ClipboardRecord]; public var files: [FileReference]; public var imageData: Data?; public var colorHex: String?; public var copiedAt: Date
    public init(kind: ClipKind, title: String, text: String = "", sourceBundleID: String = "local.joey.mica", sourceName: String = "FreePaste", records: [ClipboardRecord], files: [FileReference] = [], imageData: Data? = nil, colorHex: String? = nil, copiedAt: Date = Date()) {
        self.kind = kind; self.title = title; self.text = text; self.sourceBundleID = sourceBundleID; self.sourceName = sourceName
        self.records = records; self.files = files; self.imageData = imageData; self.colorHex = colorHex; self.copiedAt = copiedAt
    }
    public static func text(_ text: String, title: String? = nil) -> ClipDraft {
        ClipDraft(kind: .text, title: title ?? String(text.prefix(80)), text: text, records: [.init(representations: [.init(type: "public.utf8-plain-text", data: Data(text.utf8))])])
    }
}
public struct ClipItem: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID; public var kind: ClipKind; public var title, text, ocrText, sourceBundleID, sourceName: String
    public var createdAt, copiedAt: Date; public var lastUsedAt: Date?; public var latestActivityDate: Date { max(copiedAt, lastUsedAt ?? copiedAt) }
    public var fingerprint: String; public var previewPath, colorHex: String?; public var byteCount: Int64
    public var ocrState: OCRState; public var boardIDs: [UUID]; public var files: [FileReference]
    public init(id: UUID = UUID(), kind: ClipKind, title: String, text: String = "", ocrText: String = "", sourceBundleID: String = "local.joey.mica", sourceName: String = "FreePaste", createdAt: Date = Date(), copiedAt: Date = Date(), lastUsedAt: Date? = nil, fingerprint: String = "", previewPath: String? = nil, colorHex: String? = nil, byteCount: Int64 = 0, ocrState: OCRState = .none, boardIDs: [UUID] = [], files: [FileReference] = []) {
        self.id = id; self.kind = kind; self.title = title; self.text = text; self.ocrText = ocrText; self.sourceBundleID = sourceBundleID; self.sourceName = sourceName
        self.createdAt = createdAt; self.copiedAt = copiedAt; self.lastUsedAt = lastUsedAt; self.fingerprint = fingerprint; self.previewPath = previewPath; self.colorHex = colorHex
        self.byteCount = byteCount; self.ocrState = ocrState; self.boardIDs = boardIDs; self.files = files
    }
}
public struct Pinboard: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID; public var name, color: String; public var position, count: Int
    public init(id: UUID = UUID(), name: String, color: String = "#1426E8", position: Int = 0, count: Int = 0) { self.id = id; self.name = name; self.color = color; self.position = position; self.count = count }
}
public struct SearchQuery: Sendable {
    public var text: String; public var kind: ClipKind?; public var sourceBundleID: String?; public var boardID: UUID?; public var fromDate, toDate: Date?; public var favoritesOnly: Bool; public var limit, offset: Int
    public init(text: String = "", kind: ClipKind? = nil, sourceBundleID: String? = nil, boardID: UUID? = nil, fromDate: Date? = nil, toDate: Date? = nil, favoritesOnly: Bool = false, limit: Int = 200, offset: Int = 0) {
        self.text = text; self.kind = kind; self.sourceBundleID = sourceBundleID; self.boardID = boardID; self.fromDate = fromDate; self.toDate = toDate; self.favoritesOnly = favoritesOnly; self.limit = limit; self.offset = offset
    }
}
/// Structured parser for multi-term AND queries and quick prefixes (`img:`, `link:`, `color:`, `file:`, `text:`, `rich:`, `pin:`, `app:`).
public struct ParsedSearchQuery: Equatable, Sendable {
    public var terms: [String] = []
    public var appTerms: [String] = []
    public var kind: ClipKind? = nil
    public var favoritesOnly = false
    public var kindConflict = false

    public static func parse(_ raw: String) -> ParsedSearchQuery {
        var out = ParsedSearchQuery()
        let kindAliases: [String: ClipKind] = [
            "img": .image, "image": .image, "图片": .image,
            "link": .link, "url": .link, "链接": .link,
            "color": .color, "颜色": .color,
            "file": .file, "文件": .file,
            "text": .text, "文本": .text,
            "rich": .richText, "richtext": .richText, "富文本": .richText
        ]
        for sub in raw.split(whereSeparator: \.isWhitespace) {
            let tok = String(sub)
            if let colon = tok.firstIndex(where: { $0 == ":" || $0 == "：" }) {
                let key = tok[..<colon].lowercased(), rest = String(tok[tok.index(after: colon)...])
                if let k = kindAliases[key] {
                    if let cur = out.kind, cur != k { out.kindConflict = true } else { out.kind = k }
                    if !rest.isEmpty { out.terms.append(rest) }
                    continue
                }
                if key == "type" || key == "kind" || key == "is" {
                    let v = rest.lowercased()
                    if let k = kindAliases[v] { if let cur = out.kind, cur != k { out.kindConflict = true } else { out.kind = k }; continue }
                    if v == "pin" || v == "pinned" || v == "收藏" { out.favoritesOnly = true; continue }
                }
                if key == "pin" || key == "pinned" || key == "收藏" {
                    out.favoritesOnly = true; if !rest.isEmpty { out.terms.append(rest) }; continue
                }
                if key == "app" || key == "应用" {
                    if !rest.isEmpty { out.appTerms.append(rest) }; continue
                }
            }
            out.terms.append(tok)
        }
        return out
    }
}

public struct SourceApplication: Identifiable, Hashable, Sendable {
    public var id: String { bundleID }; public var bundleID, name: String
    public init(bundleID: String, name: String) { self.bundleID = bundleID; self.name = name }
}
public struct StorageStats: Sendable, Equatable { public var itemCount: Int; public var byteCount: Int64; public init(itemCount: Int, byteCount: Int64) { self.itemCount = itemCount; self.byteCount = byteCount } }
public struct LibrarySnapshot: Sendable { public var items: [ClipItem]; public var boards: [Pinboard]; public var sources: [SourceApplication]; public var stats: StorageStats }
public struct HistoryCleanupResult: Sendable, Equatable { public let removedCount: Int; public let freedBytes: Int64; public init(removedCount: Int, freedBytes: Int64) { self.removedCount = removedCount; self.freedBytes = freedBytes } }
public struct StorageUsage: Sendable {
    public var totalBytes: Int64 = 0, databaseBytes: Int64 = 0, contentBytes: Int64 = 0, thumbnailBytes: Int64 = 0, otherBytes: Int64 = 0, itemCount = 0, pinnedCount = 0, unpinnedCount = 0, expiredCount = 0
    public var unpinnedBytes: Int64 = 0, expiredBytes: Int64 = 0
    public init(totalBytes: Int64 = 0, databaseBytes: Int64 = 0, contentBytes: Int64 = 0, thumbnailBytes: Int64 = 0, otherBytes: Int64 = 0, itemCount: Int = 0, pinnedCount: Int = 0, unpinnedCount: Int = 0, expiredCount: Int = 0, unpinnedBytes: Int64 = 0, expiredBytes: Int64 = 0) {
        self.totalBytes = totalBytes; self.databaseBytes = databaseBytes; self.contentBytes = contentBytes; self.thumbnailBytes = thumbnailBytes; self.otherBytes = otherBytes
        self.itemCount = itemCount; self.pinnedCount = pinnedCount; self.unpinnedCount = unpinnedCount; self.expiredCount = expiredCount; self.unpinnedBytes = unpinnedBytes; self.expiredBytes = expiredBytes
    }
}
public struct HotkeySetting: Codable, Hashable, Sendable {
    public var keyCode, modifiers: UInt32
    public init(keyCode: UInt32, modifiers: UInt32) { self.keyCode = keyCode; self.modifiers = modifiers }
    public static let drawer = HotkeySetting(keyCode: 9, modifiers: 768), next = HotkeySetting(keyCode: 9, modifiers: 2304), plainText = HotkeySetting(keyCode: 9, modifiers: 2048)
}

public struct MicaSettings: Codable, Equatable, Sendable {
    public var language = "system", appearance = "light", retentionDays = 30
    public var retentionMinutes: Int? = nil, isPaused = false, pausedUntil: Date? = nil
    public var ignoredBundleIDs = ["com.agilebits.onepassword7", "com.1password.1password", "com.bitwarden.desktop", "com.apple.Passwords"]
    public var ignoreConfidential = true, ignoreTransient = true, drawerHeight: Double = 320, compactCards = false, launchAtLogin = false, hasCompletedOnboarding = false, defaultPlainPaste = false
    public var drawerShortcut = HotkeySetting.drawer, nextShortcut = HotkeySetting.next, plainTextShortcut = HotkeySetting.plainText, batchSeparator = "\n"
    public init() {}

    /// Effective auto-delete retention in minutes (0 = forever, minimum active value = 1 minute).
    public var effectiveRetentionMinutes: Int { retentionMinutes.map { max(0, $0) } ?? (retentionDays > 0 ? retentionDays * 1440 : 0) }
    public var retentionInterval: TimeInterval { Double(effectiveRetentionMinutes) * 60 }
    public mutating func setRetention(minutes: Int) {
        let m = max(0, minutes)
        if m == 0 { retentionDays = 0; retentionMinutes = nil } else if m.isMultiple(of: 1440) { retentionDays = m / 1440; retentionMinutes = nil } else { retentionMinutes = m }
    }
    private enum CodingKeys: String, CodingKey {
        case language, appearance, retentionDays, retentionMinutes, isPaused, pausedUntil, ignoredBundleIDs, ignoreConfidential, ignoreTransient, drawerHeight, compactCards, launchAtLogin, hasCompletedOnboarding, defaultPlainPaste, drawerShortcut, nextShortcut, plainTextShortcut, batchSeparator
    }
    public init(from decoder: Decoder) throws {
        self.init(); let c = try decoder.container(keyedBy: CodingKeys.self)
        func d<T: Decodable>(_ k: CodingKeys, _ fb: T) throws -> T { try c.decodeIfPresent(T.self, forKey: k) ?? fb }
        language = try d(.language, language); appearance = try d(.appearance, appearance); retentionDays = try d(.retentionDays, retentionDays); retentionMinutes = try c.decodeIfPresent(Int.self, forKey: .retentionMinutes)
        isPaused = try d(.isPaused, isPaused); pausedUntil = try c.decodeIfPresent(Date.self, forKey: .pausedUntil); ignoredBundleIDs = try d(.ignoredBundleIDs, ignoredBundleIDs)
        ignoreConfidential = try d(.ignoreConfidential, ignoreConfidential); ignoreTransient = try d(.ignoreTransient, ignoreTransient); drawerHeight = try d(.drawerHeight, drawerHeight)
        compactCards = try d(.compactCards, compactCards); launchAtLogin = try d(.launchAtLogin, launchAtLogin); hasCompletedOnboarding = try d(.hasCompletedOnboarding, hasCompletedOnboarding); defaultPlainPaste = try d(.defaultPlainPaste, defaultPlainPaste)
        drawerShortcut = try d(.drawerShortcut, drawerShortcut); nextShortcut = try d(.nextShortcut, nextShortcut); plainTextShortcut = try d(.plainTextShortcut, plainTextShortcut); batchSeparator = try d(.batchSeparator, batchSeparator)
    }
}

public struct PasteQueue: Sendable, Equatable {
    public private(set) var items: [UUID] = [], position = 0
    public init() {}
    public var current: UUID? { items.indices.contains(position) ? items[position] : nil }
    public var remaining: Int { max(0, items.count - position) }
    public mutating func begin(_ ids: [UUID]) { var s = Set<UUID>(); items = ids.filter { s.insert($0).inserted }; position = 0 }
    public mutating func advance() { position = min(items.count, position + 1) }
    public mutating func previous() { position = max(0, position - 1) }
    public mutating func reverseRemaining() { if position < items.count { items.replaceSubrange(position..., with: items[position...].reversed()) } }
    public mutating func remove(_ id: UUID) { guard let i = items.firstIndex(of: id) else { return }; items.remove(at: i); if i < position { position -= 1 } }
    public mutating func move(from: Int, to: Int) { guard items.indices.contains(from), items.indices.contains(to), from >= position, to >= position else { return }; items.insert(items.remove(at: from), at: to) }
    public mutating func end() { items = []; position = 0 }
}

/// Piecewise continuous timeline mapping between slider progress [0, 1] and retention minutes (1m .. 90d, 0 = forever).
public enum RetentionTimeline {
    public struct Tick: Equatable, Sendable { public let minutes: Int; public let position: Double; public let labelEN, labelZH: String }
    public static let ticks: [Tick] = [
        .init(minutes: 1, position: 0.00, labelEN: "1m", labelZH: "1分钟"),
        .init(minutes: 60, position: 0.22, labelEN: "1h", labelZH: "1小时"),
        .init(minutes: 1440, position: 0.42, labelEN: "24h", labelZH: "1天"),
        .init(minutes: 7 * 1440, position: 0.60, labelEN: "7d", labelZH: "7天"),
        .init(minutes: 30 * 1440, position: 0.76, labelEN: "30d", labelZH: "30天"),
        .init(minutes: 90 * 1440, position: 0.90, labelEN: "90d", labelZH: "90天"),
        .init(minutes: 0, position: 1.00, labelEN: "Forever", labelZH: "永久")
    ]
    private static let segments: [(p0: Double, p1: Double, m0: Int, m1: Int, step: Int)] = [
        (0.00, 0.22, 1, 60, 1),
        (0.22, 0.42, 60, 1440, 60),
        (0.42, 0.60, 1440, 7 * 1440, 1440),
        (0.60, 0.76, 7 * 1440, 30 * 1440, 1440),
        (0.76, 0.90, 30 * 1440, 90 * 1440, 5 * 1440)
    ]

    public static func minutes(for progress: Double) -> Int {
        guard progress.isFinite else { return 30 * 1440 }
        let p = min(1.0, max(0.0, progress))
        if p >= 0.95 { return 0 }
        if p >= 0.90 { return 90 * 1440 }
        for seg in segments where p <= seg.p1 {
            let ratio = (p - seg.p0) / (seg.p1 - seg.p0)
            let raw = Double(seg.m0) + ratio * Double(seg.m1 - seg.m0)
            let snapped = seg.m0 + Int(((raw - Double(seg.m0)) / Double(seg.step)).rounded()) * seg.step
            return min(seg.m1, max(seg.m0, snapped))
        }
        return 90 * 1440
    }

    public static func position(for minutes: Int) -> Double {
        if minutes <= 0 { return 1.0 }
        let m = max(1, minutes)
        if m >= 90 * 1440 { return 0.90 }
        for seg in segments where m <= seg.m1 {
            return seg.p0 + (Double(m - seg.m0) / Double(seg.m1 - seg.m0)) * (seg.p1 - seg.p0)
        }
        return 0.90
    }

    public static func stepped(from minutes: Int, delta: Int) -> Int {
        guard delta != 0 else { return max(0, minutes) }
        if minutes <= 0 { return delta < 0 ? 90 * 1440 : 0 }
        if delta > 0 {
            if minutes < 60 { return minutes + 1 }
            if minutes < 1440 { return min(1440, ((minutes / 60) + 1) * 60) }
            if minutes < 30 * 1440 { return min(30 * 1440, ((minutes / 1440) + 1) * 1440) }
            if minutes < 90 * 1440 { return min(90 * 1440, ((minutes / (5 * 1440)) + 1) * 5 * 1440) }
            return 0
        } else {
            if minutes <= 1 { return 1 }
            if minutes <= 60 { return minutes - 1 }
            if minutes <= 1440 { return max(60, ((minutes - 1) / 60) * 60) }
            if minutes <= 30 * 1440 { return max(1440, ((minutes - 1) / 1440) * 1440) }
            return max(30 * 1440, ((minutes - 1) / (5 * 1440)) * 5 * 1440)
        }
    }
}
