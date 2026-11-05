import AppKit
import MicaCore

/// Public-facing destination metadata only. Clipboard content never enters UI
/// feedback, notification identifiers, or logs.
struct PasteDestination: Equatable, Sendable {
    let name: String
    let bundleID: String?
    let processIdentifier: pid_t
}

/// Tracks a particular write, rather than assuming every unsuccessful paste
/// left useful content on the clipboard. Another copy may already supersede it.
struct PasteDelivery: Equatable, Sendable {
    enum Issue: Equatable, Sendable {
        case cancelled, noContent, writeFailed, unreadableClipboard, noText
        case clipboardChanged, permission, noTarget, targetClosed, activation
        case focusChanged, eventFailed, preparation
    }
    let outcome: PasteOutcome
    var writtenVersion: Int?
    var issue: Issue?
}

struct PasteFeedback: Identifiable, Equatable, Sendable {
    enum Kind: Equatable, Sendable { case information, warning }
    let id = UUID()
    let kind: Kind
    let title: String
    let message: String
    let actionTitle: String
    let destinationName: String?
    var clipboardVersion: Int? = nil

    /// `sent` means that a request was dispatched; arbitrary applications do
    /// not acknowledge acceptance, so no success claim is generated.
    static func make(delivery: PasteDelivery, clipboardIsCurrent: Bool,
                     destination: PasteDestination?, isQueue: Bool = false,
                     chinese: Bool) -> PasteFeedback? {
        if delivery.outcome == .sent { return nil }
        func t(_ en: String, _ zh: String) -> String { chinese ? zh : en }
        let copied = delivery.writtenVersion != nil && clipboardIsCurrent
        let title: String
        var message: String
        let kind: Kind
        if copied {
            let fallback = delivery.outcome == .copiedOnly
            kind = fallback ? .information : .warning
            title = fallback ? t("Copied — press ⌘V", "已复制，请按 ⌘V") : t("Copied, ready for manual paste", "已复制，等待手动粘贴")
            switch delivery.issue {
            case .targetClosed: message = t("The destination app closed. Open your app and press ⌘V.", "目标应用已退出，打开需要的应用后按 ⌘V。")
            case .activation, .focusChanged: message = t("The destination did not keep focus. Switch to your app and press ⌘V.", "目标应用未获得焦点，切换到需要的应用后按 ⌘V。")
            case .permission: message = t("Direct paste is unavailable. Paste in your app with ⌘V.", "直接粘贴暂不可用，请在目标应用按 ⌘V。")
            default:
                if let name = destination?.name { message = t("Switch to \(name) and press ⌘V.", "切换到\(name)，按 ⌘V 完成粘贴。") }
                else { message = t("Switch to your destination app and press ⌘V.", "切换到需要粘贴的应用，再按 ⌘V。") }
            }
        } else {
            kind = .warning
            title = t("Couldn’t paste", "未能粘贴")
            switch delivery.issue {
            case .clipboardChanged:
                message = t("The clipboard changed. Choose your clip again.", "剪贴板内容已更新，请重新选择需要的内容。")
            case .noText:
                message = t("This clipboard content has no plain text. Choose a text clip to continue.", "当前剪贴板中没有纯文本，请选择文字内容后重试。")
            case .unreadableClipboard:
                message = t("The clipboard could not be read. Copy the content again, then retry.", "暂时无法读取剪贴板，请重新复制内容后再试。")
            case .noContent, .writeFailed:
                message = t("The content could not be copied. Open the clipboard and try again.", "内容未能写入剪贴板，请打开剪贴板后重试。")
            case .preparation:
                if case .failed(let detail) = delivery.outcome {
                    // Older repository errors can contain both translations.
                    // Show only the selected language, never a bilingual slash.
                    let parts = detail.components(separatedBy: " / ")
                    message = parts.count == 2 ? parts[chinese ? 1 : 0] : detail
                } else { message = t("This clip could not be prepared. Choose it again.", "暂时无法准备这条内容，请重新选择。") }
            case .cancelled:
                message = t("Paste was interrupted. Choose your clip again.", "粘贴已中断，请重新选择需要的内容。")
            default:
                message = t("The clipboard has changed. Choose your clip again before pasting.", "剪贴板内容已变化，请重新选择后粘贴。")
            }
        }
        if isQueue {
            message += t(" The queue has not advanced.", " 队列仍保留在当前项。")
        }
        return PasteFeedback(kind: kind, title: title, message: message,
                             actionTitle: t("Open clipboard", "打开剪贴板"), destinationName: destination?.name,
                             clipboardVersion: copied ? delivery.writtenVersion : nil)
    }
}
