import AppKit
import Carbon
import MicaCore

enum HotkeyError: LocalizedError {
    case identical, reservedPaste, unavailable(OSStatus), handler(OSStatus)
    var errorDescription: String? {
        switch self {
        case .identical: "Choose different shortcuts / 快捷键不能相同"
        case .reservedPaste: "⌘V is reserved for normal paste / ⌘V 保留给系统正常粘贴"
        case .unavailable(let status): "Shortcut is unavailable or already in use (\(status)) / 快捷键冲突或不可用"
        case .handler(let status): "Could not install keyboard handler (\(status)) / 无法注册快捷键"
        }
    }
}

@MainActor
final class HotkeyService {
    private var handler: EventHandlerRef?
    private var drawerRef: EventHotKeyRef?
    private var nextRef: EventHotKeyRef?
    private var plainTextRef: EventHotKeyRef?
    private var onDrawer: (@MainActor () -> Void)?
    private var onNext: (@MainActor () -> Void)?
    private var onPlainText: (@MainActor () -> Void)?
    private var currentDrawer: HotkeySetting?
    private var currentNext: HotkeySetting?
    private var currentPlainText: HotkeySetting?
    private var eventPolicy = HotkeyEventPolicy()

    init() {}

    isolated deinit {
        if let drawerRef { UnregisterEventHotKey(drawerRef) }
        if let nextRef { UnregisterEventHotKey(nextRef) }
        if let plainTextRef { UnregisterEventHotKey(plainTextRef) }
        if let handler { RemoveEventHandler(handler) }
    }

    func register(drawer: HotkeySetting, next: HotkeySetting, plainText: HotkeySetting? = nil,
                  onDrawer: @escaping @MainActor () -> Void,
                  onNext: @escaping @MainActor () -> Void,
                  onPlainText: @escaping @MainActor () -> Void = {}) throws {
        discardPendingEvents()
        try Self.validate([drawer, next] + (plainText.map { [$0] } ?? []))
        let oldDrawer = currentDrawer, oldNext = currentNext, oldPlainText = currentPlainText
        let oldDrawerAction = self.onDrawer, oldNextAction = self.onNext, oldPlainTextAction = self.onPlainText
        unregister()
        do {
            try install(drawer: drawer, next: next, plainText: plainText, onDrawer: onDrawer, onNext: onNext, onPlainText: onPlainText)
        } catch {
            unregister()
            if let oldDrawer, let oldNext, let oldDrawerAction, let oldNextAction {
                try? install(drawer: oldDrawer, next: oldNext, plainText: oldPlainText, onDrawer: oldDrawerAction, onNext: oldNextAction, onPlainText: oldPlainTextAction ?? {})
            }
            throw error
        }
    }

    static func validate(_ shortcuts: [HotkeySetting]) throws {
        guard Set(shortcuts).count == shortcuts.count else { throw HotkeyError.identical }
        guard !shortcuts.contains(HotkeySetting(keyCode: 9, modifiers: 256)) else { throw HotkeyError.reservedPaste }
    }

    /// Uses the Carbon clock because EventRef timestamps use that same clock.
    /// A stale event stays stale even if its MainActor task executes much later.
    func discardPendingEvents() { eventPolicy.discard(through: GetCurrentEventTime()) }

    func unregister() {
        discardPendingEvents()
        if let drawerRef { UnregisterEventHotKey(drawerRef) }
        if let nextRef { UnregisterEventHotKey(nextRef) }
        if let plainTextRef { UnregisterEventHotKey(plainTextRef) }
        if let handler { RemoveEventHandler(handler) }
        drawerRef = nil; nextRef = nil; plainTextRef = nil; handler = nil
        onDrawer = nil; onNext = nil; onPlainText = nil
        currentDrawer = nil; currentNext = nil; currentPlainText = nil
    }

    private func install(drawer: HotkeySetting, next: HotkeySetting, plainText: HotkeySetting?,
                         onDrawer: @escaping @MainActor () -> Void,
                         onNext: @escaping @MainActor () -> Void,
                         onPlainText: @escaping @MainActor () -> Void) throws {
        var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let context = Unmanaged.passUnretained(self).toOpaque()
        let result = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var identifier = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &identifier)
            guard status == noErr, identifier.signature == 0x4D494341 else { return OSStatus(eventNotHandledErr) }
            let service = Unmanaged<HotkeyService>.fromOpaque(context).takeUnretainedValue()
            let id = identifier.id
            let occurredAt = GetEventTime(event)
            Task { @MainActor in service.perform(id, occurredAt: occurredAt) }
            return noErr
        }, 1, &event, context, &handler)
        guard result == noErr else { throw HotkeyError.handler(result) }
        let drawerStatus = RegisterEventHotKey(drawer.keyCode, drawer.modifiers, EventHotKeyID(signature: 0x4D494341, id: 1), GetApplicationEventTarget(), 0, &drawerRef)
        guard drawerStatus == noErr else { throw HotkeyError.unavailable(drawerStatus) }
        let nextStatus = RegisterEventHotKey(next.keyCode, next.modifiers, EventHotKeyID(signature: 0x4D494341, id: 2), GetApplicationEventTarget(), 0, &nextRef)
        guard nextStatus == noErr else { throw HotkeyError.unavailable(nextStatus) }
        if let plainText {
            let status = RegisterEventHotKey(plainText.keyCode, plainText.modifiers, EventHotKeyID(signature: 0x4D494341, id: 3), GetApplicationEventTarget(), 0, &plainTextRef)
            guard status == noErr else { throw HotkeyError.unavailable(status) }
        }
        self.onDrawer = onDrawer; self.onNext = onNext; self.onPlainText = onPlainText
        currentDrawer = drawer; currentNext = next; currentPlainText = plainText
    }

    private func perform(_ id: UInt32, occurredAt: EventTime) {
        guard eventPolicy.accepts(occurredAt: occurredAt) else { return }
        if id == 1 { onDrawer?() }
        else if id == 2 { onNext?() }
        else if id == 3 { onPlainText?() }
    }
}

/// This policy deliberately uses occurrence time, never callback delivery time.
/// Carbon can deliver recording events after a modal alert and actor suspension.
struct HotkeyEventPolicy {
    private(set) var acceptsEventsAfter: EventTime = 0

    mutating func discard(through time: EventTime) {
        acceptsEventsAfter = max(acceptsEventsAfter, time)
    }

    func accepts(occurredAt: EventTime) -> Bool {
        occurredAt.isFinite && occurredAt > acceptsEventsAfter
    }
}
