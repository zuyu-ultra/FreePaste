import SwiftUI
import AppKit
import MicaCore

struct DrawerView: View {
    @Bindable var model: AppModel; @Environment(\.displayScale) private var displayScale; @Environment(\.colorScheme) private var colorScheme
    @State private var resizeStart: Double?; @State private var resizeStartY: CGFloat?; @State private var resizeHeight: Double?; @State private var queueVisible = false

    var body: some View {
        VStack(spacing: 0) {
            Capsule().fill(Color.primary.opacity(0.16)).frame(width: 34, height: 3.5).frame(maxWidth: .infinity).frame(height: 13).contentShape(Rectangle())
                .onHover { if $0 { NSCursor.resizeUpDown.push() } else { NSCursor.pop() } }
                .gesture(DragGesture(minimumDistance: 0).onChanged { _ in
                    let y = NSEvent.mouseLocation.y; if resizeStart == nil { resizeStart = model.settings.drawerHeight; resizeStartY = y }
                    let h = min(640, max(260, (resizeStart ?? 320) + Double(y - (resizeStartY ?? y)))); resizeHeight = h; model.windows?.updateDrawerFrame(height: h)
                }.onEnded { _ in if let h = resizeHeight { model.settings.drawerHeight = h; model.saveSettings() }; resizeStart = nil; resizeStartY = nil; resizeHeight = nil })
                .accessibilityLabel(model.t("Resize drawer", "调整抽屉高度")).accessibilityValue("\(Int(resizeHeight ?? model.settings.drawerHeight)) pt")
                .accessibilityAdjustableAction { model.settings.drawerHeight = $0 == .increment ? min(640, model.settings.drawerHeight + 20) : max(260, model.settings.drawerHeight - 20); model.saveSettings() }
            HStack(spacing: 12) {
                Button { model.openLibrary() } label: { HStack(spacing: 7) { MicaMark(size: 28); Text("FreePaste").font(.system(size: 15, weight: .medium)).tracking(-0.4) } }.buttonStyle(.plain).help(model.t("Open library", "打开资料库"))
                SearchBar(model: model, drawer: true).frame(width: 300); Hairline(vertical: true).frame(height: 18)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 3) {
                        BoardChip(title: model.t("History", "历史"), symbol: "clock", selected: model.selectedBoardID == nil && !model.favoritesOnly) { model.selectHistory() }
                        BoardChip(title: model.t("Pinned", "收藏"), symbol: "pin", selected: model.favoritesOnly) { model.selectFavorites() }
                        ForEach(model.boards) { b in BoardChip(title: b.name, symbol: "circle.fill", color: MicaStyle.color(b.color), selected: model.selectedBoardID == b.id) { model.selectBoard(b.id) }.boardDropTarget(model, board: b) }
                    }
                }
                IconButton(symbol: "square.grid.2x2", help: model.t("Open library", "打开资料库")) { model.openLibrary() }
                if !model.queue.items.isEmpty {
                    Button { queueVisible.toggle() } label: { Label("\(model.queue.remaining)", systemImage: "list.number").font(.system(size: 12, weight: .medium)).foregroundStyle(MicaStyle.accentInk).padding(.horizontal, 9).padding(.vertical, 7).background(MicaStyle.accentTint, in: Capsule()) }
                        .buttonStyle(.plain).popover(isPresented: $queueVisible) { QueueView(model: model).frame(width: 330) }
                }
                Menu {
                    Button(model.t("New Text", "新建文本")) { model.newText() }; Button(model.t("New Collection", "新建收藏夹")) { model.createBoard() }; Divider()
                    if model.settings.isPaused { Button(model.t("Resume Recording", "恢复记录")) { model.resume() } } else {
                        Menu(model.t("Pause Recording", "暂停记录")) { Button(model.t("15 minutes", "15 分钟")) { model.pause(minutes: 15) }; Button(model.t("1 hour", "1 小时")) { model.pause(minutes: 60) }; Button(model.t("Until I resume", "直到手动恢复")) { model.pause(minutes: nil) } }
                    }
                    Divider(); Button(model.t("Open Library", "打开资料库")) { model.openLibrary() }; Button(model.t("Settings…", "设置…")) { model.openSettings() }
                } label: { Image(systemName: "ellipsis").frame(width: 25, height: 28) }.menuStyle(.borderlessButton).tint(MicaStyle.secondary).foregroundStyle(MicaStyle.secondary).fixedSize().help(model.t("More actions", "更多操作"))
                IconButton(symbol: "xmark", help: model.t("Close", "关闭")) { model.closeDrawer() }
            }.padding(.horizontal, 22).padding(.bottom, 10)
            if model.showFilters { FilterBar(model: model).padding(.horizontal, 22).padding(.bottom, 9) }
            if model.items.isEmpty { EmptyHistoryView(model: model, compact: true) } else {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: 12) {
                            ForEach(Array(model.items.enumerated()), id: \.element.id) { idx, i in
                                ClipCard(model: model, item: i, index: idx, compact: model.settings.compactCards, drawer: true).frame(width: model.settings.compactCards ? 220 : 264).id(i.id).onAppear { if idx >= model.items.count - 8 { model.loadMore() } }
                            }
                        }.padding(.horizontal, 20).padding(.vertical, 5).id("MicaDrawerHistoryStart").background { DrawerScrollWheelBridge().accessibilityHidden(true) }
                    }
                    .onChange(of: model.selectedIDs) { _, ids in if ids.count == 1, let id = ids.first { withAnimation(.snappy(duration: 0.16)) { proxy.scrollTo(id) } } }
                    .onReceive(NotificationCenter.default.publisher(for: .init("MicaFocusSearch"))) { n in
                        guard n.userInfo?["drawer"] as? Bool == true, !model.items.isEmpty else { return }
                        var tx = Transaction(animation: nil); tx.disablesAnimations = true; withTransaction(tx) { proxy.scrollTo("MicaDrawerHistoryStart", anchor: .leading) }
                    }
                }
            }
            StatusBar(model: model, drawer: true).padding(.vertical, 4)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(colorScheme == .dark ? Color(white: 0.11).opacity(0.84) : Color(white: 0.985).opacity(0.86))
            .overlay(alignment: .top) {
                Rectangle().fill(MicaStyle.line).frame(height: 1 / displayScale)
            }
            .clipShape(UnevenRoundedRectangle(topLeadingRadius: 20, bottomLeadingRadius: 0, bottomTrailingRadius: 0, topTrailingRadius: 20, style: .continuous))
            .tint(MicaStyle.accent).micaErrorAlert(model)
    }
}

private struct DrawerScrollWheelBridge: NSViewRepresentable {
    func makeNSView(context: Context) -> DrawerScrollWheelView { DrawerScrollWheelView() }
    func updateNSView(_ v: DrawerScrollWheelView, context: Context) {}
    static func dismantleNSView(_ v: DrawerScrollWheelView, coordinator: ()) { v.stopMonitoring() }
}
@MainActor private final class DrawerScrollWheelView: NSView {
    private var monitor: Any?
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); stopMonitoring(); guard window != nil else { return }; monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] e in MainActor.assumeIsolated { self?.route(e) == true } ? nil : e } }
    func stopMonitoring() { if let m = monitor { NSEvent.removeMonitor(m); monitor = nil } }
    private func route(_ e: NSEvent) -> Bool {
        guard let w = window, e.window === w, w.isVisible, let sv = enclosingScrollView, !sv.isHiddenOrHasHiddenAncestor, sv.bounds.contains(sv.convert(e.locationInWindow, from: nil)), let c = w.contentView,
              DrawerScrollWheelMapping.accepts(hit: c.hitTest(c.superview?.convert(e.locationInWindow, from: nil) ?? e.locationInWindow), in: sv), let h = DrawerScrollWheelMapping.horizontalEvent(from: e) else { return false }
        sv.scrollWheel(with: h); return true
    }
}

enum DrawerScrollWheelMapping {
    static func horizontalEvent(from e: NSEvent) -> NSEvent? {
        guard e.type == .scrollWheel, e.scrollingDeltaX == 0, e.scrollingDeltaY != 0, e.modifierFlags.intersection([.command, .control, .option]).isEmpty, let cg = e.cgEvent?.copy() else { return nil }
        let l = cg.getIntegerValueField(.scrollWheelEventDeltaAxis1), f = cg.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1), p = cg.getIntegerValueField(.scrollWheelEventPointDeltaAxis1)
        cg.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: 0); cg.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: 0); cg.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: 0)
        cg.setIntegerValueField(.scrollWheelEventDeltaAxis2, value: l); cg.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2, value: f); cg.setIntegerValueField(.scrollWheelEventPointDeltaAxis2, value: p)
        return NSEvent(cgEvent: cg)
    }
    @MainActor static func accepts(hit: NSView?, in sv: NSScrollView) -> Bool {
        guard let hit, (hit as? NSScrollView).map({ $0 === sv }) ?? true, hit === sv || hit.enclosingScrollView === sv else { return false }
        var cur: NSView? = hit; while let v = cur, v !== sv { if v is NSSlider || v is NSStepper || v is NSScroller { return false }; cur = v.superview }; return true
    }
}

struct QueueView: View {
    @Bindable var model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) { Text(model.t("Paste queue", "顺序粘贴")).font(.system(size: 16, weight: .semibold)); Text(model.t("\(model.queue.remaining) remaining", "剩余 \(model.queue.remaining) 项")).font(.system(size: 11)).foregroundStyle(.secondary) }; Spacer()
                IconButton(symbol: "arrow.up.arrow.down", help: model.t("Reverse remaining items", "反转剩余顺序")) { model.queueReverse() }; IconButton(symbol: "xmark", help: model.t("End queue", "结束队列")) { model.endQueue() }
            }
            if model.queue.remaining == 0 { Text(model.t("All clips have been sent. You can retry the previous item or end the queue.", "所有内容已发送。可重试上一项，或结束队列。")).font(.system(size: 12)).foregroundStyle(.secondary).padding(.vertical, 10) }
            ScrollView {
                LazyVStack(spacing: 5) {
                    ForEach(Array(model.queue.items.enumerated()), id: \.element) { idx, id in
                        if let i = model.queueItems.first(where: { $0.id == id }) {
                            HStack(spacing: 8) {
                                Image(systemName: idx < model.queue.position ? "checkmark.circle.fill" : idx == model.queue.position ? "arrow.right.circle.fill" : "circle").foregroundStyle(idx == model.queue.position ? MicaStyle.accentInk : Color.secondary.opacity(0.5))
                                Text(i.title).font(.system(size: 12)).lineLimit(1); Spacer(minLength: 1)
                                Menu { Button(model.t("Move Up", "上移")) { model.queueMove(from: idx, to: idx - 1) }.disabled(idx == 0); Button(model.t("Move Down", "下移")) { model.queueMove(from: idx, to: idx + 1) }.disabled(idx == model.queue.items.count - 1); Button(model.t("Remove", "移除")) { model.queueRemove(id) } } label: { Image(systemName: "ellipsis") }.menuStyle(.borderlessButton).fixedSize()
                            }.padding(9).background(idx == model.queue.position ? MicaStyle.accentTint : .clear, in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }
            }.frame(maxHeight: 230)
            HStack {
                Button(model.t("Previous", "上一项")) { model.queuePrevious() }.disabled(model.queue.position == 0); Button(model.t("Skip", "跳过")) { model.queueSkip() }.disabled(model.queue.remaining == 0); Spacer()
                Button(model.t("Paste Next", "粘贴下一项")) { model.pasteNext() }.buttonStyle(.borderedProminent).disabled(model.queue.remaining == 0)
            }.controlSize(.small)
            Text(model.t("Return to your destination app and use the queue shortcut to continue.", "回到目标应用，使用队列快捷键继续粘贴。")).font(.system(size: 10)).foregroundStyle(.tertiary)
        }.padding(20).tint(MicaStyle.accent)
    }
}
