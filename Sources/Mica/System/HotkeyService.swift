import AppKit
import Carbon
import MicaCore

enum HotkeyError: LocalizedError {
    case identical, reservedPaste, unavailable(OSStatus), handler(OSStatus)
    var errorDescription: String? {
        switch self {
        case .identical: "Choose different shortcuts / 快捷键不能相同"
        case .reservedPaste: "⌘V is reserved for normal paste / ⌘V 保留给系统正常粘贴"
        case .unavailable(let s): "Shortcut is unavailable or already in use (\(s)) / 快捷键冲突或不可用"
        case .handler(let s): "Could not install keyboard handler (\(s)) / 无法注册快捷键"
        }
    }
}

@MainActor final class HotkeyService {
    private struct Slot { let setting: HotkeySetting; let action: @MainActor () -> Void; var ref: EventHotKeyRef? }
    private var handler: EventHandlerRef?, slots: [UInt32: Slot] = [:], eventPolicy = HotkeyEventPolicy()
    init() {}
    isolated deinit { unregister() }

    func register(drawer: HotkeySetting, next: HotkeySetting, plainText: HotkeySetting? = nil, onDrawer: @escaping @MainActor () -> Void, onNext: @escaping @MainActor () -> Void, onPlainText: @escaping @MainActor () -> Void = {}) throws {
        discardPendingEvents(); try Self.validate([drawer, next] + (plainText.map { [$0] } ?? []))
        let prev = slots.mapValues { ($0.setting, $0.action) }; unregister()
        let desired: [(UInt32, HotkeySetting, @MainActor () -> Void)] = [(1, drawer, onDrawer), (2, next, onNext)] + (plainText.map { [(UInt32(3), $0, onPlainText)] } ?? [])
        do { try install(desired) } catch {
            unregister(); if !prev.isEmpty { try? install(prev.sorted { $0.key < $1.key }.map { ($0.key, $0.value.0, $0.value.1) }) }; throw error
        }
    }
    static func validate(_ shortcuts: [HotkeySetting]) throws {
        guard Set(shortcuts).count == shortcuts.count else { throw HotkeyError.identical }
        guard !shortcuts.contains(HotkeySetting(keyCode: 9, modifiers: 256)) else { throw HotkeyError.reservedPaste }
    }
    func discardPendingEvents() { eventPolicy.discard(through: GetCurrentEventTime()) }
    func unregister() { discardPendingEvents(); slots.values.compactMap(\.ref).forEach { UnregisterEventHotKey($0) }; if let handler { RemoveEventHandler(handler) }; handler = nil; slots.removeAll() }

    private func install(_ entries: [(UInt32, HotkeySetting, @MainActor () -> Void)]) throws {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let res = InstallEventHandler(GetApplicationEventTarget(), { _, event, ctx in
            guard let event, let ctx else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr, id.signature == 0x4D494341 else { return OSStatus(eventNotHandledErr) }
            let svc = Unmanaged<HotkeyService>.fromOpaque(ctx).takeUnretainedValue(), keyID = id.id, at = GetEventTime(event)
            Task { @MainActor in svc.perform(keyID, occurredAt: at) }; return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard res == noErr else { throw HotkeyError.handler(res) }
        for (id, setting, action) in entries {
            var ref: EventHotKeyRef?; let st = RegisterEventHotKey(setting.keyCode, setting.modifiers, EventHotKeyID(signature: 0x4D494341, id: id), GetApplicationEventTarget(), 0, &ref)
            guard st == noErr else { throw HotkeyError.unavailable(st) }; slots[id] = Slot(setting: setting, action: action, ref: ref)
        }
    }
    private func perform(_ id: UInt32, occurredAt: EventTime) { if eventPolicy.accepts(occurredAt: occurredAt) { slots[id]?.action() } }
}

struct HotkeyEventPolicy {
    private(set) var acceptsEventsAfter: EventTime = 0
    mutating func discard(through time: EventTime) { guard time.isFinite else { return }; acceptsEventsAfter = max(acceptsEventsAfter, time) }
    func accepts(occurredAt: EventTime) -> Bool { occurredAt.isFinite && occurredAt > acceptsEventsAfter }
}
