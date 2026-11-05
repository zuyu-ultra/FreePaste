import SwiftUI
import AppKit
import MicaCore

struct DrawerView: View {
    @Bindable var model: AppModel
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.displayScale) private var displayScale
    @State private var resizeStart: Double?
    @State private var resizeStartMouseY: CGFloat?
    @State private var resizeHeight: Double?
    @State private var queueVisible = false
    var body: some View {
        VStack(spacing: 0) {
            Capsule().fill(.primary.opacity(0.15)).frame(width: 32, height: 3)
                .frame(maxWidth: .infinity).frame(height: 13).contentShape(Rectangle())
                .onHover { over in if over { NSCursor.resizeUpDown.push() } else { NSCursor.pop() } }
                .gesture(DragGesture(minimumDistance: 0).onChanged { _ in
                    let mouseY = NSEvent.mouseLocation.y
                    if resizeStart == nil {
                        resizeStart = model.settings.drawerHeight
                        resizeStartMouseY = mouseY
                    }
                    // Screen coordinates remain stable while the panel's top edge moves.
                    // Keep the preview height out of persisted settings until release.
                    let height = min(640, max(260, (resizeStart ?? 320) + Double(mouseY - (resizeStartMouseY ?? mouseY))))
                    resizeHeight = height
                    model.windows?.updateDrawerFrame(height: height)
                }.onEnded { _ in
                    if let resizeHeight { model.settings.drawerHeight = resizeHeight; model.saveSettings() }
                    resizeStart = nil; resizeStartMouseY = nil; resizeHeight = nil
                })
                .accessibilityLabel(model.t("Resize drawer", "调整抽屉高度"))
                .accessibilityValue("\(Int(resizeHeight ?? model.settings.drawerHeight)) pt")
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: model.settings.drawerHeight = min(640, model.settings.drawerHeight + 20)
                    case .decrement: model.settings.drawerHeight = max(260, model.settings.drawerHeight - 20)
                    @unknown default: return
                    }
                    model.saveSettings()
                }
            HStack(spacing: 12) {
                Button { model.openLibrary() } label: {
                    HStack(spacing: 7) { MicaMark(size: 30); Text("FreePaste").font(.system(size: 15, weight: .medium)).tracking(-0.4) }
                }.buttonStyle(.plain).help(model.t("Open library", "打开资料库"))
                SearchBar(model: model, drawer: true).frame(width: 300)
                Rectangle().fill(MicaStyle.line).frame(width: 1, height: 18)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 2) {
                        BoardChip(title: model.t("History", "历史"), symbol: "clock", selected: model.selectedBoardID == nil && !model.favoritesOnly) { model.selectHistory() }
                        BoardChip(title: model.t("Pinned", "收藏"), symbol: "pin", selected: model.favoritesOnly) { model.selectFavorites() }
                        ForEach(model.boards) { board in
                            BoardChip(title: board.name, symbol: "circle.fill", color: MicaStyle.color(board.color), selected: model.selectedBoardID == board.id) { model.selectBoard(board.id) }
                                .contextMenu { BoardContextMenu(model: model, board: board) }
                                .dropDestination(for: String.self) { strings, _ in
                                    let ids = strings.compactMap(UUID.init(uuidString:))
                                    guard !ids.isEmpty else { return false }
                                    model.addItemsToBoard(ids, boardID: board.id); return true
                                }
                        }
                    }
                }
                IconButton(symbol: "square.grid.2x2", help: model.t("Open library", "打开资料库")) { model.openLibrary() }
                if !model.queue.items.isEmpty {
                    Button { queueVisible.toggle() } label: {
                        Label("\(model.queue.remaining)", systemImage: "list.number").font(.system(size: 12, weight: .medium)).foregroundStyle(MicaStyle.blue)
                            .padding(.horizontal, 9).padding(.vertical, 7).background(MicaStyle.blue.opacity(0.08), in: Capsule())
                    }.buttonStyle(.plain).popover(isPresented: $queueVisible) { QueueView(model: model).frame(width: 330) }
                }
                Menu {
                    Button(model.t("New Text", "新建文本")) { model.newText() }
                    Button(model.t("New Collection", "新建收藏夹")) { model.createBoard() }
                    Divider()
                    if model.settings.isPaused { Button(model.t("Resume Recording", "恢复记录")) { model.resume() } }
                    else {
                        Menu(model.t("Pause Recording", "暂停记录")) {
                            Button(model.t("15 minutes", "15 分钟")) { model.pause(minutes: 15) }
                            Button(model.t("1 hour", "1 小时")) { model.pause(minutes: 60) }
                            Button(model.t("Until I resume", "直到手动恢复")) { model.pause(minutes: nil) }
                        }
                    }
                    Divider()
                    Button(model.t("Open Library", "打开资料库")) { model.openLibrary() }
                    Button(model.t("Settings…", "设置…")) { model.openSettings() }
                } label: { Image(systemName: "ellipsis").frame(width: 25, height: 28) }.menuStyle(.borderlessButton).tint(MicaStyle.secondary).foregroundStyle(MicaStyle.secondary).fixedSize().help(model.t("More actions", "更多操作"))
                IconButton(symbol: "xmark", help: model.t("Close", "关闭")) { model.closeDrawer() }
            }.padding(.horizontal, 22).padding(.bottom, 10)
            if model.showFilters { FilterBar(model: model).padding(.horizontal, 22).padding(.bottom, 9) }
            if model.items.isEmpty { EmptyHistoryView(model: model, compact: true) }
            else {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: 12) {
                            ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
                                ClipCard(model: model, item: item, index: index, compact: model.settings.compactCards, drawer: true)
                                    .frame(width: model.settings.compactCards ? 220 : 264).id(item.id)
                                    .onAppear { if index >= model.items.count - 8 { model.loadMore() } }
                            }
                        }.padding(.horizontal, 20).padding(.vertical, 5)
                            .id("MicaDrawerHistoryStart")
                            .background { DrawerScrollWheelBridge().accessibilityHidden(true) }
                    }
                    .onChange(of: model.selectedIDs) { _, ids in if ids.count == 1, let id = ids.first { proxy.scrollTo(id) } }
                    .onReceive(NotificationCenter.default.publisher(for: .init("MicaFocusSearch"))) { notification in
                        guard notification.userInfo?["drawer"] as? Bool == true,
                              !model.items.isEmpty else { return }
                        // Each opening starts at the newest visible clip, even
                        // when the previous session ended far along the strip.
                        var transaction = Transaction(animation: nil)
                        transaction.disablesAnimations = true
                        withTransaction(transaction) { proxy.scrollTo("MicaDrawerHistoryStart", anchor: .leading) }
                    }
                }
            }
            StatusBar(model: model, drawer: true).padding(.top, 4).padding(.bottom, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(MicaStyle.canvas)
        .overlay(alignment: .top) {
            Rectangle().fill(MicaStyle.line).frame(height: 1 / displayScale).padding(.horizontal, 20)
        }
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 20, bottomLeadingRadius: 0, bottomTrailingRadius: 0, topTrailingRadius: 20, style: .continuous))
        .tint(MicaStyle.blue).micaErrorAlert(model)
    }
}

/// Add mouse-wheel support to this one horizontal collection without replacing
/// SwiftUI's scroll view, lazy layout, or programmatic selection scrolling.
private struct DrawerScrollWheelBridge: NSViewRepresentable {
    func makeNSView(context: Context) -> DrawerScrollWheelView { DrawerScrollWheelView() }
    func updateNSView(_ nsView: DrawerScrollWheelView, context: Context) {}
    static func dismantleNSView(_ nsView: DrawerScrollWheelView, coordinator: ()) {
        nsView.stopMonitoring()
    }
}

@MainActor
private final class DrawerScrollWheelView: NSView {
    private var monitor: Any?

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        stopMonitoring()
        guard window != nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            let consumed = MainActor.assumeIsolated { self?.route(event) == true }
            return consumed ? nil : event
        }
    }

    func stopMonitoring() {
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
    }

    private func route(_ event: NSEvent) -> Bool {
        guard let window, event.window === window, window.isVisible,
              let scrollView = enclosingScrollView,
              !scrollView.isHiddenOrHasHiddenAncestor,
              scrollView.bounds.contains(scrollView.convert(event.locationInWindow, from: nil)),
              let content = window.contentView else { return false }
        // Hit-test from the window so popovers, overlay controls, and the
        // drawer's entrance hit-testing guard retain their normal behavior.
        let hit = content.hitTest(content.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow)
        guard DrawerScrollWheelMapping.accepts(hit: hit, in: scrollView),
              let horizontal = DrawerScrollWheelMapping.horizontalEvent(from: event) else { return false }
        // Deliver directly to AppKit instead of setting an offset or reposting
        // an event. AppKit retains its wheel acceleration, bounds and inertia.
        scrollView.scrollWheel(with: horizontal)
        return true
    }
}

enum DrawerScrollWheelMapping {
    static func horizontalEvent(from event: NSEvent) -> NSEvent? {
        guard event.type == .scrollWheel,
              event.scrollingDeltaX == 0, event.scrollingDeltaY != 0,
              event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
              let cgEvent = event.cgEvent?.copy() else { return nil }
        // A native horizontal or diagonal gesture already has an intended
        // direction. Only vertical wheel input needs an axis conversion.
        let lineDelta = cgEvent.getIntegerValueField(.scrollWheelEventDeltaAxis1)
        let fixedDelta = cgEvent.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1)
        let pixelDelta = cgEvent.getIntegerValueField(.scrollWheelEventPointDeltaAxis1)
        // Quartz synchronizes related delta fields when one is changed, so
        // snapshot all three representations before clearing the vertical axis.
        cgEvent.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: 0)
        cgEvent.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: 0)
        cgEvent.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: 0)
        cgEvent.setIntegerValueField(.scrollWheelEventDeltaAxis2, value: lineDelta)
        cgEvent.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2, value: fixedDelta)
        cgEvent.setIntegerValueField(.scrollWheelEventPointDeltaAxis2, value: pixelDelta)
        return NSEvent(cgEvent: cgEvent)
    }

    @MainActor
    static func accepts(hit: NSView?, in scrollView: NSScrollView) -> Bool {
        guard let hit else { return false }
        // A text editor or another nested scrolling region owns its own wheel.
        if let nested = hit as? NSScrollView, nested !== scrollView { return false }
        guard hit === scrollView || hit.enclosingScrollView === scrollView else { return false }
        var current: NSView? = hit
        while let view = current, view !== scrollView {
            if view is NSSlider || view is NSStepper || view is NSScroller { return false }
            current = view.superview
        }
        return true
    }
}

struct QueueView: View {
    @Bindable var model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(model.t("Paste queue", "顺序粘贴")).font(.system(size: 16, weight: .semibold))
                    Text(model.t("\(model.queue.remaining) remaining", "剩余 \(model.queue.remaining) 项")).font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer()
                IconButton(symbol: "arrow.up.arrow.down", help: model.t("Reverse remaining items", "反转剩余顺序")) { model.queueReverse() }
                IconButton(symbol: "xmark", help: model.t("End queue", "结束队列")) { model.endQueue() }
            }
            if model.queue.remaining == 0 {
                Text(model.t("All clips have been sent. You can retry the previous item or end the queue.", "所有内容已发送。可重试上一项，或结束队列。"))
                    .font(.system(size: 12)).foregroundStyle(.secondary).padding(.vertical, 12)
            }
            ScrollView {
                LazyVStack(spacing: 5) {
                    ForEach(Array(model.queue.items.enumerated()), id: \.element) { index, id in
                        if let item = model.queueItems.first(where: { $0.id == id }) {
                            HStack(spacing: 8) {
                                Image(systemName: index < model.queue.position ? "checkmark.circle.fill" : index == model.queue.position ? "arrow.right.circle.fill" : "circle")
                                    .foregroundStyle(index == model.queue.position ? MicaStyle.blue : Color.secondary.opacity(0.5))
                                Text(item.title).font(.system(size: 12)).lineLimit(1)
                                Spacer(minLength: 1)
                                Menu {
                                    Button(model.t("Move Up", "上移")) { model.queueMove(from: index, to: index - 1) }.disabled(index == 0)
                                    Button(model.t("Move Down", "下移")) { model.queueMove(from: index, to: index + 1) }.disabled(index == model.queue.items.count - 1)
                                    Button(model.t("Remove", "移除")) { model.queueRemove(id) }
                                } label: { Image(systemName: "ellipsis") }.menuStyle(.borderlessButton).fixedSize()
                            }.padding(9).background(index == model.queue.position ? MicaStyle.blue.opacity(0.06) : .clear, in: RoundedRectangle(cornerRadius: 7))
                        }
                    }
                }
            }.frame(maxHeight: 230)
            HStack {
                Button(model.t("Previous", "上一项")) { model.queuePrevious() }.disabled(model.queue.position == 0)
                Button(model.t("Skip", "跳过")) { model.queueSkip() }.disabled(model.queue.remaining == 0)
                Spacer()
                Button(model.t("Paste Next", "粘贴下一项")) { model.pasteNext() }.buttonStyle(.borderedProminent).disabled(model.queue.remaining == 0)
            }.controlSize(.small)
            Text(model.t("Return to your destination app and use the queue shortcut to continue.", "回到目标应用，使用队列快捷键继续粘贴。"))
                .font(.system(size: 10)).foregroundStyle(.tertiary)
        }.padding(20).tint(MicaStyle.blue)
    }
}
