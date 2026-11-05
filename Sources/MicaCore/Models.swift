import Foundation

public enum ClipKind: String, Codable, CaseIterable, Sendable {
    case text, richText, link, image, file, color
    public var symbol: String {
        switch self {
        case .text: "text.alignleft"
        case .richText: "textformat"
        case .link: "link"
        case .image: "photo"
        case .file: "doc"
        case .color: "paintpalette"
        }
    }
}

public enum OCRState: String, Codable, Sendable { case none, pending, complete, failed }

public struct ClipboardRepresentation: Codable, Hashable, Sendable {
    public var type: String
    public var data: Data
    public init(type: String, data: Data) { self.type = type; self.data = data }
}

public struct ClipboardRecord: Codable, Hashable, Sendable {
    public var representations: [ClipboardRepresentation]
    public init(representations: [ClipboardRepresentation]) { self.representations = representations }
}

public struct FileReference: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var originalPath: String
    public var name: String
    public var bookmark: Data?
    public var archivedPath: String?
    public init(id: UUID = UUID(), originalPath: String, name: String, bookmark: Data? = nil, archivedPath: String? = nil) {
        self.id = id; self.originalPath = originalPath; self.name = name
        self.bookmark = bookmark; self.archivedPath = archivedPath
    }
}

public struct ClipDraft: Sendable {
    public var kind: ClipKind
    public var title: String
    public var text: String
    public var sourceBundleID: String
    public var sourceName: String
    public var records: [ClipboardRecord]
    public var files: [FileReference]
    public var imageData: Data?
    public var colorHex: String?
    public var copiedAt: Date
    public init(kind: ClipKind, title: String, text: String = "", sourceBundleID: String = "local.joey.mica", sourceName: String = "FreePaste", records: [ClipboardRecord], files: [FileReference] = [], imageData: Data? = nil, colorHex: String? = nil, copiedAt: Date = Date()) {
        self.kind = kind; self.title = title; self.text = text
        self.sourceBundleID = sourceBundleID; self.sourceName = sourceName
        self.records = records; self.files = files; self.imageData = imageData
        self.colorHex = colorHex; self.copiedAt = copiedAt
    }
    public static func text(_ text: String, title: String? = nil) -> ClipDraft {
        ClipDraft(kind: .text, title: title ?? String(text.prefix(80)), text: text,
                  records: [ClipboardRecord(representations: [ClipboardRepresentation(type: "public.utf8-plain-text", data: Data(text.utf8))])])
    }
}

public struct ClipItem: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var kind: ClipKind
    public var title: String
    public var text: String
    public var ocrText: String
    public var sourceBundleID: String
    public var sourceName: String
    public var createdAt: Date
    public var copiedAt: Date
    public var lastUsedAt: Date?
    public var latestActivityDate: Date { max(copiedAt, lastUsedAt ?? copiedAt) }
    public var fingerprint: String
    public var previewPath: String?
    public var colorHex: String?
    public var byteCount: Int64
    public var ocrState: OCRState
    public var boardIDs: [UUID]
    public var files: [FileReference]
    public init(id: UUID = UUID(), kind: ClipKind, title: String, text: String = "", ocrText: String = "", sourceBundleID: String = "local.joey.mica", sourceName: String = "FreePaste", createdAt: Date = Date(), copiedAt: Date = Date(), lastUsedAt: Date? = nil, fingerprint: String = "", previewPath: String? = nil, colorHex: String? = nil, byteCount: Int64 = 0, ocrState: OCRState = .none, boardIDs: [UUID] = [], files: [FileReference] = []) {
        self.id = id; self.kind = kind; self.title = title; self.text = text; self.ocrText = ocrText
        self.sourceBundleID = sourceBundleID; self.sourceName = sourceName
        self.createdAt = createdAt; self.copiedAt = copiedAt; self.lastUsedAt = lastUsedAt; self.fingerprint = fingerprint
        self.previewPath = previewPath; self.colorHex = colorHex; self.byteCount = byteCount
        self.ocrState = ocrState; self.boardIDs = boardIDs; self.files = files
    }
}

public struct Pinboard: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var color: String
    public var position: Int
    public var count: Int
    public init(id: UUID = UUID(), name: String, color: String = "#4778F5", position: Int = 0, count: Int = 0) {
        self.id = id; self.name = name; self.color = color; self.position = position; self.count = count
    }
}

public struct SearchQuery: Sendable {
    public var text: String
    public var kind: ClipKind?
    public var sourceBundleID: String?
    public var boardID: UUID?
    public var fromDate: Date?
    public var toDate: Date?
    public var favoritesOnly: Bool
    public var limit: Int
    public var offset: Int
    public init(text: String = "", kind: ClipKind? = nil, sourceBundleID: String? = nil, boardID: UUID? = nil, fromDate: Date? = nil, toDate: Date? = nil, favoritesOnly: Bool = false, limit: Int = 200, offset: Int = 0) {
        self.text = text; self.kind = kind; self.sourceBundleID = sourceBundleID; self.boardID = boardID
        self.fromDate = fromDate; self.toDate = toDate; self.favoritesOnly = favoritesOnly; self.limit = limit; self.offset = offset
    }
}

public struct SourceApplication: Identifiable, Hashable, Sendable {
    public var id: String { bundleID }
    public var bundleID: String
    public var name: String
    public init(bundleID: String, name: String) { self.bundleID = bundleID; self.name = name }
}

public struct StorageStats: Sendable {
    public var itemCount: Int
    public var byteCount: Int64
    public init(itemCount: Int, byteCount: Int64) { self.itemCount = itemCount; self.byteCount = byteCount }
}

/// File sizes owned by the current library, excluding external file references.
/// Reclaimable values describe item assets; SQLite overhead is shared and is
/// only measured exactly after a manual compaction.
public struct StorageUsage: Sendable {
    public var totalBytes: Int64
    public var databaseBytes: Int64
    public var contentBytes: Int64
    public var thumbnailBytes: Int64
    public var otherBytes: Int64
    public var itemCount: Int
    public var pinnedCount: Int
    public var unpinnedCount: Int
    public var expiredCount: Int
    public var unpinnedBytes: Int64
    public var expiredBytes: Int64
    public init(totalBytes: Int64 = 0, databaseBytes: Int64 = 0, contentBytes: Int64 = 0,
                thumbnailBytes: Int64 = 0, otherBytes: Int64 = 0, itemCount: Int = 0,
                pinnedCount: Int = 0, unpinnedCount: Int = 0, expiredCount: Int = 0,
                unpinnedBytes: Int64 = 0, expiredBytes: Int64 = 0) {
        self.totalBytes = totalBytes; self.databaseBytes = databaseBytes
        self.contentBytes = contentBytes; self.thumbnailBytes = thumbnailBytes; self.otherBytes = otherBytes
        self.itemCount = itemCount; self.pinnedCount = pinnedCount; self.unpinnedCount = unpinnedCount
        self.expiredCount = expiredCount; self.unpinnedBytes = unpinnedBytes; self.expiredBytes = expiredBytes
    }
}

public enum HistoryCleanupScope: Sendable, Equatable { case expired, allUnpinned }
public struct HistoryCleanupResult: Sendable {
    public let removedCount: Int
    public let freedBytes: Int64
    public init(removedCount: Int, freedBytes: Int64) { self.removedCount = removedCount; self.freedBytes = freedBytes }
}

public struct HotkeySetting: Codable, Hashable, Sendable {
    public var keyCode: UInt32
    public var modifiers: UInt32
    public init(keyCode: UInt32, modifiers: UInt32) { self.keyCode = keyCode; self.modifiers = modifiers }
    public static let drawer = HotkeySetting(keyCode: 9, modifiers: 768)
    public static let next = HotkeySetting(keyCode: 9, modifiers: 2304)
    public static let plainText = HotkeySetting(keyCode: 9, modifiers: 2048)
}

public struct MicaSettings: Codable, Equatable, Sendable {
    public var language = "system"
    public var appearance = "light"
    public var retentionDays = 30
    public var isPaused = false
    public var pausedUntil: Date? = nil
    public var ignoredBundleIDs: [String] = ["com.agilebits.onepassword7", "com.1password.1password", "com.bitwarden.desktop", "com.apple.Passwords"]
    public var ignoreConfidential = true
    public var ignoreTransient = true
    public var drawerHeight: Double = 320
    public var compactCards = false
    public var launchAtLogin = false
    public var hasCompletedOnboarding = false
    public var drawerShortcut = HotkeySetting.drawer
    public var nextShortcut = HotkeySetting.next
    public var plainTextShortcut = HotkeySetting.plainText
    public var batchSeparator = "\n"
    public init() {}

    private enum CodingKeys: String, CodingKey {
        case language, appearance, retentionDays, isPaused, pausedUntil, ignoredBundleIDs
        case ignoreConfidential, ignoreTransient, drawerHeight, compactCards, launchAtLogin
        case hasCompletedOnboarding, drawerShortcut, nextShortcut, plainTextShortcut, batchSeparator
    }

    public init(from decoder: Decoder) throws {
        self.init()
        let values = try decoder.container(keyedBy: CodingKeys.self)
        language = try values.decodeIfPresent(String.self, forKey: .language) ?? language
        appearance = try values.decodeIfPresent(String.self, forKey: .appearance) ?? appearance
        retentionDays = try values.decodeIfPresent(Int.self, forKey: .retentionDays) ?? retentionDays
        isPaused = try values.decodeIfPresent(Bool.self, forKey: .isPaused) ?? isPaused
        pausedUntil = try values.decodeIfPresent(Date.self, forKey: .pausedUntil)
        ignoredBundleIDs = try values.decodeIfPresent([String].self, forKey: .ignoredBundleIDs) ?? ignoredBundleIDs
        ignoreConfidential = try values.decodeIfPresent(Bool.self, forKey: .ignoreConfidential) ?? ignoreConfidential
        ignoreTransient = try values.decodeIfPresent(Bool.self, forKey: .ignoreTransient) ?? ignoreTransient
        drawerHeight = try values.decodeIfPresent(Double.self, forKey: .drawerHeight) ?? drawerHeight
        compactCards = try values.decodeIfPresent(Bool.self, forKey: .compactCards) ?? compactCards
        launchAtLogin = try values.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? launchAtLogin
        hasCompletedOnboarding = try values.decodeIfPresent(Bool.self, forKey: .hasCompletedOnboarding) ?? hasCompletedOnboarding
        drawerShortcut = try values.decodeIfPresent(HotkeySetting.self, forKey: .drawerShortcut) ?? drawerShortcut
        nextShortcut = try values.decodeIfPresent(HotkeySetting.self, forKey: .nextShortcut) ?? nextShortcut
        plainTextShortcut = try values.decodeIfPresent(HotkeySetting.self, forKey: .plainTextShortcut) ?? plainTextShortcut
        batchSeparator = try values.decodeIfPresent(String.self, forKey: .batchSeparator) ?? batchSeparator
    }
}

public enum PasteOutcome: Sendable, Equatable { case copiedOnly, sent, failed(String) }

public struct PasteQueue: Sendable {
    public private(set) var items: [UUID] = []
    public private(set) var position = 0
    public init() {}
    public var current: UUID? { items.indices.contains(position) ? items[position] : nil }
    public var remaining: Int { max(0, items.count - position) }
    public mutating func begin(_ ids: [UUID]) { items = ids; position = 0 }
    public mutating func advance() { position = min(items.count, position + 1) }
    public mutating func previous() { position = max(0, position - 1) }
    public mutating func reverseRemaining() { guard position < items.count else { return }; items.replaceSubrange(position..., with: items[position...].reversed()) }
    public mutating func remove(_ id: UUID) { if let i = items.firstIndex(of: id) { items.remove(at: i); if i < position { position -= 1 } } }
    public mutating func move(from: Int, to: Int) { guard items.indices.contains(from), items.indices.contains(to), from >= position, to >= position else { return }; let id = items.remove(at: from); items.insert(id, at: to) }
    public mutating func end() { items = []; position = 0 }
}
