import SwiftUI
import AppKit
import MicaCore

struct LibraryView: View {
    @Bindable var model: AppModel
    @State private var queueVisible = false
    @State private var inspectorVisible = false
    private var title: String {
        if let id = model.selectedBoardID, let board = model.boards.first(where: { $0.id == id }) { return board.name }
        return model.favoritesOnly ? model.t("Pinned", "收藏") : model.t("Clipboard", "剪贴板")
    }
    private var hasActiveSearch: Bool {
        !model.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.kindFilter != nil || model.sourceFilter != nil || model.dateFilter != 0
    }
    private var sections: [LibrarySection] {
        if model.selectedBoardID != nil || model.favoritesOnly || !model.searchText.isEmpty {
            return [LibrarySection(id: "results", title: nil, items: model.items)]
        }
        var sections: [LibrarySection] = []
        let calendar = Calendar.current
        for item in model.items {
            // Match the repository's recency ordering so promoted older clips
            // join today's section instead of repeating an earlier day section.
            let day = calendar.startOfDay(for: item.latestActivityDate)
            let key = String(day.timeIntervalSinceReferenceDate)
            let label: String
            if calendar.isDateInToday(day) { label = model.t("Today", "今天") }
            else if calendar.isDateInYesterday(day) { label = model.t("Yesterday", "昨天") }
            else { label = day.formatted(.dateTime.month(.wide).day().locale(model.isChinese ? Locale(identifier: "zh_CN") : Locale(identifier: "en_US"))) }
            if sections.last?.id == key { sections[sections.count - 1].items.append(item) }
            else { sections.append(LibrarySection(id: key, title: label, items: [item])) }
        }
        return sections
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                sidebar.frame(width: 196)
                HStack(spacing: 0) {
                    GeometryReader { workspace in
                        VStack(spacing: 0) {
                            toolbar(width: workspace.size.width)
                            if workspace.size.width <= 760 {
                                SearchBar(model: model).padding(.horizontal, 18).padding(.bottom, 14)
                            }
                            if model.showFilters { FilterBar(model: model).padding(.horizontal, 18).padding(.bottom, 14) }
                            if hasActiveSearch {
                                ActiveSearchFilters(model: model).padding(.horizontal, 18).padding(.bottom, 12)
                            }
                            Rectangle().fill(MicaStyle.line).frame(height: 1)
                            if model.items.isEmpty { EmptyHistoryView(model: model) }
                            else { collection }
                            if model.selectedIDs.count > 1 { selectionBar }
                        }
                    }
                    .frame(minWidth: 350, maxWidth: .infinity, maxHeight: .infinity)
                    if inspectorVisible {
                        Rectangle().fill(MicaStyle.line).frame(width: 1)
                        Group {
                            if let item = model.primaryItem { ClipDetailView(model: model, item: item) }
                            else {
                                VStack(spacing: 12) {
                                    Image(systemName: "doc.text.magnifyingglass")
                                        .font(.system(size: 24, weight: .light)).foregroundStyle(MicaStyle.muted)
                                    Text(model.t("No Selection", "未选择内容")).font(.system(size: 14, weight: .medium))
                                    Text(model.t("Select a clip to inspect its contents.", "选择一条内容查看详情。"))
                                        .font(.system(size: 12)).foregroundStyle(MicaStyle.secondary)
                                }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
                            }
                        }.frame(width: 300)
                    }
                }
                .background(MicaStyle.card)
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(MicaStyle.line, lineWidth: 1) }
                .padding(.vertical, 8).padding(.trailing, 8)
            }
            StatusBar(model: model)
        }
        .frame(minWidth: 860, minHeight: 520)
        .foregroundStyle(MicaStyle.text).background(MicaStyle.canvas).tint(MicaStyle.accent).micaErrorAlert(model)
    }
    private func toolbar(width: CGFloat) -> some View {
        let inlineSearch = width > 760
        return ZStack {
            HStack(spacing: 10) {
                Text(title).font(.system(size: 17, weight: .medium)).tracking(-0.35).lineLimit(1)
                    .frame(maxWidth: inlineSearch ? 180 : .infinity, alignment: .leading)
                Spacer(minLength: 4)
                toolbarActions
            }
            if inlineSearch {
                SearchBar(model: model).frame(width: min(320, max(280, width * 0.34)))
            }
        }.frame(height: 60).padding(.horizontal, 18)
    }
    private var toolbarActions: some View {
        HStack(spacing: 8) {
            Button { model.newText() } label: { Image(systemName: "square.and.pencil").font(.system(size: 14)).frame(width: 29, height: 29) }
                .buttonStyle(.plain).foregroundStyle(MicaStyle.secondary).help(model.t("New text clip", "新建文本"))
                .accessibilityLabel(model.t("New text clip", "新建文本"))
            HStack(spacing: 1) {
                viewButton("square.grid.2x2", grid: true)
                viewButton("list.bullet", grid: false)
            }.padding(3).background(MicaStyle.canvas, in: Capsule())
                .overlay { Capsule().strokeBorder(MicaStyle.line, lineWidth: 1) }
            IconButton(symbol: "list.number", help: model.t("Paste queue", "粘贴队列"), active: !model.queue.items.isEmpty) { queueVisible.toggle() }
                .popover(isPresented: $queueVisible) {
                    if model.queue.items.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            Text(model.t("Paste queue", "顺序粘贴")).font(.system(size: 14, weight: .medium))
                            Text(model.t("Select clips to paste one after another.", "选择多条内容，逐条粘贴到目标应用。"))
                                .font(.system(size: 12)).foregroundStyle(MicaStyle.secondary)
                            Button(model.t("Queue Selection", "将所选内容加入队列")) { model.beginQueue() }.disabled(model.selectedIDs.isEmpty)
                        }.padding(20).frame(width: 280)
                    } else { QueueView(model: model).frame(width: 330) }
                }
            Rectangle().fill(MicaStyle.line).frame(width: 1, height: 16).padding(.horizontal, 2)
            Button { inspectorVisible.toggle() } label: {
                Image(systemName: "sidebar.right").font(.system(size: 15))
                    .foregroundStyle(inspectorVisible ? MicaStyle.text : MicaStyle.secondary).frame(width: 29, height: 29)
                    .background(inspectorVisible ? MicaStyle.raised : .clear, in: RoundedRectangle(cornerRadius: 7))
            }.buttonStyle(.plain).keyboardShortcut("i", modifiers: [.command, .option])
                .help(model.t("Show or hide details (⌥⌘I)", "显示或隐藏详情（⌥⌘I）"))
                .accessibilityLabel(model.t("Toggle details", "切换详情面板"))
                .accessibilityAddTraits(inspectorVisible ? .isSelected : [])
        }
    }
    private func viewButton(_ symbol: String, grid: Bool) -> some View {
        Button { model.gridView = grid } label: {
            Image(systemName: symbol).font(.system(size: 12, weight: .medium))
                .foregroundStyle(model.gridView == grid ? MicaStyle.text : MicaStyle.muted)
                .frame(width: 29, height: 25)
                .background(model.gridView == grid ? MicaStyle.raised : .clear, in: Capsule())
                .overlay { if model.gridView == grid { Capsule().strokeBorder(MicaStyle.line, lineWidth: 1) } }
        }.buttonStyle(.plain).help(grid ? model.t("Grid view", "网格视图") : model.t("List view", "列表视图"))
            .accessibilityLabel(grid ? model.t("Grid view", "网格视图") : model.t("List view", "列表视图"))
            .accessibilityAddTraits(model.gridView == grid ? .isSelected : [])
    }
    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                MicaMark(size: 25)
                Text("FreePaste").font(.system(size: 19, weight: .medium)).tracking(-0.6)
            }.frame(height: 68).padding(.horizontal, 19)
            VStack(spacing: 4) {
                sidebarRow(model.t("All clips", "全部内容"), symbol: "square.stack", count: nil, selected: model.selectedBoardID == nil && !model.favoritesOnly) { model.selectHistory() }
                sidebarRow(model.t("Pinned", "收藏"), symbol: "pin", count: nil, selected: model.favoritesOnly) { model.selectFavorites() }
            }.padding(.horizontal, 10)
            HStack {
                Text(model.t("COLLECTIONS", "收藏夹")).font(.system(size: 10, weight: .medium, design: .monospaced)).tracking(0.5).foregroundStyle(MicaStyle.muted)
                Spacer()
                Button { model.createBoard() } label: { Image(systemName: "plus").font(.system(size: 11, weight: .medium)).foregroundStyle(MicaStyle.secondary).frame(width: 24, height: 24) }
                    .buttonStyle(.plain).help(model.t("New collection", "新建收藏夹"))
                    .accessibilityLabel(model.t("New collection", "新建收藏夹"))
            }.padding(.leading, 20).padding(.trailing, 13).padding(.top, 24).padding(.bottom, 5)
            ScrollView {
                VStack(spacing: 4) {
                    ForEach(model.boards) { board in
                        sidebarRow(board.name, symbol: "circle.fill", count: board.count, selected: model.selectedBoardID == board.id, color: MicaStyle.color(board.color)) { model.selectBoard(board.id) }
                            .contextMenu { BoardContextMenu(model: model, board: board) }
                            .dropDestination(for: String.self) { values, _ in
                                let ids = values.compactMap(UUID.init(uuidString:)); guard !ids.isEmpty else { return false }
                                model.addItemsToBoard(ids, boardID: board.id); return true
                            }
                    }
                    if model.boards.isEmpty {
                        Button(model.t("New Collection…", "新建收藏夹…")) { model.createBoard() }
                            .font(.system(size: 12)).foregroundStyle(MicaStyle.secondary).buttonStyle(.plain)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10).padding(.vertical, 8)
                    }
                }.padding(.horizontal, 10)
            }
            Spacer(minLength: 8)
            Rectangle().fill(MicaStyle.line).frame(height: 1).padding(.horizontal, 18)
            HStack {
                Button { model.openSettings() } label: {
                    Label(model.t("Settings", "设置"), systemImage: "gearshape").font(.system(size: 12)).foregroundStyle(MicaStyle.secondary)
                }.buttonStyle(.plain)
                Spacer()
                IconButton(symbol: model.settings.isPaused ? "play.fill" : "pause", help: model.settings.isPaused ? model.t("Resume recording", "恢复记录") : model.t("Pause recording", "暂停记录"), active: model.settings.isPaused) {
                    if model.settings.isPaused { model.resume() } else { model.pause(minutes: nil) }
                }
            }.padding(.horizontal, 18).padding(.vertical, 10)
        }.frame(maxHeight: .infinity).background(MicaStyle.canvas)
    }
    private func sidebarRow(_ title: String, symbol: String, count: Int?, selected: Bool, color: Color = MicaStyle.secondary, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol).font(.system(size: symbol == "circle.fill" ? 7 : 13, weight: .medium))
                    .foregroundStyle(symbol == "circle.fill" ? color : selected ? MicaStyle.text : MicaStyle.secondary).frame(width: 18)
                Text(title).font(.system(size: 13, weight: selected ? .medium : .regular)).lineLimit(1)
                Spacer(minLength: 2)
                if let count, count > 0 { Text("\(count)").font(.system(size: 10, design: .monospaced)).foregroundStyle(MicaStyle.muted).padding(.trailing, 3) }
            }.foregroundStyle(selected ? MicaStyle.text : MicaStyle.secondary).padding(.horizontal, 10).frame(height: 34)
                .background(selected ? MicaStyle.raised : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay {
                    if selected { RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(MicaStyle.line, lineWidth: 1) }
                }
                .overlay(alignment: .trailing) {
                    if selected { Capsule().fill(MicaStyle.text.opacity(0.8)).frame(width: 2, height: 13).padding(.trailing, 3) }
                }
        }.buttonStyle(LibraryNavigationButtonStyle()).accessibilityAddTraits(selected ? .isSelected : [])
    }
    private var collection: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: model.gridView ? 14 : 10) {
                    ForEach(sections) { section in
                        if let title = section.title {
                            HStack(spacing: 8) {
                                Text(title).font(.system(size: 11, weight: .medium, design: .monospaced)).foregroundStyle(MicaStyle.secondary)
                                Text("\(section.items.count)").font(.system(size: 10, design: .monospaced)).foregroundStyle(MicaStyle.muted)
                            }.padding(.top, 2).padding(.bottom, model.gridView ? -2 : 0)
                        }
                        if model.gridView {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 12)], alignment: .leading, spacing: 12) {
                                ForEach(section.items) { item in
                                    ClipCard(model: model, item: item, compact: model.settings.compactCards)
                                        .frame(height: model.settings.compactCards ? 190 : 232).id(item.id)
                                        .onAppear { checkPagination(item) }
                                }
                            }
                        } else {
                            LazyVStack(spacing: 4) {
                                ForEach(section.items) { item in
                                    ClipListRow(model: model, item: item).id(item.id).onAppear { checkPagination(item) }
                                }
                            }
                        }
                    }
                }.padding(.horizontal, 18).padding(.top, 15).padding(.bottom, 18)
            }
            .onChange(of: model.selectedIDs) { _, ids in if ids.count == 1, let id = ids.first { proxy.scrollTo(id) } }
        }
    }
    private func checkPagination(_ item: ClipItem) {
        if item.id == model.items.last?.id || item.id == model.items.suffix(8).first?.id { model.loadMore() }
    }
    private var selectionBar: some View {
        HStack(spacing: 12) {
            Text(model.t("\(model.selectedIDs.count) selected", "已选 \(model.selectedIDs.count) 项")).font(.system(size: 12, weight: .medium))
            Spacer()
            Button(model.t("Copy Together", "合并复制")) { model.copySelected() }
            Button(model.t("Queue", "顺序粘贴")) { model.beginQueue(); queueVisible = true }
            Menu { ForEach(model.boards) { board in Button(board.name) { model.addToBoard(board.id) } } } label: { Image(systemName: "pin") }.fixedSize().help(model.t("Add to collection", "加入收藏夹"))
        }.font(.system(size: 12)).controlSize(.small).padding(.horizontal, 18).padding(.vertical, 11)
            .background(MicaStyle.raised).overlay(alignment: .top) { Rectangle().fill(MicaStyle.line).frame(height: 1) }
    }
}

private struct LibrarySection: Identifiable {
    var id: String
    var title: String?
    var items: [ClipItem]
}

private struct LibraryNavigationButtonStyle: ButtonStyle {
    @State private var hovering = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(hovering || configuration.isPressed ? MicaStyle.raised.opacity(0.55) : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .onHover { hovering = $0 }
    }
}

struct ClipListRow: View {
    @Bindable var model: AppModel
    let item: ClipItem
    @State private var hovering = false
    @Environment(\.colorSchemeContrast) private var contrast
    private var selected: Bool { model.selectedIDs.contains(item.id) }
    var body: some View {
        HStack(spacing: 12) {
            Group {
                if item.kind == .image { ClipThumbnail(url: model.imageURL(item), fit: .fit) }
                else if item.kind == .color { MicaStyle.color(item.colorHex ?? item.text) }
                else { SourceIcon(bundleID: item.sourceBundleID, size: 28).frame(maxWidth: .infinity, maxHeight: .infinity) }
            }.frame(width: 36, height: 36).clipShape(RoundedRectangle(cornerRadius: 7))
            VStack(alignment: .leading, spacing: 4) {
                SearchHighlightedText(displayTitle, query: model.searchText)
                    .font(.system(size: 13, weight: .medium)).lineLimit(1)
                SearchHighlightedText(secondaryText, query: model.searchText)
                    .font(.system(size: 11)).foregroundStyle(MicaStyle.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            if !item.boardIDs.isEmpty { Image(systemName: "pin.fill").font(.system(size: 10)).foregroundStyle(MicaStyle.accent) }
            TimelineView(.periodic(from: .now, by: 60)) { context in
                Text(clipAge(item.copiedAt, chinese: model.isChinese, now: context.date))
                    .font(.system(size: 10, design: .monospaced)).foregroundStyle(MicaStyle.muted).lineLimit(1)
            }.fixedSize()
        }
        .padding(.horizontal, 10).padding(.vertical, 10)
        .background(selected ? MicaStyle.canvas : hovering ? MicaStyle.canvas.opacity(0.6) : .clear, in: RoundedRectangle(cornerRadius: 9))
        .overlay {
            RoundedRectangle(cornerRadius: 9).strokeBorder(selected ? MicaStyle.accent.opacity(0.8) : contrast == .increased ? MicaStyle.line : .clear, lineWidth: selected ? 1.2 : 0.7)
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(count: 2) { model.select(item); Task { await model.pasteItem(id: item.id) } }
        .onTapGesture { model.select(item, extend: NSEvent.modifierFlags.contains(.command), range: NSEvent.modifierFlags.contains(.shift)) }
        .draggable(item.id.uuidString).contextMenu { ClipContextMenu(model: model, item: item) }
        .accessibilityElement(children: .combine).accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { model.select(item) }
        .accessibilityAction(named: model.t("Paste", "粘贴")) { model.select(item); Task { await model.pasteItem(id: item.id) } }
        .help(model.t("Double-click to paste", "双击粘贴"))
    }
    private var displayTitle: String {
        let title = item.title.isEmpty ? item.text : item.title
        guard !model.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return title }
        return SearchPresentation.snippet(title, query: model.searchText, limit: 120, leadingContext: 8)
    }
    private var secondaryText: String {
        if !model.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let excerpt = SearchPresentation.excerpt(for: item, query: model.searchText, limit: 150, leadingContext: 8)
            if excerpt.isMatch {
                if excerpt.origin == .ocr { return "OCR · \(excerpt.text)" }
                if excerpt.origin != .title { return excerpt.text }
            }
        }
        let detail: String
        if item.kind == .file { detail = item.files.map(\.name).joined(separator: ", ") }
        else if item.kind == .image { detail = kindLabel(item.kind, model: model) }
        else { detail = item.text.replacingOccurrences(of: "\n", with: " ") }
        return detail.isEmpty || detail == item.title ? item.sourceName : "\(item.sourceName) · \(detail)"
    }
}
