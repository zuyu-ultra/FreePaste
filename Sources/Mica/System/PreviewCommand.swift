import AppKit
import MicaCore

/// Preview actions belong to the displayed clip, independently of the library's
/// selection. The view owns its current image index and receives only its model's
/// notifications; the window coordinator owns keyboard focus routing.
enum PreviewCommand: Equatable, Sendable {
    case copy(plain: Bool)
    case paste(plain: Bool)

    static let notificationName = Notification.Name("MicaPreviewCommand")

    @MainActor static func matching(_ event: NSEvent) -> PreviewCommand? {
        guard event.type == .keyDown,
              event.modifierFlags.intersection([.option, .control]).isEmpty else { return nil }
        let plain = event.modifierFlags.contains(.shift)
        if event.modifierFlags.contains(.command) {
            return event.charactersIgnoringModifiers?.lowercased() == "c" ? .copy(plain: plain) : nil
        }
        return [36, 76].contains(event.keyCode) ? .paste(plain: plain) : nil
    }

    @MainActor func post(to model: AppModel) {
        NotificationCenter.default.post(name: Self.notificationName, object: model, userInfo: ["command": self])
    }

    @MainActor static func received(_ notification: Notification, for model: AppModel) -> PreviewCommand? {
        guard notification.name == notificationName,
              notification.object as? AppModel === model else { return nil }
        return notification.userInfo?["command"] as? PreviewCommand
    }

    @MainActor func perform(in model: AppModel, item: ClipItem, imageIndex: Int) async -> PasteOutcome {
        switch self {
        case .copy(let plain):
            if item.kind == .image, !plain { return await model.copyImage(id: item.id, imageIndex: imageIndex) }
            return await model.copyItem(id: item.id, plain: plain)
        case .paste(let plain):
            return await model.pasteItem(id: item.id, imageIndex: item.kind == .image ? imageIndex : nil, plain: plain)
        }
    }
}
