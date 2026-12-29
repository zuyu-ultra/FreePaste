import AppKit
import SwiftUI
import MicaCore

@main @MainActor struct MicaMain {
    static func main() { let app = NSApplication.shared, d = AppDelegate(); app.delegate = d; app.setActivationPolicy(.accessory); app.run(); withExtendedLifetime(d) {} }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var model: AppModel?, windows: WindowCoordinator?, statusItem: NSStatusItem?, menuChinese: Bool?

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            if let u = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"), let i = NSImage(contentsOf: u) { NSApp.applicationIconImage = i }
            let args = CommandLine.arguments, demo = args.contains("--demo") || (Bundle.main.object(forInfoDictionaryKey: "MicaDemoMode") as? Bool == true)
            let root: URL = if let i = args.firstIndex(of: "--data-dir"), args.indices.contains(i + 1) { URL(fileURLWithPath: args[i + 1], isDirectory: true) }
                else if demo { (Bundle.main.object(forInfoDictionaryKey: "MicaDemoDataDirectory") as? String).map { URL(fileURLWithPath: $0, isDirectory: true) } ?? FileManager.default.temporaryDirectory.appendingPathComponent("Mica-Demo", isDirectory: true) }
                else { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Mica", isDirectory: true) }
            let m = try AppModel(root: root, demoMode: demo); model = m; let w = WindowCoordinator(model: m); windows = w; m.windows = w
            buildMainMenu(); installStatusItem(); m.start()
        } catch { let a = NSAlert(); a.messageText = "FreePaste could not open its library"; a.informativeText = error.localizedDescription; a.runModal(); NSApp.terminate(nil) }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { false }
    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows flag: Bool) -> Bool { windows?.showLibrary(); return true }
    func applicationSupportsSecureRestorableState(_ a: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ n: Notification) { model?.stop() }
    func applicationShouldTerminate(_ s: NSApplication) -> NSApplication.TerminateReply { guard let model else { return .terminateNow }; Task { await model.shutdown(); NSApp.reply(toApplicationShouldTerminate: true) }; return .terminateLater }
    func refreshMenus() { guard let model, menuChinese != model.isChinese else { return }; menuChinese = model.isChinese; buildMainMenu(); windows?.refreshTitles(); if let m = statusItem?.menu { populateStatusMenu(m) } }

    private func installStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength); item.autosaveName = "Vestigio.MenuBar"; item.behavior = []; item.isVisible = true
        if let b = item.button { b.image = FreePasteSymbol.menuBarImage(); b.imagePosition = .imageOnly; b.imageScaling = .scaleProportionallyDown; b.title = ""; b.setAccessibilityLabel("FreePaste") }
        let menu = NSMenu(title: "FreePaste"); menu.delegate = self; statusItem = item; populateStatusMenu(menu); item.menu = menu
    }
    private func buildMainMenu() {
        func t(_ e: String, _ z: String) -> String { model?.t(e, z) ?? e }
        func sub(_ title: String, _ items: [(String, Selector?, String)]) -> NSMenu { let m = NSMenu(title: title); for (l, s, k) in items { if l == "-" { m.addItem(.separator()) } else { m.addItem(withTitle: l, action: s, keyEquivalent: k) } }; return m }
        let bar = NSMenu()
        let appM = sub("", [(t("About FreePaste", "关于 FreePaste"), #selector(about), ""), ("-", nil, ""), (t("Open Main Window", "打开主界面"), #selector(library), "0"), (t("Settings…", "设置…"), #selector(settings), ","), ("-", nil, ""), (t("Hide FreePaste", "隐藏 FreePaste"), #selector(NSApplication.hide(_:)), "h"), (t("Quit FreePaste", "退出 FreePaste"), #selector(NSApplication.terminate(_:)), "q")])
        let editM = sub(t("Edit", "编辑"), [(t("Undo", "撤销"), Selector(("undo:")), "z"), (t("Cut", "剪切"), #selector(NSText.cut(_:)), "x"), (t("Copy", "复制"), #selector(NSText.copy(_:)), "c"), (t("Paste", "粘贴"), #selector(NSText.paste(_:)), "v"), (t("Select All", "全选"), #selector(NSText.selectAll(_:)), "a")])
        let winM = sub(t("Window", "窗口"), [(t("Clipboard", "剪贴板"), #selector(drawer), ""), (t("Library", "资料库"), #selector(library), "0"), (t("Minimize", "最小化"), #selector(NSWindow.performMiniaturize(_:)), "m"), (t("Close", "关闭"), #selector(NSWindow.performClose(_:)), "w")])
        for m in [appM, editM, winM] { let i = NSMenuItem(title: m.title, action: nil, keyEquivalent: ""); i.submenu = m; bar.addItem(i) }
        NSApp.mainMenu = bar; NSApp.windowsMenu = winM
    }
    func menuWillOpen(_ menu: NSMenu) { populateStatusMenu(menu) }
    private func populateStatusMenu(_ menu: NSMenu) {
        guard let m = model else { return }; statusItem?.button?.toolTip = m.t("FreePaste — Open library, settings or quit", "FreePaste — 打开主界面、设置或退出"); menu.removeAllItems()
        let h = NSMenuItem(title: "FreePaste", action: nil, keyEquivalent: ""); h.isEnabled = false; menu.addItem(h)
        add(menu, m.t("Open Main Window", "打开主界面"), #selector(library), "0", "square.grid.2x2")
        add(menu, m.t("Open clipboard", "打开剪贴板"), #selector(drawer), "", "rectangle.bottomthird.inset.filled")
        add(menu, m.t("Paste clipboard as plain text", "粘贴当前剪贴板为纯文本"), #selector(plainPaste)); menu.addItem(.separator())
        if m.settings.isPaused { add(menu, m.t("Resume recording", "继续记录"), #selector(resume)) } else {
            let p = NSMenuItem(title: m.t("Pause recording", "暂停记录"), action: nil, keyEquivalent: ""), sub = NSMenu()
            add(sub, m.t("For 15 minutes", "暂停 15 分钟"), #selector(pause15)); add(sub, m.t("For 1 hour", "暂停 1 小时"), #selector(pause60)); add(sub, m.t("Until I resume", "直到手动恢复"), #selector(pauseForever)); p.submenu = sub; menu.addItem(p)
        }
        if !m.queue.items.isEmpty { add(menu, m.t("Paste next in queue", "粘贴队列下一项"), #selector(next)); add(menu, m.t("End queue", "结束队列"), #selector(endQueue)) }
        menu.addItem(.separator()); add(menu, m.t("Settings…", "设置…"), #selector(settings), ",", "gearshape")
        menu.addItem(.separator()); add(menu, m.t("Quit FreePaste", "退出 FreePaste"), #selector(quit), "q")
    }
    private func add(_ m: NSMenu, _ title: String, _ sel: Selector, _ key: String = "", _ sym: String? = nil) { let i = NSMenuItem(title: title, action: sel, keyEquivalent: key); i.target = self; if let sym { i.image = NSImage(systemSymbolName: sym, accessibilityDescription: nil) }; m.addItem(i) }
    @objc private func drawer() { windows?.toggleDrawer() }; @objc private func library() { model?.openLibrary() }; @objc private func settings() { model?.openSettings() }
    @objc private func resume() { model?.resume() }; @objc private func pause15() { model?.pause(minutes: 15) }; @objc private func pause60() { model?.pause(minutes: 60) }; @objc private func pauseForever() { model?.pause(minutes: nil) }
    @objc private func next() { model?.rememberTarget(); model?.pasteNext() }; @objc private func plainPaste() { model?.pasteClipboardAsPlainText() }; @objc private func endQueue() { model?.endQueue() }; @objc private func quit() { NSApp.terminate(nil) }
    @objc private func about() { NSApp.orderFrontStandardAboutPanel(options: [.applicationName: "FreePaste", .applicationVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.4.0", .credits: NSAttributedString(string: model?.t("A trace worth keeping.\nLocal clipboard library for macOS.", "让片段留下痕迹。\nmacOS 本地剪贴板资料库。") ?? "FreePaste")]) }
}

@MainActor final class ClipboardPanel: NSPanel { override var canBecomeKey: Bool { true }; override var canBecomeMain: Bool { false }; override func constrainFrameRect(_ r: NSRect, to s: NSScreen?) -> NSRect { r } }

@MainActor final class WindowCoordinator: NSObject, NSWindowDelegate {
    private unowned let model: AppModel
    private var drawer: ClipboardPanel?, drawerSurface: DrawerSurfaceView?, drawerScreen: NSScreen?, drawerFocusToken = 0
    private let firstDrawerFrame = DrawerFirstFrameScheduler(), pasteFeedback = PasteFeedbackController()
    private var library: NSWindow?, onboarding: NSWindow?, preview: NSWindow?, keyMonitor: Any?, outsideMonitor: Any?, screenObserver: NSObjectProtocol?

    init(model: AppModel) {
        self.model = model; super.init()
        model.onPasteFeedback = { [weak self] fb in guard let self else { return }; self.hideDrawer(animated: false); self.pasteFeedback.show(fb, on: self.drawerScreen ?? self.screenAtPointer(), chinese: self.model.isChinese) { [weak self] in self?.hideDrawer(animated: false); self?.toggleDrawer() } }
        model.onPasteFeedbackDismiss = { [weak self] in self?.pasteFeedback.dismiss() }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown]) { [weak self] e in MainActor.assumeIsolated { self?.handle(e) == nil } ? nil : e }
        outsideMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in Task { @MainActor in self?.hideDrawer() } }
        screenObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in Task { @MainActor in self?.updateDrawerFrame() } }
    }

    func prepareDrawer() {
        guard drawer == nil else { return }
        let p = ClipboardPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isFloatingPanel = true; p.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) + 1); p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .canJoinAllApplications, .transient, .ignoresCycle]
        p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = false; p.isMovableByWindowBackground = false; p.hidesOnDeactivate = false; p.animationBehavior = .none
        let h = NSHostingView(rootView: DrawerView(model: model)); h.sizingOptions = []; let s = DrawerSurfaceView(content: h); p.contentView = s; p.delegate = self; p.isReleasedWhenClosed = false
        drawer = p; drawerSurface = s; updateDrawerFrame(); s.layoutSubtreeIfNeeded(); s.prewarmContent(); s.resetHidden()
    }
    func toggleDrawer() {
        pasteFeedback.dismiss(); if drawerSurface?.isPresented == true || firstDrawerFrame.isPending { hideDrawer(); return }
        model.rememberTarget(); if model.isOnboarding { showOnboarding(); return }
        prepareDrawer(); guard let drawer, let surface = drawerSurface else { return }; drawerScreen = screenAtPointer(); updateDrawerFrame()
        if !drawer.isVisible { surface.layoutSubtreeIfNeeded(); surface.prewarmContent(); surface.resetHidden() }
        drawer.ignoresMouseEvents = true; drawer.makeKeyAndOrderFront(nil); drawerFocusToken += 1; let tok = drawerFocusToken
        if model.selectedIDs.isEmpty, let first = model.items.first { model.select(first) }
        NotificationCenter.default.post(name: .init("MicaFocusSearch"), object: nil, userInfo: ["drawer": true])
        if !surface.hasPresentedFrame, let screen = drawer.screen ?? drawerScreen {
            surface.commitPreparedFrame(); firstDrawerFrame.schedule(on: screen) { [weak self] in guard let self, self.drawerFocusToken == tok, self.drawer?.isVisible == true else { return }; self.beginEntrance(tok) }
        } else { beginEntrance(tok) }
    }
    private func beginEntrance(_ tok: Int) {
        guard let s = drawerSurface else { return }; s.commitPreparedFrame(); s.markFirstFrameReady(); drawer?.ignoresMouseEvents = false
        s.setPresented(true, animated: true) { [weak self] in if let self, self.drawerFocusToken == tok, self.drawerSurface?.isPresented == true { self.model.refresh() } }
    }
    func hideDrawer(animated: Bool = true) {
        drawerFocusToken += 1; let prep = firstDrawerFrame.isPending; firstDrawerFrame.cancel()
        guard let d = drawer, d.isVisible, let s = drawerSurface, s.isPresented || prep || !animated else { return }
        d.ignoresMouseEvents = true; d.resignKey(); s.setPresented(false, animated: animated && !prep) { [weak d] in d?.orderOut(nil) }
    }
    private func screenAtPointer() -> NSScreen? { let l = NSEvent.mouseLocation; return NSScreen.screens.first { $0.frame.contains(l) } ?? NSScreen.main ?? NSScreen.screens.first }
    func updateDrawerFrame(height: Double? = nil) {
        guard let drawer else { return }; if firstDrawerFrame.isPending { hideDrawer(animated: false) }
        guard let screen = drawerScreen.flatMap({ c in NSScreen.screens.first { $0 == c } }) ?? screenAtPointer() else { return }
        drawerScreen = screen; let f = DrawerLayout.frame(on: screen.frame, height: height ?? model.settings.drawerHeight)
        if drawer.frame != f { drawer.setFrame(f, display: false) }; drawerSurface?.layoutSubtreeIfNeeded()
    }

    private func present<V: View>(_ slot: inout NSWindow?, title: String, size: NSSize, minSize: NSSize? = nil, resizable: Bool = true, autosave: String? = nil, regular: Bool = true, view: () -> V) {
        if slot == nil {
            var mask: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]; if resizable { mask.insert(.resizable) }
            let w = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: mask, backing: .buffered, defer: false)
            w.title = title; w.titlebarAppearsTransparent = true; w.backgroundColor = NSColor(MicaStyle.canvas); w.isReleasedWhenClosed = false; w.delegate = self; w.contentView = NSHostingView(rootView: view()); w.center()
            if let minSize { w.minSize = minSize }; if let autosave { w.setFrameAutosaveName(autosave) }; slot = w
        }
        if regular { NSApp.setActivationPolicy(.regular) }; NSApp.activate(); slot?.makeKeyAndOrderFront(nil)
    }
    func showLibrary() { pasteFeedback.dismiss(); model.rememberTarget(); hideDrawer(animated: false); present(&library, title: "FreePaste", size: .init(width: 1120, height: 760), minSize: .init(width: 900, height: 600), autosave: "MicaLibrary") { LibraryView(model: model) } }
    func refreshTitles() {}
    func showSettings() { model.showingSettings = true; showLibrary() }
    func showOnboarding() { present(&onboarding, title: "FreePaste", size: .init(width: 650, height: 580), resizable: false) { OnboardingView(model: model) } }
    func closeOnboarding() { onboarding?.close(); onboarding = nil }
    func showPreview(_ item: ClipItem) { model.rememberTarget(); preview?.close(); preview = nil; present(&preview, title: item.title, size: .init(width: 720, height: 640), minSize: .init(width: 520, height: 440), regular: false) { PreviewView(model: model, item: item) } }
    func windowWillClose(_ n: Notification) {
        if (n.object as? NSWindow) === preview { preview = nil }
        Task { @MainActor [weak self] in guard let self else { return }; if ![self.library, self.onboarding, self.preview].contains(where: { $0?.isVisible == true }) { NSApp.setActivationPolicy(.accessory) } }
    }

    private func handle(_ e: NSEvent) -> NSEvent? {
        if e.type == .leftMouseDown || e.type == .rightMouseDown { if drawer?.isVisible == true, e.window !== drawer { hideDrawer() }; return e }
        guard let win = e.window, win === drawer || win === library || win === preview else { return e }
        let tv = win.firstResponder as? NSTextView; if tv?.hasMarkedText() == true { return e }
        let editing = tv != nil, cmd = e.modifierFlags.contains(.command), shift = e.modifierFlags.contains(.shift), plain = shift != model.settings.defaultPlainPaste
        if win === preview { if e.keyCode == 53 || (!editing && e.keyCode == 49) { preview?.close(); return nil }; if !editing, let a = PreviewCommand.matching(e) { a.post(to: model); return nil }; return e }
        if win === library && model.showingSettings {
            if e.keyCode == 53 && !editing && !model.isRecordingShortcut { model.showingSettings = false; return nil }
            return e
        }
        if cmd, e.charactersIgnoringModifiers == "f" { NotificationCenter.default.post(name: .init("MicaFocusSearch"), object: nil, userInfo: ["drawer": win === drawer]); return nil }
        if e.keyCode == 53 { if win === drawer { hideDrawer() } else { model.selectedIDs = [] }; return nil }
        if cmd, let ch = e.charactersIgnoringModifiers, let n = Int(ch), (1...9).contains(n), model.items.count >= n { model.select(model.items[n - 1]); model.pasteSelected(plain: plain); return nil }
        if editing {
            if tv?.isFieldEditor == true && e.keyCode == 125 { win.makeFirstResponder(nil); model.moveSelection(1); return nil }
            if tv?.isFieldEditor == true && e.keyCode == 36 { if model.selectedIDs.isEmpty, let f = model.items.first { model.select(f) }; model.pasteSelected(plain: plain); return nil }; return e
        }
        if cmd {
            switch e.charactersIgnoringModifiers {
            case "a": model.selectAll(); return nil; case "c": model.copySelected(plain: plain); return nil; case "n": shift ? model.createBoard() : model.newText(); return nil
            case "e": if let i = model.primaryItem { model.editItem(i) }; return nil; case "r": if let i = model.primaryItem { model.renameItem(i) }; return nil
            case "p": model.toggleQuickPin(); return nil; default: break
            }
        }
        switch e.keyCode {
        case 123, 126: model.moveSelection(-1); return nil; case 124, 125: model.moveSelection(1); return nil
        case 36, 76: model.pasteSelected(plain: plain); return nil; case 49: model.showPreview(); return nil; case 51, 117: model.deleteSelected(); return nil; default: return e
        }
    }
}
