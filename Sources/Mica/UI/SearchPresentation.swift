import Foundation
import SwiftUI
import MicaCore

enum SearchPresentation {
    private static let posix = Locale(identifier: "en_US_POSIX")
    static func normalizedQuery(_ q: String) -> String { q.trimmingCharacters(in: .whitespacesAndNewlines) }

    static func matchRanges(in text: String, query: String) -> [Range<String.Index>] {
        let q = normalizedQuery(query); guard !q.isEmpty, !text.isEmpty else { return [] }
        func scan(_ needle: String) -> [Range<String.Index>] {
            var cur = text.startIndex, out: [Range<String.Index>] = []
            while cur < text.endIndex, let m = text.range(of: needle, options: .caseInsensitive, range: cur..<text.endIndex, locale: posix),
                  let r = Range((text as NSString).rangeOfComposedCharacterSequences(for: NSRange(m, in: text)), in: text), r.upperBound > cur { out.append(r); cur = r.upperBound }
            return out
        }
        let parsed = ParsedSearchQuery.parse(q)
        let exact = parsed.terms.count == 1 && parsed.kind == nil && !parsed.favoritesOnly && parsed.appTerms.isEmpty ? scan(q) : scan(q)
        if !exact.isEmpty { return exact }
        guard !parsed.terms.isEmpty else { return [] }
        let raw = parsed.terms.flatMap(scan).sorted { $0.lowerBound < $1.lowerBound }
        var merged: [Range<String.Index>] = []
        for r in raw {
            if let last = merged.last, r.lowerBound <= last.upperBound { merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, r.upperBound) }
            else { merged.append(r) }
        }
        return merged
    }
    private static func firstMatch(in text: String, query: String) -> Range<String.Index>? {
        let q = normalizedQuery(query); guard !q.isEmpty else { return nil }
        if let r = text.range(of: q, options: .caseInsensitive, locale: posix) {
            return Range((text as NSString).rangeOfComposedCharacterSequences(for: NSRange(r, in: text)), in: text)
        }
        let parsed = ParsedSearchQuery.parse(q)
        return parsed.terms.compactMap { t in text.range(of: t, options: .caseInsensitive, locale: posix).flatMap { Range((text as NSString).rangeOfComposedCharacterSequences(for: NSRange($0, in: text)), in: text) } }.min { $0.lowerBound < $1.lowerBound }
    }
    static func snippet(_ text: String, query: String, limit: Int = 220, leadingContext: Int? = nil) -> String {
        let lim = max(1, limit); var start = text.startIndex
        if let m = firstMatch(in: text, query: query) {
            let defCtx = max(0, (lim - min(lim, text.distance(from: m.lowerBound, to: m.upperBound))) / 3)
            start = text.index(m.lowerBound, offsetBy: -min(defCtx, max(0, leadingContext ?? defCtx)), limitedBy: text.startIndex) ?? text.startIndex
            if let nl = text[start..<m.lowerBound].lastIndex(where: \.isNewline) { start = text.index(after: nl) }
        }
        let end = text.index(start, offsetBy: lim, limitedBy: text.endIndex) ?? text.endIndex
        return (start > text.startIndex ? "…" : "") + text[start..<end] + (end < text.endIndex ? "…" : "")
    }
    static func excerpt(for item: ClipItem, query: String, limit: Int = 180, leadingContext: Int? = nil) -> SearchExcerpt {
        let cands: [(SearchExcerpt.Origin, String)] = [(.text, item.text), (.ocr, item.ocrText), (.title, item.title), (.fileName, item.files.map(\.name).joined(separator: ", ")), (.source, item.sourceName), (.source, item.sourceBundleID)]
        if !normalizedQuery(query).isEmpty, let c = cands.first(where: { firstMatch(in: $0.1, query: query) != nil }) { return SearchExcerpt(text: snippet(c.1, query: query, limit: limit, leadingContext: leadingContext), origin: c.0, isMatch: true) }
        let fb = cands.first(where: { !$0.1.isEmpty }) ?? (.title, ""); return SearchExcerpt(text: snippet(fb.1, query: "", limit: limit), origin: fb.0, isMatch: false)
    }
}

struct SearchExcerpt: Equatable { enum Origin: Equatable { case text, ocr, title, fileName, source }; let text: String; let origin: Origin; let isMatch: Bool }

struct SearchHighlightedText: View {
    let text, query: String
    init(_ text: String, query: String) { self.text = text; self.query = query }
    var body: some View { if SearchPresentation.normalizedQuery(query).isEmpty { Text(text) } else { Text(highlighted).accessibilityLabel(text) } }
    private var highlighted: AttributedString {
        var r = AttributedString(text)
        for m in SearchPresentation.matchRanges(in: text, query: query) { if let lo = AttributedString.Index(m.lowerBound, within: r), let hi = AttributedString.Index(m.upperBound, within: r) { r[lo..<hi].backgroundColor = Color(red: 0.98, green: 0.80, blue: 0.20).opacity(0.38); r[lo..<hi].foregroundColor = MicaStyle.text } }
        return r
    }
}

enum SearchFilterID: String, CaseIterable { case query, kind, source, date }
struct SearchFilterToken: Identifiable, Equatable { let id: SearchFilterID; let label, symbol, accessibilityLabel: String }

extension AppModel {
    var activeSearchFilters: [SearchFilterToken] {
        var out: [SearchFilterToken] = []; let q = SearchPresentation.normalizedQuery(searchText)
        if !q.isEmpty { out.append(.init(id: .query, label: "“\(q)”", symbol: "magnifyingglass", accessibilityLabel: t("Search: ", "搜索：") + q)) }
        if let kindFilter { let l = kindLabel(kindFilter, model: self); out.append(.init(id: .kind, label: l, symbol: "line.3.horizontal.decrease", accessibilityLabel: t("Type: ", "类型：") + l)) }
        if let sourceFilter { let l = sources.first(where: { $0.bundleID == sourceFilter })?.name ?? sourceFilter; out.append(.init(id: .source, label: l, symbol: "app", accessibilityLabel: t("App: ", "应用：") + l)) }
        if dateFilter != 0 {
            let l = dateFilter < 0 ? ((-dateFilter).isMultiple(of: 60) ? t("Last \(-dateFilter / 60)h", "最近 \(-dateFilter / 60) 小时") : t("Last \(-dateFilter) min", "最近 \(-dateFilter) 分钟")) : (dateFilter == 1 ? t("Today", "今天") : t("Last \(dateFilter) days", "最近 \(dateFilter) 天"))
            out.append(.init(id: .date, label: l, symbol: "calendar", accessibilityLabel: t("Date: ", "日期：") + l))
        }
        return out
    }
    func clearSearchFilter(_ f: SearchFilterID) { switch f { case .query: searchText = ""; case .kind: kindFilter = nil; case .source: sourceFilter = nil; case .date: dateFilter = 0 } }
    func clearSearchAndFilters() { searchText = ""; kindFilter = nil; sourceFilter = nil; dateFilter = 0 }
}

struct ActiveSearchFilters: View {
    @Bindable var model: AppModel
    var body: some View {
        let filters = model.activeSearchFilters
        if !filters.isEmpty {
            HStack(spacing: 10) {
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        ForEach(filters) { f in
                            Button { model.clearSearchFilter(f.id) } label: {
                                HStack(spacing: 5) { Image(systemName: f.symbol).font(.system(size: 10)); Text(f.label).lineLimit(1).truncationMode(.middle).frame(maxWidth: 180); Image(systemName: "xmark").font(.system(size: 8, weight: .semibold)) }
                                    .font(.system(size: 11)).foregroundStyle(MicaStyle.text).padding(.horizontal, 9).frame(height: 26).capsuleChrome(fill: MicaStyle.accentTint, stroke: MicaStyle.line, width: 0.8)
                            }.buttonStyle(.plain).accessibilityLabel(f.accessibilityLabel).accessibilityHint(model.t("Remove this condition", "移除此条件")).help(model.t("Remove ", "移除") + f.accessibilityLabel)
                        }
                    }.padding(.vertical, 1)
                }.scrollIndicators(.hidden)
                Button(model.t("Clear", "清除")) { model.clearSearchAndFilters() }.buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(MicaStyle.secondary).fixedSize().padding(.vertical, 6).accessibilityLabel(model.t("Clear search and filters", "清除搜索和筛选"))
            }.frame(height: 28)
        }
    }
}
