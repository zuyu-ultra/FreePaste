import SwiftUI
import AppKit
import ImageIO
import UniformTypeIdentifiers
import MicaCore

enum MicaStyle {
    static let accent = Color(red: 0.988, green: 0.420, blue: 0.176)
    static let blue = accent
    static let canvas = adaptive("FreePasteShell", light: 0xF4F4F7, dark: 0x101011)
    static let card = adaptive("FreePasteSurface", light: 0xFFFFFF, dark: 0x181819)
    static let raised = adaptive("FreePasteRaised", light: 0xECECF0, dark: 0x29292B)
    static let line = adaptive("FreePasteBorder", light: 0xDEDEE5, dark: 0x333335)
    static let secondary = adaptive("FreePasteSecondary", light: 0x676770, dark: 0xAAAAAE)
    static let muted = adaptive("FreePasteMuted", light: 0x777780, dark: 0x85858C)
    static let text = adaptive("FreePasteInk", light: 0x171719, dark: 0xF0F0F2)
    private static func adaptive(_ name: String, light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: name) { appearance in
            let rgb = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat((rgb >> 16) & 255) / 255, green: CGFloat((rgb >> 8) & 255) / 255, blue: CGFloat(rgb & 255) / 255, alpha: 1)
        })
    }
    static func color(_ hex: String) -> Color {
        let value = UInt64(hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted), radix: 16) ?? 0x4778F5
        return Color(red: Double((value >> 16) & 255) / 255, green: Double((value >> 8) & 255) / 255, blue: Double(value & 255) / 255)
    }
}

struct MicaMark: View {
    var size: CGFloat = 36
    var body: some View {
        Image(nsImage: NSApp.applicationIconImage)
            .resizable().interpolation(.high).scaledToFit()
            .frame(width: size, height: size)
            .accessibilityLabel("FreePaste")
    }
}

struct IconButton: View {
    let symbol: String
    let help: String
    var active = false
    let action: () -> Void
    @State private var hovering = false
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13, weight: .medium))
                .foregroundStyle(active ? MicaStyle.text : MicaStyle.secondary)
                .frame(width: 30, height: 30)
                .background(active || hovering ? MicaStyle.raised : .clear, in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(active ? MicaStyle.line : .clear, lineWidth: 0.7))
        }
        .buttonStyle(.plain).onHover { hovering = $0 }.help(help).accessibilityLabel(help)
    }
}

struct KeyBadge: View {
    let label: String
    var body: some View {
        Text(label).font(.system(size: 10, weight: .regular, design: .monospaced)).foregroundStyle(MicaStyle.secondary)
            .padding(.horizontal, 5).padding(.vertical, 3)
            .background(MicaStyle.raised.opacity(0.65), in: RoundedRectangle(cornerRadius: 5))
    }
}

@MainActor func kindLabel(_ kind: ClipKind, model: AppModel) -> String {
    switch kind {
    case .text: return model.t("Text", "文本")
    case .richText: return model.t("Rich text", "富文本")
    case .link: return model.t("Link", "链接")
    case .image: return model.t("Image", "图片")
    case .file: return model.t("File", "文件")
    case .color: return model.t("Color", "颜色")
    }
}

struct SearchBar: View {
    @Bindable var model: AppModel
    var drawer = false
    @FocusState private var focused: Bool
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
            TextField(model.t("Search your clipboard", "搜索剪贴板"), text: $model.searchText)
                .textFieldStyle(.plain).font(.system(size: 13))
                .focused($focused)
                .accessibilityLabel(model.t("Search clipboard history", "搜索剪贴板历史"))
            if !model.searchText.isEmpty {
                Button { model.searchText = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }
                    .buttonStyle(.plain).accessibilityLabel(model.t("Clear search", "清除搜索"))
            }
            IconButton(symbol: "line.3.horizontal.decrease", help: model.t("Filters", "筛选"), active: model.showFilters || model.kindFilter != nil || model.sourceFilter != nil || model.dateFilter != 0) { model.showFilters.toggle() }
        }
        .padding(.leading, 13).padding(.trailing, 5).padding(.vertical, 4)
        .background(MicaStyle.canvas, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(focused ? MicaStyle.secondary.opacity(0.7) : MicaStyle.line, lineWidth: 0.8))
        .onReceive(NotificationCenter.default.publisher(for: .init("MicaFocusSearch"))) { notification in
            if (notification.userInfo?["drawer"] as? Bool) == drawer { focused = true }
        }
    }
}

struct FilterBar: View {
    @Bindable var model: AppModel
    var body: some View {
        HStack(spacing: 10) {
            Picker(model.t("Type", "类型"), selection: $model.kindFilter) {
                Text(model.t("All types", "全部类型")).tag(Optional<ClipKind>.none)
                ForEach(ClipKind.allCases, id: \.self) { kind in Text(kindLabel(kind, model: model)).tag(Optional(kind)) }
            }.frame(maxWidth: 150)
            Picker(model.t("App", "应用"), selection: $model.sourceFilter) {
                Text(model.t("All apps", "全部应用")).tag(Optional<String>.none)
                ForEach(model.sources) { source in Text(source.name).tag(Optional(source.bundleID)) }
            }.frame(maxWidth: 180)
            Picker(model.t("Date", "日期"), selection: $model.dateFilter) {
                Text(model.t("Any time", "不限时间")).tag(0)
                Text(model.t("Today", "今天")).tag(1)
                Text(model.t("Last 7 days", "最近 7 天")).tag(7)
                Text(model.t("Last 30 days", "最近 30 天")).tag(30)
            }.frame(maxWidth: 170)
            Button(model.t("Reset", "重置")) { model.kindFilter = nil; model.sourceFilter = nil; model.dateFilter = 0; model.searchText = "" }
                .buttonStyle(.plain).foregroundStyle(MicaStyle.blue)
            Spacer(minLength: 0)
        }.font(.system(size: 11)).controlSize(.small).tint(MicaStyle.secondary)
    }
}

struct BoardChip: View {
    let title: String
    let symbol: String
    var color = MicaStyle.blue
    let selected: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: symbol).font(.system(size: symbol == "circle.fill" ? 6 : 11, weight: .regular)).foregroundStyle(symbol == "circle.fill" ? color : MicaStyle.secondary)
                Text(title).font(.system(size: 12, weight: .medium)).lineLimit(1)
            }
                .foregroundStyle(selected ? MicaStyle.text : MicaStyle.secondary).padding(.horizontal, 12).padding(.vertical, 7)
                .background(selected ? MicaStyle.raised : .clear, in: Capsule())
                .overlay(Capsule().strokeBorder(selected ? MicaStyle.line : .clear, lineWidth: 0.7))
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }
}

@MainActor
private final class ThumbnailCache {
    static let shared = ThumbnailCache()
    private let cache = NSCache<NSString, NSImage>()
    init() { cache.countLimit = 120; cache.totalCostLimit = 96 * 1024 * 1024 }
    func image(for key: String) -> NSImage? { cache.object(forKey: key as NSString) }
    func insert(_ image: NSImage, for key: String, cost: Int) { cache.setObject(image, forKey: key as NSString, cost: cost) }
}

private struct DecodedThumbnail: @unchecked Sendable {
    // CGImage is immutable; its pixels are decoded before crossing to the main actor.
    let image: CGImage
}

struct ClipThumbnail: View {
    let url: URL?
    var fit: ContentMode = .fill
    var maximumPixelSize = 720
    @State private var thumbnail: NSImage?
    var body: some View {
        GeometryReader { geo in
            Group {
                if let thumbnail { Image(nsImage: thumbnail).resizable().aspectRatio(contentMode: fit) }
                else { ZStack { Color.primary.opacity(0.025); Image(systemName: "photo").font(.system(size: 28, weight: .ultraLight)).foregroundStyle(.tertiary) } }
            }.frame(width: geo.size.width, height: geo.size.height).clipped()
        }
        .task(id: url) {
            thumbnail = nil
            guard let url else { return }
            let key = "\(url.path):\(maximumPixelSize)"
            if let cached = ThumbnailCache.shared.image(for: key) { thumbnail = cached; return }
            let pixelSize = maximumPixelSize
            let decoded = await Task.detached(priority: .utility) { () -> DecodedThumbnail? in
                guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                      let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceThumbnailMaxPixelSize: pixelSize,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceShouldCacheImmediately: true
                      ] as CFDictionary) else { return nil }
                return DecodedThumbnail(image: image)
            }.value
            guard !Task.isCancelled, let decoded else { return }
            let image = NSImage(cgImage: decoded.image, size: NSSize(width: decoded.image.width, height: decoded.image.height))
            ThumbnailCache.shared.insert(image, for: key, cost: Int(image.size.width * image.size.height) * 4); thumbnail = image
        }
    }
}

@MainActor
private final class SourceIconCache {
    static let shared = SourceIconCache()
    private var icons: [String: NSImage] = [:]
    private var missing: Set<String> = []
    func icon(for bundleID: String) -> NSImage? {
        if let icon = icons[bundleID] { return icon }
        guard !missing.contains(bundleID) else { return nil }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            missing.insert(bundleID); return nil
        }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icons[bundleID] = icon
        return icon
    }
}

struct SourceIcon: View {
    let bundleID: String
    var size: CGFloat = 16
    var body: some View {
        Group {
            if let icon = SourceIconCache.shared.icon(for: bundleID) { Image(nsImage: icon).resizable().interpolation(.high) }
            else { Image(systemName: "app.dashed").resizable().scaledToFit().foregroundStyle(.secondary).padding(1) }
        }.frame(width: size, height: size).accessibilityHidden(true)
    }
}

struct SourceLabel: View {
    let item: ClipItem
    var small = false
    var body: some View {
        HStack(spacing: 6) {
            SourceIcon(bundleID: item.sourceBundleID, size: small ? 13 : 16)
            Text(item.sourceName).lineLimit(1)
        }.font(.system(size: small ? 10 : 11)).foregroundStyle(.secondary)
    }
}

/// Minute-level timestamps keep a quiet, stable card footer while browsing.
func clipAge(_ date: Date, chinese: Bool, now: Date = .now) -> String {
    let minutes = max(0, Int(now.timeIntervalSince(date) / 60))
    if minutes < 1 { return chinese ? "刚刚" : "Just now" }
    if minutes < 60 { return chinese ? "\(minutes) 分钟前" : "\(minutes)m ago" }
    if minutes < 1440 { return chinese ? "\(minutes / 60) 小时前" : "\(minutes / 60)h ago" }
    let days = minutes / 1440
    if days < 7 { return chinese ? "\(days) 天前" : "\(days)d ago" }
    return date.formatted(.dateTime.month(.abbreviated).day().locale(Locale(identifier: chinese ? "zh-Hans" : "en")))
}

struct ClipCard: View {
    @Bindable var model: AppModel
    let item: ClipItem
    var index: Int? = nil
    var compact = false
    var drawer = false
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    private var selected: Bool { model.selectedIDs.contains(item.id) }
    private var customTitle: String? {
        let title = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
        return !title.isEmpty && !text.hasPrefix(title) ? title : nil
    }
    private var colorValue: UInt64 { UInt64((item.colorHex ?? item.text).trimmingCharacters(in: CharacterSet.alphanumerics.inverted), radix: 16) ?? 0x4778F5 }
    private var colorInk: Color {
        func linear(_ channel: UInt64) -> Double {
            let value = Double(channel) / 255
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        let luminance = 0.2126 * linear((colorValue >> 16) & 255)
            + 0.7152 * linear((colorValue >> 8) & 255) + 0.0722 * linear(colorValue & 255)
        return luminance > 0.179 ? .black : .white
    }
    var body: some View {
        GeometryReader { geometry in
            let footerHeight: CGFloat = drawer ? 28 : 32
            let previewHeight = max(0, geometry.size.height - footerHeight)
            let effectiveCompact = compact || (drawer ? previewHeight < 130 : geometry.size.height < 190)
            VStack(spacing: 0) {
                preview(effectiveCompact: effectiveCompact, availableHeight: previewHeight)
                    .frame(width: geometry.size.width, height: previewHeight)
                    .background(MicaStyle.card).clipped()
                cardFooter.frame(height: footerHeight)
                    .background(drawer ? Color.clear : MicaStyle.canvas.opacity(0.48))
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .top)
        }
        .background(drawer ? MicaStyle.canvas : MicaStyle.card)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(selected ? MicaStyle.accent.opacity(0.8) : contrast == .increased ? MicaStyle.secondary : hovering ? MicaStyle.secondary.opacity(0.5) : MicaStyle.line, lineWidth: selected ? 1.2 : 0.7))
        .shadow(color: .black.opacity(drawer ? (hovering ? 0.08 : 0.025) : (hovering ? 0.035 : 0)), radius: drawer ? (hovering ? 8 : 3) : 4, y: drawer ? (hovering ? 3 : 1) : 1)
        .contentShape(RoundedRectangle(cornerRadius: 16))
        .onHover { hovering = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: hovering)
        .onTapGesture(count: 2) { model.select(item); Task { await model.pasteItem(id: item.id) } }
        .onTapGesture { model.select(item, extend: NSEvent.modifierFlags.contains(.command), range: NSEvent.modifierFlags.contains(.shift)) }
        .draggable(item.id.uuidString)
        .contextMenu { ClipContextMenu(model: model, item: item) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(kindLabel(item.kind, model: model)), \(item.title), \(item.sourceName)")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { model.select(item) }
        .accessibilityAction(named: model.t("Paste", "粘贴")) { model.select(item); Task { await model.pasteItem(id: item.id) } }
        .help(model.t("Double-click to paste", "双击粘贴"))
    }
    private var cardFooter: some View {
        HStack(spacing: 6) {
            if drawer {
                SourceLabel(item: item, small: true).layoutPriority(-1)
            } else {
                HStack(spacing: 6) {
                    SourceIcon(bundleID: item.sourceBundleID, size: 13)
                    SearchHighlightedText(sourceSearchLabel, query: model.searchText)
                        .font(.system(size: 11)).foregroundStyle(MicaStyle.secondary).lineLimit(1)
                }.layoutPriority(-1)
            }
            Spacer(minLength: 3)
            TimelineView(.periodic(from: .now, by: 60)) { context in
                Text(clipAge(item.copiedAt, chinese: model.isChinese, now: context.date))
                    .font(.system(size: 10, design: .monospaced)).foregroundStyle(MicaStyle.muted).lineLimit(1)
            }.fixedSize()
            selectionMetadata.fixedSize()
        }
        .padding(.horizontal, drawer ? 10 : 12)
        .frame(maxWidth: .infinity)
    }
    private var searchQuery: String { drawer ? "" : model.searchText }
    private func searchedTitle(_ title: String, limit: Int = 60) -> String {
        guard !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return title }
        return SearchPresentation.snippet(title, query: searchQuery, limit: limit, leadingContext: 8)
    }
    private var sourceSearchLabel: String {
        if !SearchPresentation.normalizedQuery(searchQuery).isEmpty,
           SearchPresentation.matchRanges(in: item.sourceName, query: searchQuery).isEmpty,
           !SearchPresentation.matchRanges(in: item.sourceBundleID, query: searchQuery).isEmpty {
            return SearchPresentation.snippet(item.sourceBundleID, query: searchQuery, limit: 34, leadingContext: 6)
        }
        return item.sourceName
    }
    private var displayFileName: String {
        if !SearchPresentation.normalizedQuery(searchQuery).isEmpty,
           let file = item.files.first(where: { !SearchPresentation.matchRanges(in: $0.name, query: searchQuery).isEmpty }) {
            return SearchPresentation.snippet(file.name, query: searchQuery, limit: compact ? 42 : 60, leadingContext: 8)
        }
        if !SearchPresentation.matchRanges(in: item.title, query: searchQuery).isEmpty {
            return searchedTitle(item.title, limit: compact ? 42 : 60)
        }
        return item.files.first?.name ?? item.title
    }
    private var selectionMetadata: some View {
        HStack(spacing: 7) {
            if !item.boardIDs.isEmpty {
                Image(systemName: "pin.fill").font(.system(size: 9))
                    .foregroundStyle(MicaStyle.secondary)
            }
            if let index, index < 9 {
                Text("⌘\(index + 1)").font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(selected ? MicaStyle.accent : MicaStyle.muted)
            }
        }
    }
    @ViewBuilder private func preview(effectiveCompact: Bool, availableHeight: CGFloat) -> some View {
        switch item.kind {
        case .image:
            ClipThumbnail(url: model.imageURL(item), fit: .fill)
                .overlay(alignment: .bottomLeading) {
                    if !drawer { libraryImageCaption }
                }
        case .color:
            MicaStyle.color(item.colorHex ?? item.text)
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 6) {
                        if (!effectiveCompact || !searchQuery.isEmpty), let customTitle {
                            SearchHighlightedText(searchedTitle(customTitle, limit: effectiveCompact ? 42 : 60), query: searchQuery).font(.system(size: 12, weight: .medium)).lineLimit(1)
                        }
                        Text((item.colorHex ?? item.text).uppercased())
                            .font(.system(size: effectiveCompact ? 22 : 27, weight: .medium, design: .monospaced)).tracking(-0.6)
                            .lineLimit(1)
                        if !effectiveCompact {
                            Text("RGB  \((colorValue >> 16) & 255)   \((colorValue >> 8) & 255)   \(colorValue & 255)")
                                .font(.system(size: 10, design: .monospaced)).opacity(0.75)
                        }
                    }.foregroundStyle(colorInk).padding(effectiveCompact ? 12 : 16)
                }
        case .link:
            if drawer {
                drawerLinkPreview(effectiveCompact: effectiveCompact, availableHeight: availableHeight)
            } else {
                libraryLinkPreview(effectiveCompact: effectiveCompact)
            }
        case .file:
            GeometryReader { geometry in
                let icon = NSWorkspace.shared.icon(for: UTType(filenameExtension: (item.files.first?.name as NSString?)?.pathExtension ?? "") ?? .data)
                // Filters and the resize handle can leave less space than the compact setting predicts.
                if geometry.size.height < (effectiveCompact ? 108 : 144) {
                    HStack(spacing: 10) {
                        Image(nsImage: icon).resizable().interpolation(.high)
                            .frame(width: 28, height: 28)
                        VStack(alignment: .leading, spacing: 3) {
                            SearchHighlightedText(displayFileName, query: searchQuery)
                                .font(.system(size: 13, weight: .medium)).lineLimit(1)
                            if item.files.count > 1 {
                                Text(model.t("+\(item.files.count - 1) more files", "另有 \(item.files.count - 1) 个文件"))
                                    .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .frame(width: geometry.size.width, height: geometry.size.height)
                } else {
                    VStack(spacing: 8) {
                        Image(nsImage: icon).resizable().interpolation(.high)
                            .frame(width: effectiveCompact ? 32 : 52, height: effectiveCompact ? 32 : 52)
                        SearchHighlightedText(displayFileName, query: searchQuery)
                            .font(.system(size: 13, weight: .medium)).lineLimit(effectiveCompact ? 1 : 2).multilineTextAlignment(.center)
                        if item.files.count > 1 {
                            Text(model.t("+\(item.files.count - 1) more files", "另有 \(item.files.count - 1) 个文件"))
                                .font(.system(size: effectiveCompact ? 10 : 11)).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    .padding(.horizontal, 16).padding(.vertical, 12)
                    .frame(width: geometry.size.width, height: geometry.size.height)
                }
            }
        default:
            let verticalPadding: CGFloat = effectiveCompact ? 10 : 14
            let spacing: CGFloat = effectiveCompact ? 6 : 9
            let titleHeight: CGFloat = customTitle == nil ? 0 : (effectiveCompact ? 16 : 36) + spacing
            let lineHeight: CGFloat = effectiveCompact ? 17.5 : 21
            let lineSpacing: CGFloat = effectiveCompact ? 3 : 4
            let bodyHeight = max(0, availableHeight - verticalPadding * 2 - titleHeight)
            let bodyLines = max(1, min(drawer ? 18 : effectiveCompact ? 6 : 9, Int((bodyHeight + lineSpacing) / lineHeight)))
            VStack(alignment: .leading, spacing: spacing) {
                if let customTitle {
                    SearchHighlightedText(searchedTitle(customTitle, limit: effectiveCompact ? 42 : 60), query: searchQuery).font(.system(size: effectiveCompact ? 13 : 15, weight: .medium)).tracking(-0.2)
                        .lineLimit(effectiveCompact ? 1 : 2)
                }
                SearchHighlightedText(drawer || searchQuery.isEmpty ? String(item.text.prefix(1400)) : SearchPresentation.snippet(item.text, query: searchQuery, limit: max(100, bodyLines * 38)), query: searchQuery)
                    .font(.system(size: effectiveCompact ? 12 : 14))
                    .lineLimit(bodyLines).truncationMode(.tail)
                    .lineSpacing(lineSpacing).foregroundStyle(MicaStyle.text.opacity(0.9))
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .padding(.horizontal, effectiveCompact ? 10 : 16).padding(.vertical, verticalPadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

        }
    }

    @ViewBuilder private var libraryImageCaption: some View {
        let excerpt = SearchPresentation.excerpt(for: item, query: searchQuery, limit: 110, leadingContext: 12)
        let isOCRMatch = excerpt.isMatch && excerpt.origin == .ocr
        if isOCRMatch || !item.title.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                if isOCRMatch {
                    Text("OCR").font(.system(size: 9, weight: .medium, design: .monospaced))
                        .foregroundStyle(MicaStyle.secondary).fixedSize()
                }
                SearchHighlightedText(isOCRMatch ? excerpt.text : searchedTitle(item.title, limit: 42), query: searchQuery)
                    .font(.system(size: 11, weight: .medium)).lineLimit(isOCRMatch ? 2 : 1)
                    .foregroundStyle(MicaStyle.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(.regularMaterial)
        }
    }

    private func libraryLinkPreview(effectiveCompact: Bool) -> some View {
        let url = URL(string: item.text)
        let host = url?.host?.replacingOccurrences(of: "www.", with: "")
        let title = customTitle ?? host ?? item.text
        let address: String = {
            // Search the full address so a match in a query or fragment remains visible.
            if !searchQuery.isEmpty {
                return SearchPresentation.snippet(item.text, query: searchQuery, limit: 160, leadingContext: 12)
            }
            if customTitle != nil { return item.text.removingPercentEncoding ?? item.text }
            guard let url, host != nil else { return "" }
            let path = url.path.removingPercentEncoding ?? url.path
            let query = url.query.map { "?" + $0 } ?? ""
            let fragment = url.fragment.map { "#" + $0 } ?? ""
            return (path == "/" ? "" : path) + query + fragment
        }()
        return VStack(alignment: .leading, spacing: 12) {
            SearchHighlightedText(searchedTitle(title, limit: effectiveCompact ? 42 : 60), query: searchQuery)
                .font(.system(size: effectiveCompact ? 15 : 18, weight: .medium)).tracking(-0.35)
                .foregroundStyle(MicaStyle.text).lineLimit(effectiveCompact ? 2 : 3)
            Spacer(minLength: 0)
            HStack(alignment: .bottom, spacing: 8) {
                SearchHighlightedText(address, query: searchQuery)
                    .font(.system(size: effectiveCompact ? 11 : 12)).foregroundStyle(MicaStyle.secondary)
                    .lineSpacing(3).lineLimit(effectiveCompact ? 2 : 4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "arrow.up.right").font(.system(size: 12, weight: .medium))
                    .foregroundStyle(MicaStyle.muted).accessibilityHidden(true)
            }
        }
        .padding(effectiveCompact ? 12 : 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func drawerLinkPreview(effectiveCompact: Bool, availableHeight: CGFloat) -> some View {
        let url = URL(string: item.text)
        let host = url?.host?.replacingOccurrences(of: "www.", with: "")
        let title = customTitle ?? host ?? item.text
        let address: String = {
            if customTitle != nil { return item.text }
            guard let url, host != nil else { return "" }
            let path = url.path.removingPercentEncoding ?? url.path
            let query = url.query.map { "?" + $0 } ?? ""
            let fragment = url.fragment.map { "#" + $0 } ?? ""
            return (path == "/" ? "" : path) + query + fragment
        }()
        return VStack(alignment: .leading, spacing: effectiveCompact ? 8 : 12) {
            Text(title).font(.system(size: effectiveCompact ? 14 : 17, weight: .medium))
                .tracking(-0.3).lineLimit(availableHeight < 130 ? 2 : 3)
                .foregroundStyle(MicaStyle.text)
            if !address.isEmpty {
                Text(address).font(.system(size: effectiveCompact ? 11 : 12))
                    .foregroundStyle(MicaStyle.secondary).lineSpacing(3)
                    .lineLimit(availableHeight < 130 ? 2 : 4).truncationMode(.middle)
            }
            Spacer(minLength: 0)
        }
        .padding(effectiveCompact ? 12 : 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct ClipContextMenu: View {
    @Bindable var model: AppModel
    let item: ClipItem
    private func select() { if !model.selectedIDs.contains(item.id) { model.select(item) } }
    var body: some View {
        Button(model.t("Paste", "粘贴")) { select(); model.pasteSelected() }
        Button(model.t("Paste as Plain Text", "粘贴为纯文本")) { select(); model.pasteSelected(plain: true) }.disabled(item.kind == .image || item.kind == .file)
        Button(model.t("Copy", "复制")) { select(); model.copySelected() }
        Divider()
        Button(model.t("Preview", "预览")) { model.showPreview(item) }
        Button(model.t("Rename", "重命名")) { model.renameItem(item) }
        if item.kind != .file && item.kind != .image { Button(model.t("Edit a Copy", "编辑副本")) { model.editItem(item) } }
        if item.kind == .image {
            Button(model.t("Rotate a Copy", "旋转副本")) { model.rotateImage(item) }
            Button(item.ocrText.isEmpty ? model.t("Recognize Text", "识别文字") : model.t("Copy Recognized Text", "复制识别文字")) { model.copyOCR(item) }.disabled(model.isRecognizing(item.id))
        }
        if item.kind == .link { Button(model.t("Open Link", "打开链接")) { model.openLink(item) } }
        Menu(model.t("Add to Collection", "加入收藏夹")) {
            ForEach(model.boards) { board in Button(board.name) { select(); model.addToBoard(board.id) } }
            if model.boards.isEmpty { Button(model.t("New Collection…", "新建收藏夹…")) { model.createBoard() } }
        }
        if model.selectedBoardID != nil {
            Button(model.t("Move Earlier", "向前移动")) { model.moveItem(item, delta: -1) }
            Button(model.t("Move Later", "向后移动")) { model.moveItem(item, delta: 1) }
            Button(model.t("Remove from Collection", "移出收藏夹")) { select(); model.removeFromCurrentBoard() }
        }
        Button(model.t("Add Selection to Paste Queue", "将所选内容加入粘贴队列")) { select(); model.beginQueue() }
        if item.kind == .file { Button(model.t("Archive File Copies", "归档文件副本")) { select(); model.archiveSelectedFiles() } }
        Button(item.kind == .image ? model.t("Export as PNG…", "导出为 PNG…") : model.t("Export…", "导出…")) { select(); model.exportSelected() }
        Divider()
        Button(model.t("Delete", "删除"), role: .destructive) { select(); model.deleteSelected() }
    }
}

struct BoardContextMenu: View {
    @Bindable var model: AppModel
    let board: Pinboard
    var body: some View {
        Button(model.t("Rename", "重命名")) { model.renameBoard(board) }
        Menu(model.t("Color", "颜色")) {
            ForEach([("Blue", "蓝色", "#4778F5"), ("Violet", "紫色", "#8B6BD1"), ("Green", "绿色", "#4C9474"), ("Amber", "琥珀色", "#BB8B39"), ("Rose", "玫瑰色", "#C16E83")], id: \.2) { color in
                Button(model.t(color.0, color.1)) { model.setBoardColor(board, color: color.2) }
            }
        }
        Button(model.t("Move Up", "上移")) { model.moveBoard(board, delta: -1) }
        Button(model.t("Move Down", "下移")) { model.moveBoard(board, delta: 1) }
        Divider()
        Button(model.t("Delete Collection", "删除收藏夹"), role: .destructive) { model.deleteBoard(board) }
    }
}

struct EmptyHistoryView: View {
    @Bindable var model: AppModel
    var compact = false
    private var searching: Bool { !model.searchText.isEmpty || model.kindFilter != nil || model.sourceFilter != nil || model.dateFilter != 0 }
    var body: some View {
        VStack(spacing: compact ? 9 : 15) {
            Image(systemName: searching ? "magnifyingglass" : model.selectedBoardID != nil ? "pin" : "square.on.square")
                .font(.system(size: compact ? 27 : 40, weight: .ultraLight)).foregroundStyle(MicaStyle.blue.opacity(0.65))
                .frame(width: compact ? 48 : 76, height: compact ? 48 : 76)
                .background(MicaStyle.blue.opacity(0.055), in: RoundedRectangle(cornerRadius: compact ? 14 : 22))
            Text(searching ? model.t("Nothing here yet", "没有找到相关内容") : model.selectedBoardID != nil ? model.t("This collection is empty", "收藏夹暂无内容") : model.t("Your clipboard is empty", "还没有复制内容"))
                .font(.system(size: compact ? 15 : 18, weight: .semibold))
            Text(searching ? model.t("Try another word or adjust your filters.", "换个关键词，或调整筛选条件。") : model.selectedBoardID != nil ? model.t("Drag clips into this collection to keep them close.", "将内容拖进收藏夹，随时取用。") : model.t("Copy text, an image, a link or a file to get started.", "复制文本、图片、链接或文件，它们会出现在这里。"))
                .font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 340)
            if !compact && !searching && model.selectedBoardID == nil { Button(model.t("Create a Text Clip", "新建文本")) { model.newText() }.buttonStyle(.bordered) }
            if searching {
                Button(model.t("Clear search and filters", "清除搜索和筛选")) { model.clearSearchAndFilters() }
                    .buttonStyle(.plain).foregroundStyle(MicaStyle.accent).font(.system(size: 12, weight: .medium))
            }
        }.padding(compact ? 12 : 28).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct StatusBar: View {
    @Bindable var model: AppModel
    var drawer = false
    private var message: String? {
        model.errorMessage ?? model.statusMessage ?? (model.settings.isPaused ? model.t("Recording paused", "已暂停记录") : !model.captureStatus.isEmpty ? model.captureStatus : nil)
    }
    var body: some View {
        HStack(spacing: 7) {
            if model.isBusy { ProgressView().controlSize(.mini) }
            if let message {
                if model.settings.isPaused { Image(systemName: "pause.circle").foregroundStyle(.orange) }
                Text(message).foregroundStyle(model.errorMessage == nil ? Color.secondary : Color.red).lineLimit(1)
            } else {
                Text(model.t("\(model.totalCount) clips", "\(model.totalCount) 条内容")).foregroundStyle(.secondary)
            }
            if !model.selectedIDs.isEmpty { Text("·").foregroundStyle(.tertiary); Text(model.t("\(model.selectedIDs.count) selected", "已选 \(model.selectedIDs.count) 项")).foregroundStyle(.secondary) }
            Spacer(minLength: 4)
            if drawer {
                PasteDestinationLabel(model: model).padding(.trailing, 12)
                HStack(spacing: 14) {
                    hint("↓", model.t("Select", "选择"))
                    hint("↵", model.t("Paste", "粘贴"))
                    hint("esc", model.t("Close", "关闭"))
                }
            } else {
                Image(systemName: "internaldrive").font(.system(size: 10)).foregroundStyle(.secondary)
                Text(model.t("On this Mac", "本机资料库")).foregroundStyle(.secondary)
            }
        }.font(.system(size: 11)).padding(.horizontal, 20).frame(height: 30)
    }
    private func hint(_ key: String, _ title: String) -> some View {
        HStack(spacing: 5) { KeyBadge(label: key); Text(title).foregroundStyle(.secondary) }
    }
}
