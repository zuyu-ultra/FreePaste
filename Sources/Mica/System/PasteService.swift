import AppKit
@preconcurrency import ApplicationServices
import MicaCore

@MainActor
final class PasteService {
    var target: NSRunningApplication? { didSet { onTargetChanged?(destination) } }
    var onTargetChanged: ((PasteDestination?) -> Void)?
    var destination: PasteDestination? {
        guard let target, !target.isTerminated,
              target.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return nil }
        return PasteDestination(name: target.localizedName ?? target.bundleIdentifier ?? "App",
                                bundleID: target.bundleIdentifier, processIdentifier: target.processIdentifier)
    }
    private let pasteboard: NSPasteboard
    private let dispatchQueue = PasteDispatchQueue()
    private let eventDispatcher: (@MainActor (NSRunningApplication?, Int) async -> PasteOutcome)?
    private let activationNotifications: NotificationCenter
    private var activationObserver: NSObjectProtocol?
    private var terminationObserver: NSObjectProtocol?

    /// A dispatcher may be injected to exercise clipboard transactions without
    /// requesting accessibility access or posting real keyboard events.
    init(pasteboard: NSPasteboard = .general,
         eventDispatcher: (@MainActor (NSRunningApplication?, Int) async -> PasteOutcome)? = nil,
         activationNotifications: NotificationCenter = NSWorkspace.shared.notificationCenter) {
        self.pasteboard = pasteboard
        self.eventDispatcher = eventDispatcher
        self.activationNotifications = activationNotifications
        rememberTarget()
        // A user can click an already-visible library window, bypassing every
        // showLibrary/toggleDrawer entry point. Track the last external app so
        // double-clicking a historical item returns to the current destination.
        activationObserver = activationNotifications.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
                                                                  object: nil, queue: .main) { [weak self] notification in
            let processIdentifier = (notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
            MainActor.assumeIsolated {
                self?.updateTarget(processIdentifier.flatMap(NSRunningApplication.init(processIdentifier:)),
                                   processIdentifier: processIdentifier, capture: .activation)
            }
        }
        terminationObserver = activationNotifications.addObserver(forName: NSWorkspace.didTerminateApplicationNotification,
                                                                   object: nil, queue: .main) { [weak self] notification in
            let processIdentifier = (notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
            MainActor.assumeIsolated {
                guard let self, let processIdentifier, self.target?.processIdentifier == processIdentifier else { return }
                self.target = nil
            }
        }
    }

    isolated deinit {
        if let activationObserver { activationNotifications.removeObserver(activationObserver) }
        if let terminationObserver { activationNotifications.removeObserver(terminationObserver) }
    }

    var canPostEvents: Bool { AXIsProcessTrusted() }

    func requestPermission() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
        _ = AXIsProcessTrustedWithOptions(options as CFDictionary)
    }

    func rememberTarget() {
        let application = NSWorkspace.shared.frontmostApplication
        updateTarget(application, processIdentifier: application?.processIdentifier, capture: .explicit)
    }

    private func updateTarget(_ application: NSRunningApplication?, processIdentifier: pid_t?, capture: PasteTargetPolicy.Capture) {
        switch PasteTargetPolicy.action(processIdentifier: processIdentifier,
                                        currentProcessIdentifier: ProcessInfo.processInfo.processIdentifier,
                                        activationPolicy: application?.activationPolicy ?? .prohibited,
                                        isTerminated: application?.isTerminated ?? true, capture: capture) {
        case .preserve: break
        case .clear: target = nil
        case .replace: target = application
        }
    }

    @discardableResult
    func copy(records: [ClipboardRecord], plainText: String? = nil) -> PasteOutcome {
        let items: [NSPasteboardItem]
        if let plainText {
            let item = NSPasteboardItem()
            item.setString(plainText, forType: .string)
            items = [item]
        } else {
            items = records.compactMap { record in
                let item = NSPasteboardItem()
                var hasData = false
                for format in record.representations where format.type != ClipboardMonitor.originType.rawValue {
                    hasData = item.setData(format.data, forType: NSPasteboard.PasteboardType(format.type)) || hasData
                }
                return hasData ? item : nil
            }
        }
        guard !items.isEmpty else { return .failed("No clipboard data / 没有可复制的内容") }
        for item in items { item.setString("Mica", forType: ClipboardMonitor.originType) }
        pasteboard.prepareForNewContents(with: .currentHostOnly)
        guard pasteboard.writeObjects(items) else { return .failed("Could not write to clipboard / 无法写入剪贴板") }
        return .copiedOnly
    }

    func paste(records: [ClipboardRecord], plainText: String? = nil) async -> PasteOutcome {
        await paste(records: records, plainText: plainText, to: target)
    }

    /// Callers preparing image data asynchronously capture the destination at
    /// the user action, before that preparation can yield to app activation.
    /// Explicit nil means copy-only; it must not resolve a later active app.
    func paste(records: [ClipboardRecord], plainText: String? = nil, to destination: NSRunningApplication?) async -> PasteOutcome {
        await pasteWithFeedback(records: records, plainText: plainText, to: destination).outcome
    }

    func pasteWithFeedback(records: [ClipboardRecord], plainText: String? = nil,
                           to destination: NSRunningApplication?) async -> PasteDelivery {
        var delivery = PasteDelivery(outcome: .failed("Paste cancelled"), issue: .cancelled)
        _ = await dispatchQueue.perform { [self] in
            delivery = await dispatch(records: records, plainText: plainText, destination: destination)
            return delivery.outcome
        }
        return delivery
    }

    func isCurrent(_ delivery: PasteDelivery) -> Bool {
        delivery.writtenVersion == pasteboard.changeCount
    }

    /// Paste a plain-text view of the current system clipboard. The original
    /// formats stay in memory only and are restored after the destination's
    /// consumption window, unless another copy has superseded our write.
    func pasteCurrentClipboardAsPlainText() async -> PasteOutcome {
        await pasteCurrentClipboardAsPlainTextWithFeedback(to: target).outcome
    }

    func pasteCurrentClipboardAsPlainTextWithFeedback(to destination: NSRunningApplication?) async -> PasteDelivery {
        var original: [ClipboardRecord] = []
        var temporaryVersion: Int?
        var delivery = PasteDelivery(outcome: .failed("Paste cancelled"), issue: .cancelled)
        _ = await dispatchQueue.perform(afterDwell: { [self] outcome in
            guard outcome == .sent, let temporaryVersion,
                  pasteboard.changeCount == temporaryVersion else { return }
            // copy adds our origin marker so restoring the original formats does
            // not create another history entry or capture previously excluded data.
            _ = copy(records: original)
        }) { [self] in
            guard let snapshot = snapshotCurrentContents() else {
                delivery = .init(outcome: .failed("Clipboard changed or could not be read"), issue: .unreadableClipboard)
                return delivery.outcome
            }
            let text = snapshot.records.compactMap(Self.plainText)
            guard text.count == snapshot.records.count, !text.isEmpty else {
                delivery = .init(outcome: .failed("Clipboard has no plain text to paste"), issue: .noText)
                return delivery.outcome
            }
            guard pasteboard.changeCount == snapshot.version else {
                delivery = .init(outcome: .failed("Clipboard changed before paste"), issue: .clipboardChanged)
                return delivery.outcome
            }
            original = snapshot.records
            let copied = copy(records: [], plainText: text.joined(separator: "\n"))
            guard copied == .copiedOnly else {
                delivery = .init(outcome: copied, issue: .writeFailed)
                return delivery.outcome
            }
            let version = pasteboard.changeCount
            temporaryVersion = version
            // Permission/target fallback deliberately leaves the plain text in
            // place so the user can finish with the ordinary system ⌘V.
            delivery = await postPaste(destination: destination, writtenVersion: version)
            return delivery.outcome
        }
        return delivery
    }

    private func snapshotCurrentContents() -> (records: [ClipboardRecord], version: Int)? {
        let version = pasteboard.changeCount
        guard let items = pasteboard.pasteboardItems, !items.isEmpty else { return nil }
        var records: [ClipboardRecord] = []
        for item in items {
            var representations: [ClipboardRepresentation] = []
            for type in item.types {
                // Never discard an unreadable representation: without a complete
                // snapshot we cannot promise to preserve the original clipboard.
                guard let data = item.data(forType: type) else { return nil }
                representations.append(.init(type: type.rawValue, data: data))
            }
            guard !representations.isEmpty else { return nil }
            records.append(.init(representations: representations))
        }
        guard pasteboard.changeCount == version else { return nil }
        return (records, version)
    }

    private static func plainText(_ record: ClipboardRecord) -> String? {
        func data(_ names: [String]) -> Data? {
            for name in names {
                if let value = record.representations.first(where: { $0.type == name })?.data { return value }
            }
            return nil
        }
        if let value = data(["public.utf8-plain-text", "NSStringPboardType", "public.plain-text"]),
           let text = String(data: value, encoding: .utf8), !text.isEmpty { return text }
        if let value = data(["public.utf16-external-plain-text", "public.utf16-plain-text"]),
           let text = String(data: value, encoding: .utf16), !text.isEmpty { return text }
        if let value = data(["public.rtf", "NeXT Rich Text Format v1.0 pasteboard type"]),
           let text = NSAttributedString(rtf: value, documentAttributes: nil)?.string, !text.isEmpty { return text }
        if let value = data(["public.html", "Apple HTML pasteboard type"]),
           let markup = String(data: value, encoding: .utf8) {
            // Reuse the local parser; AppKit's HTML importer can load remote resources.
            let text = ClipboardSnapshot.plainHTML(markup)
            if !text.isEmpty { return text }
        }
        return nil
    }

    private func dispatch(records: [ClipboardRecord], plainText: String?, destination: NSRunningApplication?) async -> PasteDelivery {
        guard !Task.isCancelled else { return .init(outcome: .failed("Paste cancelled"), issue: .cancelled) }
        let outcome = copy(records: records, plainText: plainText)
        guard outcome == .copiedOnly else { return .init(outcome: outcome, issue: records.isEmpty && plainText == nil ? .noContent : .writeFailed) }
        return await postPaste(destination: destination, writtenVersion: pasteboard.changeCount)
    }

    private func postPaste(destination: NSRunningApplication?, writtenVersion: Int) async -> PasteDelivery {
        func result(_ outcome: PasteOutcome, _ issue: PasteDelivery.Issue? = nil) -> PasteDelivery {
            .init(outcome: outcome, writtenVersion: writtenVersion, issue: issue)
        }
        if let eventDispatcher {
            let outcome = await eventDispatcher(destination, writtenVersion)
            return result(outcome, outcome == .copiedOnly ? .permission : nil)
        }
        guard pasteboard.changeCount == writtenVersion else {
            return result(.failed("Clipboard changed before paste"), .clipboardChanged)
        }
        guard canPostEvents else { return result(.copiedOnly, .permission) }
        guard let destination,
              destination.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return result(.copiedOnly, .noTarget) }
        guard !destination.isTerminated else { return result(.failed("Target app closed"), .targetClosed) }
        if NSWorkspace.shared.frontmostApplication?.processIdentifier != destination.processIdentifier {
            NSApp.yieldActivation(to: destination)
            guard destination.activate(from: .current, options: []) else {
                return result(.failed("Could not activate target"), .activation)
            }
        }
        let deadline = ContinuousClock.now.advanced(by: .seconds(1))
        while NSWorkspace.shared.frontmostApplication?.processIdentifier != destination.processIdentifier {
            guard !Task.isCancelled, !destination.isTerminated, ContinuousClock.now < deadline else {
                return result(.failed("Target app did not become active"), destination.isTerminated ? .targetClosed : .activation)
            }
            try? await Task.sleep(for: .milliseconds(20))
        }
        try? await Task.sleep(for: .milliseconds(40))
        guard !Task.isCancelled, canPostEvents,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == destination.processIdentifier else {
            return result(.failed("Focus changed"), .focusChanged)
        }
        guard pasteboard.changeCount == writtenVersion else {
            return result(.failed("Clipboard changed before paste"), .clipboardChanged)
        }
        guard let source = CGEventSource(stateID: .combinedSessionState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: false) else {
            return result(.failed("Could not send paste event"), .eventFailed)
        }
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
        // This reports dispatch, not whether an arbitrary destination accepted it.
        return result(.sent)
    }
}

/// Explicit invocation can originate in an accessory application with an
/// editable panel. Passive tracking accepts ordinary apps, while clearing an
/// unsupported external destination instead of retaining an unrelated one.
enum PasteTargetPolicy {
    enum Capture { case explicit, activation }
    enum Action { case preserve, clear, replace }

    static func action(processIdentifier: pid_t?, currentProcessIdentifier: pid_t,
                       activationPolicy: NSApplication.ActivationPolicy,
                       isTerminated: Bool, capture: Capture) -> Action {
        guard let processIdentifier else { return capture == .activation ? .preserve : .clear }
        guard processIdentifier != currentProcessIdentifier else { return .preserve }
        guard !isTerminated else { return .clear }
        return capture == .explicit || activationPolicy == .regular ? .replace : .clear
    }
}

/// Serialize the clipboard write and event together, retaining the current
/// payload briefly after dispatch so normal target event processing can read it.
@MainActor
final class PasteDispatchQueue {
    private var isPasting = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func perform(afterDwell: @MainActor (PasteOutcome) -> Void = { _ in },
                 _ operation: @MainActor () async -> PasteOutcome) async -> PasteOutcome {
        await acquire()
        defer { release() }
        guard !Task.isCancelled else { return .failed("Paste cancelled / 粘贴已取消") }
        let outcome = await operation()
        if outcome == .sent {
            // CGEvent has no destination-consumption receipt. This 250ms dwell
            // prevents immediate queued overwrites for normal responsive apps;
            // it is not a guarantee that a stalled app accepted the paste.
            // Cancellation must not shorten the dwell after an event was sent.
            await withCheckedContinuation { continuation in
                DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(250)) { continuation.resume() }
            }
        }
        // Completion still owns the lock: a temporary plain-text payload must
        // restore its rich original before the next queued paste snapshots it.
        afterDwell(outcome)
        return outcome
    }

    private func acquire() async {
        if !isPasting { isPasting = true; return }
        await withCheckedContinuation { waiters.append($0) }
    }

    private func release() {
        if waiters.isEmpty { isPasting = false }
        else { waiters.removeFirst().resume() }
    }
}
