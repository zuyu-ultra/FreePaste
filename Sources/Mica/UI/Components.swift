import SwiftUI
import AppKit
import ImageIO
import UniformTypeIdentifiers
import MicaCore

/// Clean neutral Gallery White / Graphite Obsidian tokens (zero blue cast on surfaces).
enum MicaStyle {
    static let accent = adaptive("FreePasteAccent", 0x1C1C1E, 0xF2F2F7), blue = accent
    static let accentInk = adaptive("FreePasteAccentInk", 0x1C1C1E, 0xF5F5F7)
    static let accentTint = adaptive("FreePasteAccentTint", 0xEFEFF1, 0x2C2C2E)
    static let canvas = adaptive("FreePasteShell", 0xF5F5F6, 0x151517)
    static let card = adaptive("FreePasteSurface", 0xFFFFFF, 0x1F1F22)
    static let raised = adaptive("FreePasteRaised", 0xEBEBED, 0x2B2B2E)
    static let line = adaptive("FreePasteBorder", 0xE4E4E6, 0x333337)
    static let secondary = adaptive("FreePasteSecondary", 0x636366, 0x98989D)
    static let muted = adaptive("FreePasteMuted", 0x8E8E93, 0x76767A)
    static let text = adaptive("FreePasteInk", 0x111111, 0xF5F5F7)

    private static func adaptive(_ name: String, _ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: name) { a in
            let c = a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat((c >> 16) & 255) / 255, green: CGFloat((c >> 8) & 255) / 255, blue: CGFloat(c & 255) / 255, alpha: 1)
        })
    }
    static func color(_ hex: String) -> Color {
        let v = UInt64(hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted), radix: 16) ?? 0x1426E8
        return Color(red: Double((v >> 16) & 255) / 255, green: Double((v >> 8) & 255) / 255, blue: Double(v & 255) / 255)
    }
}

struct Hairline: View { var vertical = false; var body: some View { Rectangle().fill(MicaStyle.line).frame(width: vertical ? 1 : nil, height: vertical ? nil : 1).accessibilityHidden(true) } }
struct MicaMark: View { var size: CGFloat = 36; var body: some View { Image(nsImage: NSApp.applicationIconImage).resizable().interpolation(.high).scaledToFit().frame(width: size, height: size).accessibilityLabel("FreePaste") } }
struct KeyBadge: View { let label: String; var body: some View { Text(label).font(.system(size: 10, design: .monospaced)).foregroundStyle(MicaStyle.secondary).padding(.horizontal, 5).padding(.vertical, 3).background(MicaStyle.raised.opacity(0.8), in: RoundedRectangle(cornerRadius: 5)) } }

extension View {
    func surfaceCard(_ r: CGFloat = 16, fill: Color = MicaStyle.card, stroke: Color = MicaStyle.line, width: CGFloat = 1) -> some View {
        background(fill, in: RoundedRectangle(cornerRadius: r, style: .continuous)).clipShape(RoundedRectangle(cornerRadius: r, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: r, style: .continuous).strokeBorder(stroke, lineWidth: width).allowsHitTesting(false))
    }
    func capsuleChrome(fill: Color = MicaStyle.card, stroke: Color = MicaStyle.line, width: CGFloat = 1) -> some View {
        background(fill, in: Capsule()).overlay(Capsule().strokeBorder(stroke, lineWidth: width).allowsHitTesting(false))
    }
    func boardDropTarget(_ model: AppModel, board: Pinboard) -> some View {
        contextMenu { BoardContextMenu(model: model, board: board) }
            .dropDestination(for: String.self) { vals, _ in let ids = vals.compactMap(UUID.init(uuidString:)); guard !ids.isEmpty else { return false }; model.addItemsToBoard(ids, boardID: board.id); return true }
    }
    func micaErrorAlert(_ model: AppModel) -> some View { modifier(MicaErrorModifier(model: model)) }
}

struct IconButton: View {
    let symbol, help: String; var active = false; let action: () -> Void; @State private var hovering = false
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13, weight: .medium)).foregroundStyle(active ? MicaStyle.text : hovering ? MicaStyle.text : MicaStyle.secondary)
                .frame(width: 30, height: 30).surfaceCard(9, fill: active ? MicaStyle.accentTint : hovering ? MicaStyle.raised : .clear, stroke: active ? MicaStyle.line : .clear, width: 0.8)
        }.buttonStyle(.plain).onHover { hovering = $0 }.help(help).accessibilityLabel(help)
    }
}

@MainActor func kindLabel(_ kind: ClipKind, model: AppModel) -> String {
    switch kind { case .text: model.t("Text", "文本"); case .richText: model.t("Rich text", "富文本"); case .link: model.t("Link", "链接"); case .image: model.t("Image", "图片"); case .file: model.t("File", "文件"); case .color: model.t("Color", "颜色") }
}

struct SearchBar: View {
    @Bindable var model: AppModel; var drawer = false; @FocusState private var focused: Bool
    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: "magnifyingglass").font(.system(size: 13, weight: .medium)).foregroundStyle(focused ? MicaStyle.text : MicaStyle.secondary)
            TextField(model.t("Search · Pinyin · img: / app:", "搜索内容、拼音或 img: / app:"), text: $model.searchText).textFieldStyle(.plain).font(.system(size: 13)).focused($focused).accessibilityLabel(model.t("Search clipboard history", "搜索剪贴板历史"))
            if !model.searchText.isEmpty { Button { model.searchText = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }.buttonStyle(.plain).accessibilityLabel(model.t("Clear search", "清除搜索")) }
            IconButton(symbol: "line.3.horizontal.decrease", help: model.t("Filters", "筛选"), active: model.showFilters || model.kindFilter != nil || model.sourceFilter != nil || model.dateFilter != 0) { withAnimation(.snappy(duration: 0.18)) { model.showFilters.toggle() } }
        }.padding(.leading, 13).padding(.trailing, 5).padding(.vertical, 4)
            .surfaceCard(12, fill: drawer ? MicaStyle.card : MicaStyle.canvas, stroke: focused ? MicaStyle.text.opacity(0.32) : MicaStyle.line, width: focused ? 1.1 : 0.8)
            .animation(.easeOut(duration: 0.14), value: focused)
            .onReceive(NotificationCenter.default.publisher(for: .init("MicaFocusSearch"))) { if ($0.userInfo?["drawer"] as? Bool) == drawer { focused = true } }
    }
}

struct FilterBar: View {
    @Bindable var model: AppModel
    var body: some View {
        HStack(spacing: 10) {
            Picker(model.t("Type", "类型"), selection: $model.kindFilter) { Text(model.t("All types", "全部类型")).tag(Optional<ClipKind>.none); ForEach(ClipKind.allCases, id: \.self) { Text(kindLabel($0, model: model)).tag(Optional($0)) } }.frame(maxWidth: 145)
            Picker(model.t("App", "应用"), selection: $model.sourceFilter) { Text(model.t("All apps", "全部应用")).tag(Optional<String>.none); ForEach(model.sources) { Text($0.name).tag(Optional($0.bundleID)) } }.frame(maxWidth: 175)
            Picker(model.t("Date", "时间"), selection: $model.dateFilter) {
                ForEach([(0, model.t("Any time", "不限时间")), (-15, model.t("Last 15 min", "最近 15 分钟")), (-60, model.t("Last 1 hour", "最近 1 小时")), (1, model.t("Today", "今天")), (7, model.t("Last 7 days", "最近 7 天")), (30, model.t("Last 30 days", "最近 30 天"))], id: \.0) { Text($0.1).tag($0.0) }
            }.frame(maxWidth: 165)
            Button(model.t("Reset", "重置")) { model.clearSearchAndFilters() }.buttonStyle(.plain).foregroundStyle(MicaStyle.accentInk); Spacer(minLength: 0)
        }.font(.system(size: 11)).controlSize(.small).tint(MicaStyle.accent)
    }
}

struct BoardChip: View {
    let title, symbol: String; var color = MicaStyle.accent; let selected: Bool; let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: symbol).font(.system(size: symbol == "circle.fill" ? 6 : 11)).foregroundStyle(symbol == "circle.fill" ? color : selected ? MicaStyle.text : MicaStyle.secondary)
                Text(title).font(.system(size: 12, weight: .medium)).lineLimit(1)
            }.foregroundStyle(selected ? MicaStyle.text : MicaStyle.secondary).padding(.horizontal, 12).padding(.vertical, 7)
                .capsuleChrome(fill: selected ? MicaStyle.card : .clear, stroke: selected ? MicaStyle.line : .clear, width: 0.9)
                .shadow(color: selected ? .black.opacity(0.05) : .clear, radius: 2, y: 1)
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }
}

enum AppTintColor {
    static let fallbackHex: UInt32 = 0x4F56D9

    static let palette: [UInt32] = [
        0x2563EB, 0x0EA5E9, 0x0D9488, 0x10B981, 0x16A34A, 0xD97706,
        0xF97316, 0xEF4444, 0xEC4899, 0xA855F7, 0x6366F1, 0x06B6D4
    ]

    private static let byBundleID: [String: UInt32] = [
        "com.apple.safari": 0x0EA5E9, "com.apple.safari.technologypreview": 0x6366F1,
        "com.google.chrome": 0xEA4335, "com.google.chrome.canary": 0xF59E0B,
        "org.mozilla.firefox": 0xF97316, "org.mozilla.firefoxdeveloperedition": 0x2563EB,
        "company.thebrowser.browser": 0x6366F1, "com.microsoft.edgemac": 0x0D9488, "com.brave.browser": 0xEA580C,
        "com.apple.finder": 0x06B6D4, "com.apple.notes": 0xEAB308, "com.apple.reminders": 0xFB7185,
        "com.apple.ical": 0xDC2626, "com.apple.mail": 0x2563EB, "com.apple.mobilesms": 0x22C55E,
        "com.apple.preview": 0x0891B2, "com.apple.music": 0xEC4899, "com.apple.terminal": 0x10B981,
        "com.apple.dt.xcode": 0x4F46E5, "com.apple.iwork.keynote": 0x0EA5E9, "com.apple.iwork.pages": 0xF97316, "com.apple.iwork.numbers": 0x16A34A,
        "com.tencent.xinwechat": 0x07C160, "com.tencent.qq": 0x12B7F5,
        "com.bytedance.lark": 0x00B8A9, "com.electron.lark": 0x00B8A9, "com.larksuite.larkapp": 0x00B8A9,
        "com.alibaba.dingtalkmac": 0x0089FF, "ru.keepcoder.telegram": 0x2AABEE, "org.telegram.desktop": 0x2AABEE,
        "com.tinyspeck.slackmacgap": 0xC026D3, "com.hnc.discord": 0x5865F2,
        "com.figma.desktop": 0x8B5CF6, "com.bohemiancoding.sketch3": 0xF59E0B,
        "com.microsoft.vscode": 0x0284C7, "com.microsoft.vscodeinsiders": 0x14B8A6,
        "com.todesktop.230313mzl4w4u92": 0x7C3AED, "dev.zed.zed": 0xD97706,
        "com.googlecode.iterm2": 0x059669, "dev.warp.warp-stable": 0x14B8A6, "com.mitchellh.ghostty": 0x4338CA,
        "org.alacritty": 0xEA580C, "net.kovidgoyal.kitty": 0xDB2777, "com.github.wez.wezterm": 0x0F766E,
        "notion.id": 0x64748B, "md.obsidian": 0x7E22CE, "com.linear": 0x5E6AD2,
        "com.spotify.client": 0x1DB954, "local.joey.mica": 0x1426E8
    ]

    private static let byName: [String: UInt32] = [
        "safari": 0x0EA5E9, "google chrome": 0xEA4335, "chrome": 0xEA4335, "firefox": 0xF97316, "arc": 0x6366F1,
        "finder": 0x06B6D4, "访达": 0x06B6D4, "notes": 0xEAB308, "备忘录": 0xEAB308,
        "mail": 0x2563EB, "邮件": 0x2563EB, "messages": 0x22C55E, "信息": 0x22C55E,
        "wechat": 0x07C160, "微信": 0x07C160, "qq": 0x12B7F5,
        "feishu": 0x00B8A9, "飞书": 0x00B8A9, "lark": 0x00B8A9, "dingtalk": 0x0089FF, "钉钉": 0x0089FF,
        "telegram": 0x2AABEE, "slack": 0xC026D3, "discord": 0x5865F2, "figma": 0x8B5CF6, "xcode": 0x4F46E5,
        "code": 0x0284C7, "visual studio code": 0x0284C7, "cursor": 0x7C3AED,
        "terminal": 0x10B981, "终端": 0x10B981, "iterm2": 0x059669, "iterm": 0x059669, "warp": 0x14B8A6,
        "notion": 0x64748B, "obsidian": 0x7E22CE, "spotify": 0x1DB954, "music": 0xEC4899, "音乐": 0xEC4899,
        "freepaste": 0x1426E8, "mica": 0x1426E8
    ]

    static func color(hex: UInt32) -> Color {
        Color(red: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255)
    }

    static func resolveHex(bundleID: String, name: String, icon: () -> NSImage? = { nil }) -> UInt32 {
        let bid = bundleID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let nm = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let hex = byBundleID[bid] { return hex }
        if bid.hasPrefix("com.jetbrains.") { return 0xE11D48 }
        if bid.hasPrefix("com.microsoft.word") { return 0x2563EB }
        if bid.hasPrefix("com.microsoft.excel") { return 0x16A34A }
        if bid.hasPrefix("com.microsoft.powerpoint") { return 0xEA580C }
        if let hex = byName[nm] { return hex }
        if let img = icon(), let hex = dominantHex(from: img) { return hex }
        let key = bid.isEmpty ? nm : bid
        guard !key.isEmpty else { return fallbackHex }
        var h: UInt64 = 14695981039346656037
        for b in key.utf8 { h ^= UInt64(b); h &*= 1099511628211 }
        return palette[Int(h % UInt64(palette.count))]
    }

    static func dominantHex(from image: NSImage) -> UInt32? {
        let dim = 16
        var px = [UInt8](repeating: 0, count: dim * dim * 4)
        guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: &px, width: dim, height: dim, bitsPerComponent: 8, bytesPerRow: dim * 4, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        var rect = NSRect(x: 0, y: 0, width: dim, height: dim)
        guard let cg = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: dim, height: dim))

        let bins = 18
        var binW = [Double](repeating: 0, count: bins), binCos = binW, binSin = binW, binS = binW, binL = binW
        for i in 0..<(dim * dim) {
            let o = i * 4, a = Double(px[o + 3]) / 255
            guard a >= 0.35 else { continue }
            let r = min(1, Double(px[o]) / 255 / a), g = min(1, Double(px[o + 1]) / 255 / a), b = min(1, Double(px[o + 2]) / 255 / a)
            let hi = max(r, max(g, b)), lo = min(r, min(g, b)), d = hi - lo, l = (hi + lo) * 0.5
            guard d > 0.001, l >= 0.14, l <= 0.88 else { continue }
            let s = d / (1 - abs(2 * l - 1))
            guard s >= 0.24 else { continue }
            var h: Double
            if hi == r { h = ((g - b) / d).truncatingRemainder(dividingBy: 6) }
            else if hi == g { h = (b - r) / d + 2 }
            else { h = (r - g) / d + 4 }
            h /= 6; if h < 0 { h += 1 }
            let w = a * s * s * max(0.15, 1 - abs(l - 0.50) * 1.4)
            let idx = Int(h * Double(bins)) % bins, ang = h * 2 * .pi
            binW[idx] += w; binCos[idx] += w * cos(ang); binSin[idx] += w * sin(ang); binS[idx] += w * s; binL[idx] += w * l
        }
        guard let best = (0..<bins).max(by: { binW[$0] < binW[$1] }), binW[best] >= 3.0 else { return nil }
        var h = atan2(binSin[best], binCos[best]) / (2 * .pi); if h < 0 { h += 1 }
        let s = min(0.84, max(0.56, binS[best] / binW[best]))
        let l = min(0.54, max(0.42, binL[best] / binW[best]))
        let c = (1 - abs(2 * l - 1)) * s, x = c * (1 - abs((h * 6).truncatingRemainder(dividingBy: 2) - 1)), m = l - c * 0.5
        let (rr, gg, bb): (Double, Double, Double) = switch Int(h * 6) % 6 {
        case 0: (c, x, 0); case 1: (x, c, 0); case 2: (0, c, x); case 3: (0, x, c); case 4: (x, 0, c); default: (c, 0, x)
        }
        let R = UInt32(min(255, max(0, Int(((rr + m) * 255).rounded()))))
        let G = UInt32(min(255, max(0, Int(((gg + m) * 255).rounded()))))
        let B = UInt32(min(255, max(0, Int(((bb + m) * 255).rounded()))))
        return (R << 16) | (G << 8) | B
    }
}

@MainActor final class IconCache {
    static let shared = IconCache()
    private let thumbs = NSCache<NSString, NSImage>()
    private var appIcons: [String: NSImage] = [:], missingApps: Set<String> = [], fileIcons: [String: NSImage] = [:], appColors: [String: Color] = [:]
    init() { thumbs.countLimit = 180; thumbs.totalCostLimit = 128 * 1024 * 1024 }
    func thumb(for k: String) -> NSImage? { thumbs.object(forKey: k as NSString) }
    func setThumb(_ img: NSImage, for k: String, cost: Int) { thumbs.setObject(img, forKey: k as NSString, cost: cost) }
    func appIcon(for id: String) -> NSImage? {
        if let i = appIcons[id] { return i }; guard !missingApps.contains(id) else { return nil }
        guard let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { missingApps.insert(id); return nil }
        let i = NSWorkspace.shared.icon(forFile: u.path); appIcons[id] = i; return i
    }
    func appColor(bundleID: String, name: String) -> Color {
        let k = "\(bundleID)\u{1F}\(name)"
        if let c = appColors[k] { return c }
        let hex = AppTintColor.resolveHex(bundleID: bundleID, name: name) { bundleID.isEmpty ? nil : self.appIcon(for: bundleID) }
        let c = AppTintColor.color(hex: hex); appColors[k] = c; return c
    }
    func fileIcon(forExtension ext: String) -> NSImage { let k = ext.lowercased(); if let i = fileIcons[k] { return i }; let i = NSWorkspace.shared.icon(for: UTType(filenameExtension: k) ?? .data); fileIcons[k] = i; return i }
}

private struct DecodedThumbnail: @unchecked Sendable { let image: CGImage }

struct ClipThumbnail: View {
    let url: URL?; var fit: ContentMode = .fill; var maximumPixelSize = 720; @State private var thumbnail: NSImage?
    var body: some View {
        GeometryReader { g in
            Group {
                if let thumbnail { Image(nsImage: thumbnail).resizable().aspectRatio(contentMode: fit) }
                else { ZStack { Color.primary.opacity(0.025); Image(systemName: "photo").font(.system(size: 28, weight: .ultraLight)).foregroundStyle(.tertiary) } }
            }.frame(width: g.size.width, height: g.size.height).clipped()
        }.task(id: url) {
            thumbnail = nil; guard let url else { return }
            let key = "\(url.path):\(maximumPixelSize)"; if let c = IconCache.shared.thumb(for: key) { thumbnail = c; return }
            let px = maximumPixelSize
            let dec = await Task.detached(priority: .utility) { () -> DecodedThumbnail? in
                guard let s = CGImageSourceCreateWithURL(url as CFURL, nil),
                      let i = CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: px, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCacheImmediately: true] as CFDictionary) else { return nil }
                return DecodedThumbnail(image: i)
            }.value
            guard !Task.isCancelled, let dec else { return }
            let img = NSImage(cgImage: dec.image, size: NSSize(width: dec.image.width, height: dec.image.height))
            IconCache.shared.setThumb(img, for: key, cost: Int(img.size.width * img.size.height) * 4); thumbnail = img
        }
    }
}

struct SourceIcon: View {
    let bundleID: String; var size: CGFloat = 16
    var body: some View {
        Group {
            if let i = IconCache.shared.appIcon(for: bundleID) { Image(nsImage: i).resizable().interpolation(.high) }
            else { Image(systemName: "app.dashed").resizable().scaledToFit().foregroundStyle(.secondary).padding(1) }
        }.frame(width: size, height: size).accessibilityHidden(true)
    }
}

func clipAge(_ date: Date, chinese: Bool, now: Date = .now) -> String {
    let m = max(0, Int(now.timeIntervalSince(date) / 60))
    if m < 1 { return chinese ? "刚刚" : "Just now" }; if m < 60 { return chinese ? "\(m) 分钟前" : "\(m)m ago" }
    if m < 1440 { return chinese ? "\(m / 60) 小时前" : "\(m / 60)h ago" }; if m < 10080 { return chinese ? "\(m / 1440) 天前" : "\(m / 1440)d ago" }
    return date.formatted(.dateTime.month(.abbreviated).day().locale(Locale(identifier: chinese ? "zh-Hans" : "en")))
}

struct ClipInteraction: ViewModifier {
    @Bindable var model: AppModel; let item: ClipItem; let selected: Bool
    func body(content: Content) -> some View {
        content
            .onTapGesture(count: 2) { model.select(item); Task { await model.pasteItem(id: item.id) } }
            .onTapGesture { model.select(item, extend: NSEvent.modifierFlags.contains(.command), range: NSEvent.modifierFlags.contains(.shift)) }
            .draggable(item.id.uuidString).contextMenu { ClipContextMenu(model: model, item: item) }
            .accessibilityElement(children: .combine).accessibilityLabel("\(kindLabel(item.kind, model: model)), \(item.title), \(item.sourceName)")
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton).accessibilityAction { model.select(item) }
            .accessibilityAction(named: model.t("Paste", "粘贴")) { model.select(item); Task { await model.pasteItem(id: item.id) } }.help(model.t("Double-click to paste", "双击粘贴"))
    }
}

struct ClipCard: View {
    @Bindable var model: AppModel; let item: ClipItem; var index: Int? = nil, compact = false, drawer = false
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var colorScheme
    private var selected: Bool { model.selectedIDs.contains(item.id) }
    private var isDark: Bool { colorScheme == .dark }
    private var appColor: Color { IconCache.shared.appColor(bundleID: item.sourceBundleID, name: item.sourceName) }
    private var q: String { drawer ? "" : model.searchText }
    private var customTitle: String? { let t = item.title.trimmingCharacters(in: .whitespacesAndNewlines), s = item.text.trimmingCharacters(in: .whitespacesAndNewlines); return !t.isEmpty && !s.hasPrefix(t) ? t : nil }
    private var colorVal: UInt64 { UInt64((item.colorHex ?? item.text).trimmingCharacters(in: CharacterSet.alphanumerics.inverted), radix: 16) ?? 0x1426E8 }
    private var colorInk: Color { func l(_ c: UInt64) -> Double { let v = Double(c) / 255; return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }; return (0.2126 * l((colorVal >> 16) & 255) + 0.7152 * l((colorVal >> 8) & 255) + 0.0722 * l(colorVal & 255)) > 0.179 ? .black : .white }
    private var cardStroke: Color {
        if selected { return drawer ? MicaStyle.text.opacity(isDark ? 0.85 : 0.72) : MicaStyle.text.opacity(0.75) }
        if contrast == .increased { return drawer ? appColor.opacity(isDark ? 0.80 : 0.72) : MicaStyle.secondary }
        if hovering { return drawer ? appColor.opacity(isDark ? 0.78 : 0.65) : MicaStyle.text.opacity(0.35) }
        return drawer ? appColor.opacity(isDark ? 0.38 : 0.28) : MicaStyle.line
    }
    private var cardStrokeWidth: CGFloat {
        if selected { return drawer ? 1.75 : 1.5 }
        if contrast == .increased { return 1.2 }
        if hovering && drawer { return 1.25 }
        return drawer ? 0.9 : 0.8
    }
    private var cardShadow: Color {
        if selected { return .black.opacity(drawer ? (isDark ? 0.34 : 0.14) : 0.10) }
        if hovering { return .black.opacity(drawer ? (isDark ? 0.22 : 0.09) : 0.07) }
        return drawer ? .black.opacity(isDark ? 0.12 : 0.04) : .clear
    }
    private var footerBackground: Color {
        if drawer { return appColor.opacity(selected ? (isDark ? 0.24 : 0.16) : (isDark ? 0.18 : 0.12)) }
        return selected ? MicaStyle.accentTint.opacity(0.65) : MicaStyle.canvas.opacity(0.55)
    }

    var body: some View {
        GeometryReader { g in
            let fh: CGFloat = drawer ? 28 : 32, ph = max(0, g.size.height - fh), c = compact || (drawer ? ph < 130 : g.size.height < 190)
            VStack(spacing: 0) {
                preview(compact: c, height: ph).frame(width: g.size.width, height: ph).background(drawer ? Color.clear : MicaStyle.card).clipped()
                footer.frame(height: fh).background(footerBackground).overlay(alignment: .top) {
                    if drawer { Rectangle().fill(appColor.opacity(isDark ? 0.34 : 0.24)).frame(height: 0.5) }
                }
            }.frame(width: g.size.width, height: g.size.height, alignment: .top)
        }
        .background {
            if drawer {
                ZStack {
                    MicaStyle.card
                    LinearGradient(colors: [appColor.opacity(isDark ? 0.34 : 0.20), appColor.opacity(isDark ? 0.20 : 0.11)], startPoint: .topLeading, endPoint: .bottomTrailing)
                }
            } else {
                MicaStyle.card
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(cardStroke, lineWidth: cardStrokeWidth).allowsHitTesting(false))
        .shadow(color: cardShadow, radius: selected ? 10 : (hovering ? 8 : 3), y: hovering || selected ? 3 : 1)
        .scaleEffect(hovering && !reduceMotion ? 1.006 : 1).contentShape(RoundedRectangle(cornerRadius: 16))
        .onHover { hovering = $0 }.animation(reduceMotion ? nil : .snappy(duration: 0.16), value: hovering).animation(reduceMotion ? nil : .snappy(duration: 0.16), value: selected)
        .modifier(ClipInteraction(model: model, item: item, selected: selected))
    }

    private var footer: some View {
        HStack(spacing: 6) {
            HStack(spacing: 6) { SourceIcon(bundleID: item.sourceBundleID, size: 13); SearchHighlightedText(sourceLabel, query: q).font(.system(size: drawer ? 10 : 11, weight: drawer ? .medium : .regular)).foregroundStyle(drawer ? MicaStyle.text.opacity(0.84) : MicaStyle.secondary).lineLimit(1) }.layoutPriority(-1)
            Spacer(minLength: 3)
            Text(clipAge(item.copiedAt, chinese: model.isChinese, now: model.clockMinute)).font(.system(size: 10, design: .monospaced)).foregroundStyle(drawer ? MicaStyle.text.opacity(0.58) : MicaStyle.muted).lineLimit(1).fixedSize()
            HStack(spacing: 6) {
                if !item.boardIDs.isEmpty { Image(systemName: "pin.fill").font(.system(size: 9)).foregroundStyle(drawer ? MicaStyle.text.opacity(0.76) : MicaStyle.accentInk) }
                if let index, index < 9 { Text("⌘\(index + 1)").font(.system(size: 10, weight: .medium, design: .monospaced)).foregroundStyle(selected ? MicaStyle.accentInk : drawer ? MicaStyle.text.opacity(0.64) : MicaStyle.muted) }
            }.fixedSize()
        }.padding(.horizontal, drawer ? 10 : 12).frame(maxWidth: .infinity)
    }

    private func snip(_ s: String, _ lim: Int = 60) -> String { q.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? s : SearchPresentation.snippet(s, query: q, limit: lim, leadingContext: 8) }
    private var sourceLabel: String { !SearchPresentation.normalizedQuery(q).isEmpty && SearchPresentation.matchRanges(in: item.sourceName, query: q).isEmpty && !SearchPresentation.matchRanges(in: item.sourceBundleID, query: q).isEmpty ? SearchPresentation.snippet(item.sourceBundleID, query: q, limit: 34, leadingContext: 6) : item.sourceName }
    private var displayFileName: String {
        if !SearchPresentation.normalizedQuery(q).isEmpty, let f = item.files.first(where: { !SearchPresentation.matchRanges(in: $0.name, query: q).isEmpty }) { return snip(f.name, compact ? 42 : 60) }
        return !SearchPresentation.matchRanges(in: item.title, query: q).isEmpty ? snip(item.title, compact ? 42 : 60) : (item.files.first?.name ?? item.title)
    }

    @ViewBuilder private func preview(compact: Bool, height: CGFloat) -> some View {
        switch item.kind {
        case .image:
            ClipThumbnail(url: model.imageURL(item), fit: .fill).overlay(alignment: .bottomLeading) {
                if !drawer {
                    let ex = SearchPresentation.excerpt(for: item, query: q, limit: 110, leadingContext: 12), ocr = ex.isMatch && ex.origin == .ocr
                    if ocr || !item.title.isEmpty {
                        HStack(alignment: .firstTextBaseline, spacing: 7) {
                            if ocr { Text("OCR").font(.system(size: 9, weight: .medium, design: .monospaced)).foregroundStyle(MicaStyle.accentInk).fixedSize() }
                            SearchHighlightedText(ocr ? ex.text : snip(item.title, 42), query: q).font(.system(size: 11, weight: .medium)).lineLimit(ocr ? 2 : 1).foregroundStyle(MicaStyle.text).frame(maxWidth: .infinity, alignment: .leading)
                        }.padding(.horizontal, 12).padding(.vertical, 8).background(.regularMaterial)
                    }
                }
            }
        case .color:
            MicaStyle.color(item.colorHex ?? item.text).overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 6) {
                    if (!compact || !q.isEmpty), let customTitle { SearchHighlightedText(snip(customTitle, compact ? 42 : 60), query: q).font(.system(size: 12, weight: .medium)).lineLimit(1) }
                    Text((item.colorHex ?? item.text).uppercased()).font(.system(size: compact ? 22 : 27, weight: .medium, design: .monospaced)).tracking(-0.6).lineLimit(1)
                    if !compact { Text("RGB  \((colorVal >> 16) & 255)   \((colorVal >> 8) & 255)   \(colorVal & 255)").font(.system(size: 10, design: .monospaced)).opacity(0.78) }
                }.foregroundStyle(colorInk).padding(compact ? 12 : 16)
            }
        case .link: linkPreview(compact: compact, height: height)
        case .file:
            let icon = IconCache.shared.fileIcon(forExtension: (item.files.first?.name as NSString?)?.pathExtension ?? ""), horiz = height < (compact ? 108 : 144), sz: CGFloat = horiz ? 28 : (compact ? 32 : 52)
            (horiz ? AnyLayout(HStackLayout(spacing: 10)) : AnyLayout(VStackLayout(spacing: 8))) {
                Image(nsImage: icon).resizable().interpolation(.high).frame(width: sz, height: sz)
                VStack(alignment: horiz ? .leading : .center, spacing: 3) {
                    SearchHighlightedText(displayFileName, query: q).font(.system(size: 13, weight: .medium)).lineLimit(horiz || compact ? 1 : 2).multilineTextAlignment(horiz ? .leading : .center)
                    if item.files.count > 1 { Text(model.t("+\(item.files.count - 1) more files", "另有 \(item.files.count - 1) 个文件")).font(.system(size: compact ? 10 : 11)).foregroundStyle(drawer ? MicaStyle.text.opacity(0.68) : MicaStyle.secondary).lineLimit(1) }
                }
                if horiz { Spacer(minLength: 0) }
            }.padding(.horizontal, horiz ? 12 : 16).padding(.vertical, horiz ? 7 : 12).frame(maxWidth: .infinity, maxHeight: .infinity)
        default:
            let pad: CGFloat = compact ? 10 : 14, sp: CGFloat = compact ? 6 : 9, th: CGFloat = customTitle == nil ? 0 : (compact ? 16 : 36) + sp, lh: CGFloat = compact ? 17.5 : 21, ls: CGFloat = compact ? 3 : 4
            let lines = max(1, min(drawer ? 18 : compact ? 6 : 9, Int((max(0, height - pad * 2 - th) + ls) / lh)))
            VStack(alignment: .leading, spacing: sp) {
                if let customTitle { SearchHighlightedText(snip(customTitle, compact ? 42 : 60), query: q).font(.system(size: compact ? 13 : 15, weight: .medium)).tracking(-0.2).lineLimit(compact ? 1 : 2) }
                SearchHighlightedText(q.isEmpty ? String(item.text.prefix(1400)) : SearchPresentation.snippet(item.text, query: q, limit: max(100, lines * 38)), query: q)
                    .font(.system(size: compact ? 12 : 14)).lineLimit(lines).truncationMode(.tail).lineSpacing(ls).foregroundStyle(MicaStyle.text.opacity(0.9)).frame(maxWidth: .infinity, alignment: .topLeading)
            }.padding(.horizontal, compact ? 10 : 16).padding(.vertical, pad).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func linkPreview(compact: Bool, height: CGFloat) -> some View {
        let url = URL(string: item.text), host = url?.host?.replacingOccurrences(of: "www.", with: "")
        let addr: String = {
            if !q.isEmpty { return SearchPresentation.snippet(item.text, query: q, limit: 160, leadingContext: 12) }
            if customTitle != nil { return item.text.removingPercentEncoding ?? item.text }
            guard let url, host != nil else { return "" }; let p = url.path.removingPercentEncoding ?? url.path
            return (p == "/" ? "" : p) + (url.query.map { "?" + $0 } ?? "") + (url.fragment.map { "#" + $0 } ?? "")
        }()
        return VStack(alignment: .leading, spacing: compact ? 8 : 12) {
            SearchHighlightedText(snip(customTitle ?? host ?? item.text, compact ? 42 : 60), query: q)
                .font(.system(size: compact ? (drawer ? 14 : 15) : (drawer ? 17 : 18), weight: .medium)).tracking(-0.3).foregroundStyle(MicaStyle.text).lineLimit((drawer ? height < 130 : compact) ? 2 : 3)
            if !drawer { Spacer(minLength: 0) }
            if !addr.isEmpty || !drawer {
                HStack(alignment: .bottom, spacing: 8) {
                    SearchHighlightedText(addr, query: q).font(.system(size: compact ? 11 : 12)).foregroundStyle(drawer ? MicaStyle.text.opacity(0.68) : MicaStyle.secondary).lineSpacing(3).lineLimit((drawer ? height < 130 : compact) ? 2 : 4).truncationMode(drawer ? .middle : .tail).frame(maxWidth: .infinity, alignment: .leading)
                    if !drawer { Image(systemName: "arrow.up.right").font(.system(size: 12, weight: .medium)).foregroundStyle(MicaStyle.accentInk.opacity(0.7)).accessibilityHidden(true) }
                }
            }
            if drawer { Spacer(minLength: 0) }
        }.padding(compact ? 12 : 16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct ClipContextMenu: View {
    @Bindable var model: AppModel; let item: ClipItem
    private func pick() { if !model.selectedIDs.contains(item.id) { model.select(item) } }
    var body: some View {
        Button(model.t("Paste", "粘贴")) { pick(); model.pasteSelected() }
        Button(model.t("Paste as Plain Text", "粘贴为纯文本")) { pick(); model.pasteSelected(plain: true) }.disabled(item.kind == .image || item.kind == .file)
        Button(model.t("Copy", "复制")) { pick(); model.copySelected() }; Divider()
        Button(model.t("Preview", "预览")) { model.showPreview(item) }; Button(model.t("Rename", "重命名")) { model.renameItem(item) }
        if item.kind != .file && item.kind != .image { Button(model.t("Edit a Copy", "编辑副本")) { model.editItem(item) } }
        if item.kind == .image {
            Button(model.t("Rotate a Copy", "旋转副本")) { model.rotateImage(item) }
            Button(model.t("Copy Compressed JPEG", "压缩后复制 (JPEG)")) { model.copyCompressedImage(item) }
            Button(item.ocrText.isEmpty ? model.t("Recognize Text", "识别文字") : model.t("Copy Recognized Text", "复制识别文字")) { model.copyOCR(item) }.disabled(model.isRecognizing(item.id))
        }
        let transforms = ClipTransform.actions(for: item)
        if !transforms.isEmpty {
            Menu(item.kind == .color ? model.t("Copy Color As", "复制颜色格式") : model.t("Transform & Copy", "快捷转换并复制")) {
                let smart = transforms.filter(\.isSmart), extra = transforms.filter { !$0.isSmart }
                ForEach(smart) { a in Button(model.t(a.titleEN, a.titleZH)) { model.copyTransformed(a) } }
                if !smart.isEmpty && !extra.isEmpty { Divider() }
                ForEach(extra) { a in Button(model.t(a.titleEN, a.titleZH)) { model.copyTransformed(a) } }
            }
        }
        if item.kind == .link { Button(model.t("Open Link", "打开链接")) { model.openLink(item) } }
        Menu(model.t("Add to Collection", "加入收藏夹")) { ForEach(model.boards) { b in Button(b.name) { pick(); model.addToBoard(b.id) } }; if model.boards.isEmpty { Button(model.t("New Collection…", "新建收藏夹…")) { model.createBoard() } } }
        if model.selectedBoardID != nil {
            Button(model.t("Move Earlier", "向前移动")) { model.moveItem(item, delta: -1) }; Button(model.t("Move Later", "向后移动")) { model.moveItem(item, delta: 1) }
            Button(model.t("Remove from Collection", "移出收藏夹")) { pick(); model.removeFromCurrentBoard() }
        }
        Button(model.t("Add Selection to Paste Queue", "将所选内容加入粘贴队列")) { pick(); model.beginQueue() }
        #if !APP_STORE
        if item.kind == .file { Button(model.t("Archive File Copies", "归档文件副本")) { pick(); model.archiveSelectedFiles() } }
        #endif
        Button(item.kind == .image ? model.t("Export as PNG…", "导出为 PNG…") : model.t("Export…", "导出…")) { pick(); model.exportSelected() }; Divider()
        Button(model.t("Delete", "删除"), role: .destructive) { pick(); model.deleteSelected() }
    }
}

struct BoardContextMenu: View {
    @Bindable var model: AppModel; let board: Pinboard
    var body: some View {
        Button(model.t("Rename", "重命名")) { model.renameBoard(board) }
        Menu(model.t("Color", "颜色")) { ForEach([("Klein Blue", "克莱因蓝", "#1426E8"), ("Indigo", "靛蓝", "#4F56D9"), ("Teal", "青碧", "#0F8A6E"), ("Violet", "紫色", "#7C5CFF"), ("Rose", "玫瑰", "#D14D72")], id: \.2) { c in Button(model.t(c.0, c.1)) { model.setBoardColor(board, color: c.2) } } }
        Button(model.t("Move Up", "上移")) { model.moveBoard(board, delta: -1) }; Button(model.t("Move Down", "下移")) { model.moveBoard(board, delta: 1) }; Divider()
        Button(model.t("Delete Collection", "删除收藏夹"), role: .destructive) { model.deleteBoard(board) }
    }
}

struct EmptyHistoryView: View {
    @Bindable var model: AppModel; var compact = false
    private var searching: Bool { !model.searchText.isEmpty || model.kindFilter != nil || model.sourceFilter != nil || model.dateFilter != 0 }
    var body: some View {
        VStack(spacing: compact ? 9 : 15) {
            Image(systemName: searching ? "magnifyingglass" : model.selectedBoardID != nil ? "pin" : "square.on.square").font(.system(size: compact ? 27 : 38, weight: .ultraLight)).foregroundStyle(MicaStyle.accentInk)
                .frame(width: compact ? 48 : 74, height: compact ? 48 : 74).background(MicaStyle.accentTint, in: RoundedRectangle(cornerRadius: compact ? 14 : 22, style: .continuous))
            Text(searching ? model.t("Nothing here yet", "没有找到相关内容") : model.selectedBoardID != nil ? model.t("This collection is empty", "收藏夹暂无内容") : model.t("Your clipboard is empty", "还没有复制内容")).font(.system(size: compact ? 15 : 18, weight: .semibold))
            Text(searching ? model.t("Try another word or adjust your filters.", "换个关键词，或调整筛选条件。") : model.selectedBoardID != nil ? model.t("Drag clips into this collection to keep them close.", "将内容拖进收藏夹，随时取用。") : model.t("Copy text, an image, a link or a file to get started.", "复制文本、图片、链接或文件，它们会出现在这里。")).font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 340)
            if !compact && !searching && model.selectedBoardID == nil { Button(model.t("Create a Text Clip", "新建文本")) { model.newText() }.buttonStyle(.bordered) }
            if searching { Button(model.t("Clear search and filters", "清除搜索和筛选")) { model.clearSearchAndFilters() }.buttonStyle(.plain).foregroundStyle(MicaStyle.accentInk).font(.system(size: 12, weight: .medium)) }
        }.padding(compact ? 12 : 28).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct StatusBar: View {
    @Bindable var model: AppModel; var drawer = false
    private var msg: String? { model.errorMessage ?? model.statusMessage ?? (model.settings.isPaused ? model.t("Recording paused", "已暂停记录") : !model.captureStatus.isEmpty ? model.captureStatus : nil) }
    var body: some View {
        HStack(spacing: 7) {
            if model.isBusy { ProgressView().controlSize(.mini) }
            if let msg { if model.settings.isPaused { Image(systemName: "pause.circle").foregroundStyle(MicaStyle.accentInk) }; Text(msg).foregroundStyle(model.errorMessage == nil ? Color.secondary : Color.red).lineLimit(1) }
            else { Text(model.t("\(model.totalCount) clips", "\(model.totalCount) 条内容")).foregroundStyle(.secondary).monospacedDigit() }
            if !model.selectedIDs.isEmpty { Text("·").foregroundStyle(.tertiary); Text(model.t("\(model.selectedIDs.count) selected", "已选 \(model.selectedIDs.count) 项")).foregroundStyle(MicaStyle.secondary) }
            Spacer(minLength: 4)
            if drawer {
                PasteDestinationLabel(model: model).padding(.trailing, 12)
                HStack(spacing: 14) { ForEach([("↓", model.t("Select", "选择")), ("↵", model.t("Paste", "粘贴")), ("esc", model.t("Close", "关闭"))], id: \.0) { k, l in HStack(spacing: 5) { KeyBadge(label: k); Text(l).foregroundStyle(.secondary) } } }
            } else { Image(systemName: "internaldrive").font(.system(size: 10)).foregroundStyle(.secondary); Text(model.t("On this Mac", "本机资料库")).foregroundStyle(.secondary) }
        }.font(.system(size: 11)).padding(.horizontal, 20).frame(height: 30)
    }
}

struct QuickTransformStrip: View {
    @Bindable var model: AppModel; let item: ClipItem
    var body: some View {
        let actions = ClipTransform.actions(for: item).filter(\.isSmart)
        if !actions.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(actions) { a in
                        Button { model.copyTransformed(a) } label: {
                            HStack(spacing: 5) {
                                Image(systemName: a.symbol).font(.system(size: 10, weight: .medium))
                                Text(model.t(a.titleEN, a.titleZH)).lineLimit(1)
                            }.font(.system(size: 11, weight: .medium)).foregroundStyle(MicaStyle.text).padding(.horizontal, 10).frame(height: 26)
                                .capsuleChrome(fill: MicaStyle.accentTint, stroke: MicaStyle.line, width: 0.8)
                        }.buttonStyle(.plain).help(a.result)
                    }
                }
            }
        }
    }
}

struct MicaErrorModifier: ViewModifier {
    @Bindable var model: AppModel
    func body(content: Content) -> some View {
        content.alert(model.t("FreePaste needs your attention", "操作未完成"), isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) { Button(model.t("OK", "好")) { model.errorMessage = nil } } message: { Text(model.errorMessage ?? "") }
    }
}
