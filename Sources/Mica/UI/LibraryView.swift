import SwiftUI
import AppKit
import MicaCore

struct LibraryView: View {
    @Bindable var model: AppModel
    @State private var queueVisible = false
    @State private var inspectorVisible = false
    private var title: String { model.selectedBoardID.flatMap { id in model.boards.first(where: { $0.id == id })?.name } ?? (model.favoritesOnly ? model.t("Pinned", "收藏") : model.t("Clipboard", "剪贴板")) }
    private var hasActiveSearch: Bool { !model.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.kindFilter != nil || model.sourceFilter != nil || model.dateFilter != 0 }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                sidebar.frame(width: 196)
                Group {
                    if model.showingSettings {
                        SettingsView(model: model)
                    } else {
                        HStack(spacing: 0) {
                            GeometryReader { ws in
                                VStack(spacing: 0) {
                                    toolbar(width: ws.size.width)
                                    if ws.size.width <= 760 { SearchBar(model: model).padding(.horizontal, 18).padding(.bottom, 14) }
                                    if model.showFilters { FilterBar(model: model).padding(.horizontal, 18).padding(.bottom, 14).transition(.opacity.combined(with: .move(edge: .top))) }
                                    if hasActiveSearch { ActiveSearchFilters(model: model).padding(.horizontal, 18).padding(.bottom, 12) }
                                    Hairline()
                                    if model.items.isEmpty { EmptyHistoryView(model: model) } else { collection }
                                    if model.selectedIDs.count > 1 { selectionBar }
                                }
                            }.frame(minWidth: 350, maxWidth: .infinity, maxHeight: .infinity)
                            if inspectorVisible {
                                Hairline(vertical: true)
                                Group {
                                    if let item = model.primaryItem { ClipDetailView(model: model, item: item) } else {
                                        VStack(spacing: 12) { Image(systemName: "doc.text.magnifyingglass").font(.system(size: 24, weight: .light)).foregroundStyle(MicaStyle.muted); Text(model.t("No Selection", "未选择内容")).font(.system(size: 14, weight: .medium)); Text(model.t("Select a clip to inspect its contents.", "选择一条内容查看详情。")).font(.system(size: 12)).foregroundStyle(MicaStyle.secondary) }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
                                    }
                                }.frame(width: 300).transition(.move(edge: .trailing).combined(with: .opacity))
                            }
                        }
                    }
                }.surfaceCard(20).padding(.vertical, 8).padding(.trailing, 8).animation(.snappy(duration: 0.2), value: inspectorVisible).animation(.snappy(duration: 0.18), value: model.showingSettings)
            }
            StatusBar(model: model)
        }.frame(minWidth: 860, minHeight: 520).foregroundStyle(MicaStyle.text).background(MicaStyle.canvas).tint(MicaStyle.accent).micaErrorAlert(model)
    }

    private func toolbar(width: CGFloat) -> some View {
        let inline = width > 760
        return ZStack {
            HStack(spacing: 10) {
                Text(title).font(.system(size: 17, weight: .medium)).tracking(-0.35).lineLimit(1).frame(maxWidth: inline ? 180 : .infinity, alignment: .leading); Spacer(minLength: 4)
                HStack(spacing: 8) {
                    IconButton(symbol: "square.and.pencil", help: model.t("New text clip", "新建文本")) { model.newText() }
                    HStack(spacing: 1) { viewButton("square.grid.2x2", true); viewButton("list.bullet", false) }.padding(3).capsuleChrome(fill: MicaStyle.canvas)
                    IconButton(symbol: "list.number", help: model.t("Paste queue", "粘贴队列"), active: !model.queue.items.isEmpty) { queueVisible.toggle() }
                        .popover(isPresented: $queueVisible) {
                            if model.queue.items.isEmpty {
                                VStack(alignment: .leading, spacing: 12) { Text(model.t("Paste queue", "顺序粘贴")).font(.system(size: 14, weight: .medium)); Text(model.t("Select clips to paste one after another.", "选择多条内容，逐条粘贴到目标应用。")).font(.system(size: 12)).foregroundStyle(MicaStyle.secondary); Button(model.t("Queue Selection", "将所选内容加入队列")) { model.beginQueue() }.disabled(model.selectedIDs.isEmpty) }.padding(20).frame(width: 280)
                            } else { QueueView(model: model).frame(width: 330) }
                        }
                    Hairline(vertical: true).frame(height: 16).padding(.horizontal, 2)
                    IconButton(symbol: "sidebar.right", help: model.t("Show or hide details (⌥⌘I)", "显示或隐藏详情（⌥⌘I）"), active: inspectorVisible) { inspectorVisible.toggle() }.keyboardShortcut("i", modifiers: [.command, .option])
                }
            }
            if inline { SearchBar(model: model).frame(width: min(320, max(280, width * 0.34))) }
        }.frame(height: 60).padding(.horizontal, 18)
    }

    private func viewButton(_ sym: String, _ grid: Bool) -> some View {
        let on = model.gridView == grid, l = grid ? model.t("Grid view", "网格视图") : model.t("List view", "列表视图")
        return Button { withAnimation(.snappy(duration: 0.16)) { model.gridView = grid } } label: {
            Image(systemName: sym).font(.system(size: 12, weight: .medium)).foregroundStyle(on ? MicaStyle.text : MicaStyle.muted).frame(width: 29, height: 25).capsuleChrome(fill: on ? MicaStyle.card : .clear, stroke: on ? MicaStyle.line : .clear, width: 0.8)
        }.buttonStyle(.plain).help(l).accessibilityLabel(l).accessibilityAddTraits(on ? .isSelected : [])
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) { MicaMark(size: 25); Text("FreePaste").font(.system(size: 19, weight: .medium)).tracking(-0.6) }.frame(height: 68).padding(.horizontal, 19)
            VStack(spacing: 4) {
                sidebarRow(model.t("All clips", "全部内容"), "square.stack", nil, !model.showingSettings && model.selectedBoardID == nil && !model.favoritesOnly) { model.selectHistory() }
                sidebarRow(model.t("Pinned", "收藏"), "pin", nil, !model.showingSettings && model.favoritesOnly) { model.selectFavorites() }
            }.padding(.horizontal, 10)
            HStack {
                Text(model.t("COLLECTIONS", "收藏夹")).font(.system(size: 10, weight: .medium, design: .monospaced)).tracking(0.5).foregroundStyle(MicaStyle.muted); Spacer()
                Button { model.createBoard() } label: { Image(systemName: "plus").font(.system(size: 11, weight: .medium)).foregroundStyle(MicaStyle.secondary).frame(width: 24, height: 24) }.buttonStyle(.plain).help(model.t("New collection", "新建收藏夹")).accessibilityLabel(model.t("New collection", "新建收藏夹"))
            }.padding(.leading, 20).padding(.trailing, 13).padding(.top, 24).padding(.bottom, 5)
            ScrollView {
                VStack(spacing: 4) {
                    ForEach(model.boards) { b in sidebarRow(b.name, "circle.fill", b.count, !model.showingSettings && model.selectedBoardID == b.id, MicaStyle.color(b.color)) { model.selectBoard(b.id) }.boardDropTarget(model, board: b) }
                    if model.boards.isEmpty { Button(model.t("New Collection…", "新建收藏夹…")) { model.createBoard() }.font(.system(size: 12)).foregroundStyle(MicaStyle.secondary).buttonStyle(.plain).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10).padding(.vertical, 8) }
                }.padding(.horizontal, 10)
            }
            Spacer(minLength: 8); Hairline().padding(.horizontal, 18)
            HStack(spacing: 6) {
                sidebarRow(model.t("Settings", "设置"), "gearshape", nil, model.showingSettings) { withAnimation(.snappy(duration: 0.16)) { model.showingSettings.toggle() } }
                IconButton(symbol: model.settings.isPaused ? "play.fill" : "pause", help: model.settings.isPaused ? model.t("Resume recording", "恢复记录") : model.t("Pause recording", "暂停记录"), active: model.settings.isPaused) { if model.settings.isPaused { model.resume() } else { model.pause(minutes: nil) } }
            }.padding(.horizontal, 10).padding(.vertical, 10)
        }.frame(maxHeight: .infinity).background(MicaStyle.canvas)
    }

    private func sidebarRow(_ title: String, _ sym: String, _ count: Int?, _ on: Bool, _ color: Color = MicaStyle.secondary, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: sym).font(.system(size: sym == "circle.fill" ? 7 : 13, weight: .medium)).foregroundStyle(sym == "circle.fill" ? color : on ? MicaStyle.accentInk : MicaStyle.secondary).frame(width: 18)
                Text(title).font(.system(size: 13, weight: on ? .medium : .regular)).lineLimit(1); Spacer(minLength: 2)
                if let count, count > 0 { Text("\(count)").font(.system(size: 10, design: .monospaced)).foregroundStyle(on ? MicaStyle.accentInk : MicaStyle.muted).padding(.trailing, 3) }
            }.foregroundStyle(on ? MicaStyle.text : MicaStyle.secondary).padding(.horizontal, 10).frame(height: 34)
                .surfaceCard(8, fill: on ? MicaStyle.raised : .clear, stroke: on ? MicaStyle.line : .clear)
                .overlay(alignment: .trailing) { if on { Capsule().fill(MicaStyle.text.opacity(0.65)).frame(width: 2.5, height: 14).padding(.trailing, 3) } }
        }.buttonStyle(NavHoverButtonStyle()).accessibilityAddTraits(on ? .isSelected : [])
    }

    private var collection: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: model.gridView ? 14 : 10) {
                    ForEach(model.sections) { sec in
                        if let title = sec.title {
                            HStack(spacing: 8) { Text(title).font(.system(size: 11, weight: .medium, design: .monospaced)).foregroundStyle(MicaStyle.secondary); Text("\(sec.items.count)").font(.system(size: 10, design: .monospaced)).foregroundStyle(MicaStyle.muted) }.padding(.top, 2).padding(.bottom, model.gridView ? -2 : 0)
                        }
                        if model.gridView {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 12)], alignment: .leading, spacing: 12) {
                                ForEach(sec.items) { i in ClipCard(model: model, item: i, compact: model.settings.compactCards).frame(height: model.settings.compactCards ? 190 : 232).id(i.id).onAppear { paginate(i) } }
                            }
                        } else { LazyVStack(spacing: 4) { ForEach(sec.items) { i in ClipListRow(model: model, item: i).id(i.id).onAppear { paginate(i) } } } }
                    }
                }.padding(.horizontal, 18).padding(.top, 15).padding(.bottom, 18)
            }.onChange(of: model.selectedIDs) { _, ids in if ids.count == 1, let id = ids.first { withAnimation(.snappy(duration: 0.16)) { proxy.scrollTo(id) } } }
        }
    }
    private func paginate(_ i: ClipItem) { if i.id == model.items.last?.id || i.id == model.items.suffix(8).first?.id { model.loadMore() } }
    private var selectionBar: some View {
        HStack(spacing: 12) {
            Text(model.t("\(model.selectedIDs.count) selected", "已选 \(model.selectedIDs.count) 项")).font(.system(size: 12, weight: .medium)).foregroundStyle(MicaStyle.accentInk); Spacer()
            Button(model.t("Copy Together", "合并复制")) { model.copySelected() }; Button(model.t("Queue", "顺序粘贴")) { model.beginQueue(); queueVisible = true }
            Menu { ForEach(model.boards) { b in Button(b.name) { model.addToBoard(b.id) } } } label: { Image(systemName: "pin") }.fixedSize().help(model.t("Add to collection", "加入收藏夹"))
        }.font(.system(size: 12)).controlSize(.small).padding(.horizontal, 18).padding(.vertical, 11).background(MicaStyle.accentTint).overlay(alignment: .top) { Hairline() }
    }
}

private struct NavHoverButtonStyle: ButtonStyle {
    @State private var hovering = false
    func makeBody(configuration: Configuration) -> some View { configuration.label.background(hovering || configuration.isPressed ? MicaStyle.raised.opacity(0.6) : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous)).onHover { hovering = $0 } }
}

struct ClipListRow: View {
    @Bindable var model: AppModel; let item: ClipItem
    @State private var hovering = false; @Environment(\.colorSchemeContrast) private var contrast
    private var selected: Bool { model.selectedIDs.contains(item.id) }
    var body: some View {
        HStack(spacing: 12) {
            Group {
                if item.kind == .image { ClipThumbnail(url: model.imageURL(item), fit: .fit) } else if item.kind == .color { MicaStyle.color(item.colorHex ?? item.text) }
                else { SourceIcon(bundleID: item.sourceBundleID, size: 28).frame(maxWidth: .infinity, maxHeight: .infinity) }
            }.frame(width: 36, height: 36).clipShape(RoundedRectangle(cornerRadius: 7))
            VStack(alignment: .leading, spacing: 4) {
                SearchHighlightedText(displayTitle, query: model.searchText).font(.system(size: 13, weight: .medium)).lineLimit(1)
                SearchHighlightedText(secondaryText, query: model.searchText).font(.system(size: 11)).foregroundStyle(MicaStyle.secondary).lineLimit(1)
            }; Spacer(minLength: 8)
            if !item.boardIDs.isEmpty { Image(systemName: "pin.fill").font(.system(size: 10)).foregroundStyle(MicaStyle.accentInk) }
            Text(clipAge(item.copiedAt, chinese: model.isChinese, now: model.clockMinute)).font(.system(size: 10, design: .monospaced)).foregroundStyle(MicaStyle.muted).lineLimit(1).fixedSize()
        }.padding(.horizontal, 10).padding(.vertical, 10)
            .surfaceCard(10, fill: selected ? MicaStyle.accentTint : hovering ? MicaStyle.canvas.opacity(0.75) : .clear, stroke: selected ? MicaStyle.accent : contrast == .increased ? MicaStyle.line : .clear, width: selected ? 1.2 : 0.7)
            .contentShape(Rectangle()).onHover { hovering = $0 }.modifier(ClipInteraction(model: model, item: item, selected: selected))
    }
    private var displayTitle: String { let t = item.title.isEmpty ? item.text : item.title; return model.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? t : SearchPresentation.snippet(t, query: model.searchText, limit: 120, leadingContext: 8) }
    private var secondaryText: String {
        if !model.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let ex = SearchPresentation.excerpt(for: item, query: model.searchText, limit: 150, leadingContext: 8)
            if ex.isMatch { if ex.origin == .ocr { return "OCR · \(ex.text)" }; if ex.origin != .title { return ex.text } }
        }
        let d = item.kind == .file ? item.files.map(\.name).joined(separator: ", ") : item.kind == .image ? kindLabel(item.kind, model: model) : item.text.replacingOccurrences(of: "\n", with: " ")
        return d.isEmpty || d == item.title ? item.sourceName : "\(item.sourceName) · \(d)"
    }
}
