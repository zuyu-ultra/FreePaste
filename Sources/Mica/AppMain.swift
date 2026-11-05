import AppKit
import SwiftUI
import MicaCore

@main
@MainActor
struct MicaMain {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
        withExtendedLifetime(delegate) {}
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var model: AppModel?
    private var windows: WindowCoordinator?
    private var statusItem: NSStatusItem?
    private var menuChinese: Bool?

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            if let iconURL = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"), let icon = NSImage(contentsOf: iconURL) {
                NSApp.applicationIconImage = icon
            }
            let args = CommandLine.arguments
            // An isolated preview bundle can opt into the same safe demo mode
            // when launched from Finder, without shell launch arguments.
            let demo = args.contains("--demo") || (Bundle.main.object(forInfoDictionaryKey: "MicaDemoMode") as? Bool == true)
            let root: URL
            if let index = args.firstIndex(of: "--data-dir"), args.indices.contains(index + 1) { root = URL(fileURLWithPath: args[index + 1], isDirectory: true) }
            else if demo {
                let demoDirectory = Bundle.main.object(forInfoDictionaryKey: "MicaDemoDataDirectory") as? String
                root = demoDirectory.map { URL(fileURLWithPath: $0, isDirectory: true) }
                    ?? FileManager.default.temporaryDirectory.appendingPathComponent("Mica-Demo", isDirectory: true)
            }
            else { root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Mica", isDirectory: true) }
            let model = try AppModel(root: root, demoMode: demo)
            self.model = model
            let windows = WindowCoordinator(model: model); self.windows = windows; model.windows = windows
            buildMainMenu()
            installStatusItem()
            model.start()
        } catch {
            let alert = NSAlert(); alert.messageText = "FreePaste could not open its library"; alert.informativeText = error.localizedDescription
            alert.runModal(); NSApp.terminate(nil)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { windows?.showLibrary(); return true }
    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ notification: Notification) { model?.stop() }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model else { return .terminateNow }
        Task { await model.shutdown(); NSApp.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }

    func refreshMenus() {
        guard let model, menuChinese != model.isChinese else { return }
        menuChinese = model.isChinese; buildMainMenu(); windows?.refreshTitles()
        if let menu = statusItem?.menu { populateStatusMenu(menu) }
    }

    private func installStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.autosaveName = "Vestigio.MenuBar"
        // This is the persistent entry point after the last window closes.
        item.behavior = []
        item.isVisible = true
        if let button = item.button {
            let mark = FreePasteSymbol.menuBarImage()
            button.image = mark
            button.imagePosition = .imageOnly
            button.imageScaling = .scaleProportionallyDown
            button.title = ""
            button.setAccessibilityLabel("FreePaste")
        }
        let menu = NSMenu(title: "FreePaste")
        menu.delegate = self
        statusItem = item
        // Give AppKit a complete menu on the very first click.
        populateStatusMenu(menu)
        item.menu = menu
    }
    private func buildMainMenu() {
        func t(_ en: String, _ zh: String) -> String { model?.t(en, zh) ?? en }
        let menu = NSMenu()
        let appItem = NSMenuItem(); menu.addItem(appItem)
        let app = NSMenu(); appItem.submenu = app
        app.addItem(withTitle: t("About FreePaste", "关于 FreePaste"), action: #selector(about), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: t("Open Main Window", "打开主界面"), action: #selector(library), keyEquivalent: "0")
        app.addItem(withTitle: t("Settings…", "设置…"), action: #selector(settings), keyEquivalent: ",")
        app.addItem(.separator())
        app.addItem(withTitle: t("Hide FreePaste", "隐藏 FreePaste"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: t("Quit FreePaste", "退出 FreePaste"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let editItem = NSMenuItem(title: t("Edit", "编辑"), action: nil, keyEquivalent: ""); menu.addItem(editItem)
        let edit = NSMenu(title: t("Edit", "编辑")); editItem.submenu = edit
        edit.addItem(withTitle: t("Undo", "撤销"), action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: t("Cut", "剪切"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: t("Copy", "复制"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: t("Paste", "粘贴"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: t("Select All", "全选"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let windowItem = NSMenuItem(title: t("Window", "窗口"), action: nil, keyEquivalent: ""); menu.addItem(windowItem)
        let windowMenu = NSMenu(title: t("Window", "窗口")); windowItem.submenu = windowMenu
        windowMenu.addItem(withTitle: t("Clipboard", "剪贴板"), action: #selector(drawer), keyEquivalent: "")
        windowMenu.addItem(withTitle: t("Library", "资料库"), action: #selector(library), keyEquivalent: "0")
        windowMenu.addItem(withTitle: t("Minimize", "最小化"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: t("Close", "关闭"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        NSApp.mainMenu = menu; NSApp.windowsMenu = windowMenu
    }

    func menuWillOpen(_ menu: NSMenu) {
        populateStatusMenu(menu)
    }
    private func populateStatusMenu(_ menu: NSMenu) {
        guard let model else { return }
        statusItem?.button?.toolTip = model.t("FreePaste — Open library, settings or quit", "FreePaste — 打开主界面、设置或退出")
        menu.removeAllItems()
        let heading = NSMenuItem(title: "FreePaste", action: nil, keyEquivalent: ""); heading.isEnabled = false; menu.addItem(heading)
        add(menu, model.t("Open Main Window", "打开主界面"), #selector(library), key: "0", symbol: "square.grid.2x2")
        add(menu, model.t("Open clipboard", "打开剪贴板"), #selector(drawer), symbol: "rectangle.bottomthird.inset.filled")
        add(menu, model.t("Paste clipboard as plain text", "粘贴当前剪贴板为纯文本"), #selector(plainPaste))
        menu.addItem(.separator())
        if model.settings.isPaused { add(menu, model.t("Resume recording", "继续记录"), #selector(resume)) }
        else {
            let pause = NSMenuItem(title: model.t("Pause recording", "暂停记录"), action: nil, keyEquivalent: "")
            let submenu = NSMenu(); pause.submenu = submenu
            add(submenu, model.t("For 15 minutes", "暂停 15 分钟"), #selector(pause15))
            add(submenu, model.t("For 1 hour", "暂停 1 小时"), #selector(pause60))
            add(submenu, model.t("Until I resume", "直到手动恢复"), #selector(pauseForever))
            menu.addItem(pause)
        }
        if !model.queue.items.isEmpty {
            add(menu, model.t("Paste next in queue", "粘贴队列下一项"), #selector(next))
            add(menu, model.t("End queue", "结束队列"), #selector(endQueue))
        }
        menu.addItem(.separator())
        add(menu, model.t("Settings…", "设置…"), #selector(settings), key: ",", symbol: "gearshape")
        menu.addItem(.separator())
        add(menu, model.t("Quit FreePaste", "退出 FreePaste"), #selector(quit), key: "q")
    }
    private func add(_ menu: NSMenu, _ title: String, _ action: Selector, key: String = "", symbol: String? = nil) {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        if let symbol { item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
        menu.addItem(item)
    }
    @objc private func drawer() { windows?.toggleDrawer() }
    @objc private func library() { windows?.showLibrary() }
    @objc private func settings() { windows?.showSettings() }
    @objc private func resume() { model?.resume() }
    @objc private func pause15() { model?.pause(minutes: 15) }
    @objc private func pause60() { model?.pause(minutes: 60) }
    @objc private func pauseForever() { model?.pause(minutes: nil) }
    @objc private func next() { model?.rememberTarget(); model?.pasteNext() }
    @objc private func plainPaste() { model?.pasteClipboardAsPlainText() }
    @objc private func endQueue() { model?.endQueue() }
    @objc private func quit() { NSApp.terminate(nil) }
    @objc private func about() {
        NSApp.orderFrontStandardAboutPanel(options: [.applicationName: "FreePaste", .applicationVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.3.0", .credits: NSAttributedString(string: model?.t("A trace worth keeping.\nLocal clipboard library for macOS.", "让片段留下痕迹。\nmacOS 本地剪贴板资料库。") ?? "FreePaste")])
    }
}

@MainActor
final class ClipboardPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

@MainActor
final class WindowCoordinator: NSObject, NSWindowDelegate {
    private unowned let model: AppModel
    private var drawer: ClipboardPanel?
    private var drawerSurface: DrawerSurfaceView?
    private var drawerScreen: NSScreen?
    private var drawerFocusToken = 0
    private let firstDrawerFrame = DrawerFirstFrameScheduler()
    private var library: NSWindow?
    private var settingsWindow: NSWindow?
    private var onboarding: NSWindow?
    private var preview: NSWindow?
    private var keyMonitor: Any?
    private var outsideMonitor: Any?
    private var screenObserver: NSObjectProtocol?
    private let pasteFeedback = PasteFeedbackController()

    init(model: AppModel) {
        self.model = model
        super.init()
        model.onPasteFeedback = { [weak self] feedback in
            guard let self else { return }
            // Preparation can fail before the normal paste path closes the
            // drawer. Its dock-level surface must not obscure recovery feedback.
            self.hideDrawer(animated: false)
            self.pasteFeedback.show(feedback, on: self.drawerScreen ?? self.screenAtPointer(), chinese: self.model.isChinese) { [weak self] in
                guard let self else { return }
                self.hideDrawer(animated: false)
                self.toggleDrawer()
            }
        }
        model.onPasteFeedbackDismiss = { [weak self] in self?.pasteFeedback.dismiss() }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown]) { [weak self] event in
            let consumed = MainActor.assumeIsolated { self?.handle(event) == nil }
            return consumed ? nil : event
        }
        outsideMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in self?.hideDrawer() }
        }
        screenObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.updateDrawerFrame() }
        }
    }

    func prepareDrawer() {
        guard drawer == nil else { return }
        let panel = ClipboardPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .canJoinAllApplications, .transient, .ignoresCycle]
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = false
        panel.isMovableByWindowBackground = false; panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        let hosting = NSHostingView(rootView: DrawerView(model: model))
        // This panel has a fixed screen-sized frame; intrinsic sizing changes
        // must not compete with the first SwiftUI layout.
        hosting.sizingOptions = []
        let surface = DrawerSurfaceView(content: hosting)
        panel.contentView = surface
        panel.delegate = self; panel.isReleasedWhenClosed = false
        drawer = panel; drawerSurface = surface
        updateDrawerFrame()
        surface.layoutSubtreeIfNeeded()
        surface.prewarmContent()
        surface.resetHidden()
    }

    func toggleDrawer() {
        pasteFeedback.dismiss()
        if drawerSurface?.isPresented == true || firstDrawerFrame.isPending { hideDrawer(); return }
        model.rememberTarget()
        if model.isOnboarding { showOnboarding(); return }
        prepareDrawer()
        guard let drawer, let drawerSurface else { return }
        drawerScreen = screenAtPointer()
        updateDrawerFrame()
        if !drawer.isVisible {
            drawerSurface.layoutSubtreeIfNeeded()
            drawerSurface.prewarmContent()
            drawerSurface.resetHidden()
        }
        drawer.ignoresMouseEvents = true
        drawer.makeKeyAndOrderFront(nil)
        drawerFocusToken += 1
        let focusToken = drawerFocusToken
        NotificationCenter.default.post(name: .init("MicaFocusSearch"), object: nil, userInfo: ["drawer": true])
        if !drawerSurface.hasPresentedFrame, let screen = drawer.screen ?? drawerScreen {
            // Submit a completely hidden frame, then let SwiftUI's initial
            // focus/tasks settle before starting the 220 ms animation clock.
            drawerSurface.commitPreparedFrame()
            firstDrawerFrame.schedule(on: screen) { [weak self] in
                guard let self, self.drawerFocusToken == focusToken, self.drawer?.isVisible == true else { return }
                self.beginDrawerEntrance(focusToken: focusToken)
            }
        } else {
            beginDrawerEntrance(focusToken: focusToken)
        }
    }

    private func beginDrawerEntrance(focusToken: Int) {
        guard let drawerSurface else { return }
        drawerSurface.commitPreparedFrame()
        drawerSurface.markFirstFrameReady()
        drawer?.ignoresMouseEvents = false
        drawerSurface.setPresented(true, animated: true) { [weak self] in
            guard let self, self.drawerFocusToken == focusToken, self.drawerSurface?.isPresented == true else { return }
            // Existing history is ready at open. Avoid replacing the observable
            // collection while its entire surface is moving.
            self.model.refresh()
        }
    }

    func hideDrawer(animated: Bool = true) {
        drawerFocusToken += 1
        let wasPreparing = firstDrawerFrame.isPending
        firstDrawerFrame.cancel()
        guard let drawer, drawer.isVisible, let drawerSurface else { return }
        guard drawerSurface.isPresented || wasPreparing || !animated else { return }
        // Release keyboard focus immediately, even while the surface exits.
        drawer.ignoresMouseEvents = true
        drawer.resignKey()
        drawerSurface.setPresented(false, animated: animated && !wasPreparing) { [weak drawer] in drawer?.orderOut(nil) }
    }

    private func screenAtPointer() -> NSScreen? {
        let location = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(location) } ?? NSScreen.main ?? NSScreen.screens.first
    }

    func updateDrawerFrame(height: Double? = nil) {
        guard let drawer else { return }
        // A pending first frame belongs to the old screen geometry. Dismiss it
        // rather than letting a stale callback reveal it on a different display.
        if firstDrawerFrame.isPending { hideDrawer(animated: false) }
        let current = drawerScreen.flatMap { chosen in NSScreen.screens.first { $0 == chosen } }
        guard let screen = current ?? screenAtPointer() else { return }
        drawerScreen = screen
        let frame = DrawerLayout.frame(on: screen.frame, height: height ?? model.settings.drawerHeight)
        if drawer.frame != frame { drawer.setFrame(frame, display: false) }
        drawerSurface?.layoutSubtreeIfNeeded()
    }

    private func window<V: View>(title: String, size: NSSize, view: V, resizable: Bool = true) -> NSWindow {
        var style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
        if resizable { style.insert(.resizable) }
        let result = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: style, backing: .buffered, defer: false)
        result.title = title; result.titlebarAppearsTransparent = true
        result.backgroundColor = NSColor(MicaStyle.canvas)
        result.isReleasedWhenClosed = false; result.delegate = self
        result.contentView = NSHostingView(rootView: view)
        result.center(); return result
    }
    func showLibrary() {
        pasteFeedback.dismiss()
        model.rememberTarget()
        hideDrawer(animated: false)
        if library == nil {
            library = window(title: "FreePaste", size: NSSize(width: 1120, height: 760), view: LibraryView(model: model))
            library?.minSize = NSSize(width: 900, height: 600)
            library?.setFrameAutosaveName("MicaLibrary")
        }
        NSApp.setActivationPolicy(.regular); NSApp.activate()
        library?.makeKeyAndOrderFront(nil)
    }
    func refreshTitles() { settingsWindow?.title = model.t("FreePaste Settings", "FreePaste 设置") }
    func showSettings() {
        pasteFeedback.dismiss()
        model.rememberTarget()
        if settingsWindow == nil { settingsWindow = window(title: model.t("FreePaste Settings", "FreePaste 设置"), size: NSSize(width: 820, height: 650), view: SettingsView(model: model), resizable: false) }
        NSApp.setActivationPolicy(.regular); NSApp.activate(); settingsWindow?.makeKeyAndOrderFront(nil)
    }
    func showOnboarding() {
        if onboarding == nil { onboarding = window(title: "FreePaste", size: NSSize(width: 650, height: 580), view: OnboardingView(model: model), resizable: false) }
        NSApp.setActivationPolicy(.regular); NSApp.activate(); onboarding?.makeKeyAndOrderFront(nil)
    }
    func closeOnboarding() { onboarding?.close(); onboarding = nil }
    func showPreview(_ item: ClipItem) {
        model.rememberTarget()
        if let preview { preview.close() }
        preview = window(title: item.title, size: NSSize(width: 720, height: 640), view: PreviewView(model: model, item: item))
        preview?.minSize = NSSize(width: 520, height: 440)
        NSApp.activate(); preview?.makeKeyAndOrderFront(nil)
    }
    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        if window === preview { preview = nil }
        Task { @MainActor [weak self] in
            guard let self else { return }
            if ![self.library, self.settingsWindow, self.onboarding, self.preview].contains(where: { $0?.isVisible == true }) { NSApp.setActivationPolicy(.accessory) }
        }
    }

    private func handle(_ event: NSEvent) -> NSEvent? {
        if event.type == .leftMouseDown || event.type == .rightMouseDown {
            if drawer?.isVisible == true, event.window !== drawer { hideDrawer() }
            return event
        }
        guard let eventWindow = event.window,
              eventWindow === drawer || eventWindow === library || eventWindow === preview else { return event }
        let text = event.window?.firstResponder as? NSTextView
        if text?.hasMarkedText() == true { return event }
        let editing = text != nil
        let command = event.modifierFlags.contains(.command), shift = event.modifierFlags.contains(.shift)
        if event.window === preview {
            if event.keyCode == 53 || (!editing && event.keyCode == 49) { preview?.close(); return nil }
            // A preview can remain open after the library's selection changes.
            // Leave text selection/IME/native controls alone and never send its
            // unhandled keys through the underlying collection's shortcuts.
            if !editing, let action = PreviewCommand.matching(event) { action.post(to: model); return nil }
            return event
        }
        if command, event.charactersIgnoringModifiers == "f" {
            NotificationCenter.default.post(name: .init("MicaFocusSearch"), object: nil, userInfo: ["drawer": event.window === drawer]); return nil
        }
        if event.keyCode == 53 {
            if event.window === drawer { hideDrawer() }
            else { model.selectedIDs = [] }
            return nil
        }
        if command, let characters = event.charactersIgnoringModifiers, let number = Int(characters), (1...9).contains(number), model.items.count >= number {
            model.select(model.items[number - 1]); model.pasteSelected(plain: shift); return nil
        }
        if editing {
            if text?.isFieldEditor == true && event.keyCode == 125 {
                event.window?.makeFirstResponder(nil); model.moveSelection(1); return nil
            }
            if text?.isFieldEditor == true && event.keyCode == 36 {
                if model.selectedIDs.isEmpty, let item = model.items.first { model.select(item) }
                model.pasteSelected(plain: shift); return nil
            }
            return event
        }
        if command {
            switch event.charactersIgnoringModifiers {
            case "a": model.selectAll(); return nil
            case "c": model.copySelected(plain: shift); return nil
            case "n": shift ? model.createBoard() : model.newText(); return nil
            case "e": if let item = model.primaryItem { model.editItem(item) }; return nil
            case "r": if let item = model.primaryItem { model.renameItem(item) }; return nil
            default: break
            }
        }
        switch event.keyCode {
        case 123, 126: model.moveSelection(-1); return nil
        case 124, 125: model.moveSelection(1); return nil
        case 36, 76: model.pasteSelected(plain: shift); return nil
        case 49: model.showPreview(); return nil
        case 51, 117: model.deleteSelected(); return nil
        default: return event
        }
    }
}
