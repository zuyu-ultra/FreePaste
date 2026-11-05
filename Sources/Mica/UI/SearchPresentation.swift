import Foundation
import SwiftUI
import MicaCore

/// Display-only matching. The repository continues to decide which clips match.
/// Punctuation is literal and all slices stay on extended grapheme boundaries.
enum SearchPresentation {
    static func normalizedQuery(_ query: String) -> String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func matchRanges(in text: String, query: String) -> [Range<String.Index>] {
        let query = normalizedQuery(query)
        guard !query.isEmpty, !text.isEmpty else { return [] }
        var cursor = text.startIndex
        var matches: [Range<String.Index>] = []
        while cursor < text.endIndex,
              let match = text.range(of: query, options: .caseInsensitive,
                                     range: cursor..<text.endIndex, locale: Locale(identifier: "en_US_POSIX")) {
            let completeCharacters = (text as NSString).rangeOfComposedCharacterSequences(for: NSRange(match, in: text))
            guard let safeRange = Range(completeCharacters, in: text), safeRange.upperBound > cursor else { break }
            matches.append(safeRange)
            cursor = safeRange.upperBound
        }
        return matches
    }

    private static func firstMatch(in text: String, query: String) -> Range<String.Index>? {
        let query = normalizedQuery(query)
        guard !query.isEmpty,
              let range = text.range(of: query, options: .caseInsensitive, locale: Locale(identifier: "en_US_POSIX")) else { return nil }
        let completeCharacters = (text as NSString).rangeOfComposedCharacterSequences(for: NSRange(range, in: text))
        return Range(completeCharacters, in: text)
    }

    /// A bounded excerpt around the first match, with slightly more context after
    /// it than before it. This exposes matches buried deep in long clips or OCR.
    static func snippet(_ text: String, query: String, limit: Int = 220, leadingContext: Int? = nil) -> String {
        let limit = max(1, limit)
        var start = text.startIndex
        if let match = firstMatch(in: text, query: query) {
            let matchLength = text.distance(from: match.lowerBound, to: match.upperBound)
            let defaultContext = max(0, (limit - min(limit, matchLength)) / 3)
            let before = min(defaultContext, max(0, leadingContext ?? defaultContext))
            start = text.index(match.lowerBound, offsetBy: -before, limitedBy: text.startIndex) ?? text.startIndex
            // A run of short lines before the match can exhaust a card's line
            // limit even with a small character budget. Begin at its paragraph.
            if let newline = text[start..<match.lowerBound].lastIndex(where: { $0.isNewline }) {
                start = text.index(after: newline)
            }
        }
        let end = text.index(start, offsetBy: limit, limitedBy: text.endIndex) ?? text.endIndex
        return (start > text.startIndex ? "…" : "") + text[start..<end] + (end < text.endIndex ? "…" : "")
    }

    static func excerpt(for item: ClipItem, query: String, limit: Int = 180, leadingContext: Int? = nil) -> SearchExcerpt {
        // Body matches are most useful; OCR must be explicitly identified by the
        // caller so an image result explains why it was found.
        let candidates: [(SearchExcerpt.Origin, String)] = [
            (.text, item.text), (.ocr, item.ocrText), (.title, item.title),
            (.fileName, item.files.map(\.name).joined(separator: ", ")),
            (.source, item.sourceName), (.source, item.sourceBundleID)
        ]
        if !normalizedQuery(query).isEmpty,
           let candidate = candidates.first(where: { firstMatch(in: $0.1, query: query) != nil }) {
            return SearchExcerpt(text: snippet(candidate.1, query: query, limit: limit, leadingContext: leadingContext), origin: candidate.0, isMatch: true)
        }
        let fallback = candidates.first(where: { !$0.1.isEmpty }) ?? (.title, "")
        return SearchExcerpt(text: snippet(fallback.1, query: "", limit: limit), origin: fallback.0, isMatch: false)
    }
}

struct SearchExcerpt: Equatable {
    enum Origin: Equatable { case text, ocr, title, fileName, source }
    let text: String
    let origin: Origin
    let isMatch: Bool
}

struct SearchHighlightedText: View {
    let text: String
    let query: String

    init(_ text: String, query: String) { self.text = text; self.query = query }

    private var highlighted: AttributedString {
        var result = AttributedString(text)
        for match in SearchPresentation.matchRanges(in: text, query: query) {
            guard let lower = AttributedString.Index(match.lowerBound, within: result),
                  let upper = AttributedString.Index(match.upperBound, within: result) else { continue }
            result[lower..<upper].backgroundColor = MicaStyle.accent.opacity(0.20)
            result[lower..<upper].foregroundColor = MicaStyle.text
        }
        return result
    }

    var body: some View { Text(highlighted).accessibilityLabel(text) }
}

enum SearchFilterID: String, CaseIterable { case query, kind, source, date }

struct SearchFilterToken: Identifiable, Equatable {
    let id: SearchFilterID
    let label: String
    let symbol: String
    let accessibilityLabel: String
}

extension AppModel {
    /// Navigation scope belongs to the sidebar. Clearing conditions keeps the
    /// current collection or favorites selected, so users never lose their place.
    var activeSearchFilters: [SearchFilterToken] {
        var filters: [SearchFilterToken] = []
        let query = SearchPresentation.normalizedQuery(searchText)
        if !query.isEmpty {
            filters.append(.init(id: .query, label: "“\(query)”", symbol: "magnifyingglass", accessibilityLabel: t("Search: ", "搜索：") + query))
        }
        if let kindFilter {
            let label = kindLabel(kindFilter, model: self)
            filters.append(.init(id: .kind, label: label, symbol: "line.3.horizontal.decrease", accessibilityLabel: t("Type: ", "类型：") + label))
        }
        if let sourceFilter {
            let label = sources.first(where: { $0.bundleID == sourceFilter })?.name ?? sourceFilter
            filters.append(.init(id: .source, label: label, symbol: "app", accessibilityLabel: t("App: ", "应用：") + label))
        }
        if dateFilter != 0 {
            let label = dateFilter == 1 ? t("Today", "今天") : t("Last \(dateFilter) days", "最近 \(dateFilter) 天")
            filters.append(.init(id: .date, label: label, symbol: "calendar", accessibilityLabel: t("Date: ", "日期：") + label))
        }
        return filters
    }

    func clearSearchFilter(_ filter: SearchFilterID) {
        switch filter {
        case .query: searchText = ""
        case .kind: kindFilter = nil
        case .source: sourceFilter = nil
        case .date: dateFilter = 0
        }
    }

    func clearSearchAndFilters() {
        searchText = ""; kindFilter = nil; sourceFilter = nil; dateFilter = 0
    }
}

/// Always visible while conditions are active, including when FilterBar is closed.
struct ActiveSearchFilters: View {
    @Bindable var model: AppModel

    var body: some View {
        let filters = model.activeSearchFilters
        if !filters.isEmpty {
            HStack(spacing: 10) {
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        ForEach(filters) { filter in
                            Button { model.clearSearchFilter(filter.id) } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: filter.symbol).font(.system(size: 10))
                                    Text(filter.label).lineLimit(1).truncationMode(.middle).frame(maxWidth: 180)
                                    Image(systemName: "xmark").font(.system(size: 8, weight: .semibold))
                                }
                                .font(.system(size: 11)).foregroundStyle(MicaStyle.secondary)
                                .padding(.horizontal, 9).frame(height: 26)
                                .background(MicaStyle.canvas, in: Capsule())
                                .overlay(Capsule().strokeBorder(MicaStyle.line, lineWidth: 0.7))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(filter.accessibilityLabel)
                            .accessibilityHint(model.t("Remove this condition", "移除此条件"))
                            .help(model.t("Remove ", "移除") + filter.accessibilityLabel)
                        }
                    }.padding(.vertical, 1)
                }.scrollIndicators(.hidden)
                Button(model.t("Clear", "清除")) { model.clearSearchAndFilters() }
                    .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(MicaStyle.secondary)
                    .fixedSize().padding(.vertical, 6)
                    .accessibilityLabel(model.t("Clear search and filters", "清除搜索和筛选"))
                    .help(model.t("Clear search and filters; keep the current collection", "清除搜索和筛选，保留当前收藏范围"))
            }.frame(height: 28)
        }
    }
}
