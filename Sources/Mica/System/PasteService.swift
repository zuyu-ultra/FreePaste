import AppKit
#if !APP_STORE
@preconcurrency import ApplicationServices
#endif
import MicaCore

@MainActor final class PasteService {
    var target: NSRunningApplication? { didSet { onTargetChanged?(destination) } }
    var onTargetChanged: ((PasteDestination?) -> Void)?
    var destination: PasteDestination? {
        guard let t = target, !t.isTerminated, t.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return nil }
        return PasteDestination(name: t.localizedName ?? t.bundleIdentifier ?? "App", bundleID: t.bundleIdentifier, processIdentifier: t.processIdentifier)
    }
    private let pasteboard: NSPasteboard, dispatchQueue = PasteDispatchQueue()
    private let eventDispatcher: (@MainActor (NSRunningApplication?, Int) async -> PasteOutcome)?
    private let activationNotifications: NotificationCenter
    private var observers: [NSObjectProtocol] = []

    init(pasteboard: NSPasteboard = .general, eventDispatcher: (@MainActor (NSRunningApplication?, Int) async -> PasteOutcome)? = nil, activationNotifications: NotificationCenter = NSWorkspace.shared.notificationCenter) {
        self.pasteboard = pasteboard; self.eventDispatcher = eventDispatcher; self.activationNotifications = activationNotifications; rememberTarget()
        observers = [
            activationNotifications.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
                let pid = (n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
                MainActor.assumeIsolated { self?.updateTarget(pid.flatMap(NSRunningApplication.init(processIdentifier:)), pid: pid, capture: .activation) }
            },
            activationNotifications.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] n in
                let pid = (n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
                MainActor.assumeIsolated { if let pid, self?.target?.processIdentifier == pid { self?.target = nil } }
            }
        ]
    }
    isolated deinit { observers.forEach { activationNotifications.removeObserver($0) } }

    #if APP_STORE
    var canPostEvents: Bool { false }
    func requestPermission() {}
    #else
    var canPostEvents: Bool { AXIsProcessTrusted() }
    func requestPermission() { _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary) }
    #endif
    func rememberTarget() { let app = NSWorkspace.shared.frontmostApplication; updateTarget(app, pid: app?.processIdentifier, capture: .explicit) }
    func isCurrent(_ delivery: PasteDelivery) -> Bool { delivery.writtenVersion == pasteboard.changeCount }

    private func updateTarget(_ app: NSRunningApplication?, pid: pid_t?, capture: PasteTargetPolicy.Capture) {
        switch PasteTargetPolicy.action(processIdentifier: pid, currentProcessIdentifier: ProcessInfo.processInfo.processIdentifier, activationPolicy: app?.activationPolicy ?? .prohibited, isTerminated: app?.isTerminated ?? true, capture: capture) {
        case .preserve: break; case .clear: target = nil; case .replace: target = app
        }
    }

    @discardableResult func copy(records: [ClipboardRecord], plainText: String? = nil) -> PasteOutcome {
        let items: [NSPasteboardItem] = plainText.map { let i = NSPasteboardItem(); i.setString($0, forType: .string); return [i] } ?? records.compactMap { rec in
                let i = NSPasteboardItem(); var ok = false
                for f in rec.representations where f.type != ClipboardMonitor.originType.rawValue { ok = i.setData(f.data, forType: NSPasteboard.PasteboardType(f.type)) || ok }
            return ok ? i : nil
        }
        guard !items.isEmpty else { return .failed("No clipboard data / 没有可复制的内容") }
        items.forEach { $0.setString("Mica", forType: ClipboardMonitor.originType) }
        pasteboard.prepareForNewContents(with: .currentHostOnly)
        return pasteboard.writeObjects(items) ? .copiedOnly : .failed("Could not write to clipboard / 无法写入剪贴板")
    }

    func paste(records: [ClipboardRecord], plainText: String? = nil) async -> PasteOutcome { await paste(records: records, plainText: plainText, to: target) }
    func paste(records: [ClipboardRecord], plainText: String? = nil, to destination: NSRunningApplication?) async -> PasteOutcome { await pasteWithFeedback(records: records, plainText: plainText, to: destination).outcome }
    func pasteWithFeedback(records: [ClipboardRecord], plainText: String? = nil, to destination: NSRunningApplication?) async -> PasteDelivery {
        var del = PasteDelivery(outcome: .failed("Paste cancelled"), issue: .cancelled)
        _ = await dispatchQueue.perform { [self] in
            guard !Task.isCancelled else { return del.outcome }
            let o = copy(records: records, plainText: plainText)
            del = o == .copiedOnly ? await postPaste(destination: destination, writtenVersion: pasteboard.changeCount) : .init(outcome: o, issue: records.isEmpty && plainText == nil ? .noContent : .writeFailed)
            return del.outcome
        }; return del
    }

    func pasteCurrentClipboardAsPlainText() async -> PasteOutcome { await pasteCurrentClipboardAsPlainTextWithFeedback(to: target).outcome }
    func pasteCurrentClipboardAsPlainTextWithFeedback(to destination: NSRunningApplication?) async -> PasteDelivery {
        var original: [ClipboardRecord] = [], tempVer: Int?, del = PasteDelivery(outcome: .failed("Paste cancelled"), issue: .cancelled)
        _ = await dispatchQueue.perform(afterDwell: { [self] o in if o == .sent, let tempVer, pasteboard.changeCount == tempVer { _ = copy(records: original) } }) { [self] in
            guard let snap = snapshotCurrentContents() else { del = .init(outcome: .failed("Clipboard changed or could not be read"), issue: .unreadableClipboard); return del.outcome }
            let texts = snap.records.compactMap { ClipboardText.plainText(in: $0.representations) }
            guard texts.count == snap.records.count, !texts.isEmpty else { del = .init(outcome: .failed("Clipboard has no plain text to paste"), issue: .noText); return del.outcome }
            guard pasteboard.changeCount == snap.version else { del = .init(outcome: .failed("Clipboard changed before paste"), issue: .clipboardChanged); return del.outcome }
            original = snap.records; let copied = copy(records: [], plainText: texts.joined(separator: "\n"))
            guard copied == .copiedOnly else { del = .init(outcome: copied, issue: .writeFailed); return del.outcome }
            let ver = pasteboard.changeCount; tempVer = ver; del = await postPaste(destination: destination, writtenVersion: ver); return del.outcome
        }; return del
    }

    private func snapshotCurrentContents() -> (records: [ClipboardRecord], version: Int)? {
        let ver = pasteboard.changeCount; guard let items = pasteboard.pasteboardItems, !items.isEmpty else { return nil }
        var recs: [ClipboardRecord] = []
        for item in items {
            var reps: [ClipboardRepresentation] = []
            for t in item.types { guard let d = item.data(forType: t) else { return nil }; reps.append(.init(type: t.rawValue, data: d)) }
            guard !reps.isEmpty else { return nil }; recs.append(.init(representations: reps))
        }
        return pasteboard.changeCount == ver ? (recs, ver) : nil
    }

    private func postPaste(destination: NSRunningApplication?, writtenVersion: Int) async -> PasteDelivery {
        func res(_ o: PasteOutcome, _ i: PasteDelivery.Issue? = nil) -> PasteDelivery { .init(outcome: o, writtenVersion: writtenVersion, issue: i) }
        if let eventDispatcher { let o = await eventDispatcher(destination, writtenVersion); return res(o, o == .copiedOnly ? .permission : nil) }
        guard pasteboard.changeCount == writtenVersion else { return res(.failed("Clipboard changed before paste"), .clipboardChanged) }
        #if APP_STORE
        return res(.copiedOnly, .permission)
        #else
        guard canPostEvents else { return res(.copiedOnly, .permission) }
        guard let d = destination, d.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return res(.copiedOnly, .noTarget) }
        guard !d.isTerminated else { return res(.failed("Target app closed"), .targetClosed) }
        if NSWorkspace.shared.frontmostApplication?.processIdentifier != d.processIdentifier {
            NSApp.yieldActivation(to: d); guard d.activate(from: .current, options: []) else { return res(.failed("Could not activate target"), .activation) }
        }
        let deadline = ContinuousClock.now.advanced(by: .seconds(1))
        while NSWorkspace.shared.frontmostApplication?.processIdentifier != d.processIdentifier {
            guard !Task.isCancelled, !d.isTerminated, ContinuousClock.now < deadline else { return res(.failed("Target app did not become active"), d.isTerminated ? .targetClosed : .activation) }
            try? await Task.sleep(for: .milliseconds(15))
        }
        try? await Task.sleep(for: .milliseconds(35))
        guard !Task.isCancelled, canPostEvents, NSWorkspace.shared.frontmostApplication?.processIdentifier == d.processIdentifier else { return res(.failed("Focus changed"), .focusChanged) }
        guard pasteboard.changeCount == writtenVersion else { return res(.failed("Clipboard changed before paste"), .clipboardChanged) }
        guard let src = CGEventSource(stateID: .combinedSessionState), let down = CGEvent(keyboardEventSource: src, virtualKey: 9, keyDown: true), let up = CGEvent(keyboardEventSource: src, virtualKey: 9, keyDown: false) else { return res(.failed("Could not send paste event"), .eventFailed) }
        down.flags = .maskCommand; up.flags = .maskCommand; down.post(tap: .cghidEventTap); up.post(tap: .cghidEventTap); return res(.sent)
        #endif
    }
}

enum PasteTargetPolicy {
    enum Capture { case explicit, activation }; enum Action { case preserve, clear, replace }
    static func action(processIdentifier: pid_t?, currentProcessIdentifier: pid_t, activationPolicy: NSApplication.ActivationPolicy, isTerminated: Bool, capture: Capture) -> Action {
        guard let processIdentifier else { return capture == .activation ? .preserve : .clear }
        guard processIdentifier != currentProcessIdentifier else { return .preserve }
        guard !isTerminated else { return .clear }
        return capture == .explicit || activationPolicy == .regular ? .replace : .clear
    }
}

@MainActor final class PasteDispatchQueue {
    private var isPasting = false, waiters: [CheckedContinuation<Void, Never>] = []
    func perform(afterDwell: @MainActor (PasteOutcome) -> Void = { _ in }, _ op: @MainActor () async -> PasteOutcome) async -> PasteOutcome {
        if isPasting { await withCheckedContinuation { waiters.append($0) } } else { isPasting = true }
        defer { if waiters.isEmpty { isPasting = false } else { waiters.removeFirst().resume() } }
        guard !Task.isCancelled else { return .failed("Paste cancelled / 粘贴已取消") }
        let o = await op()
        if o == .sent { await withCheckedContinuation { c in DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(250)) { c.resume() } } }
        afterDwell(o); return o
    }
}
