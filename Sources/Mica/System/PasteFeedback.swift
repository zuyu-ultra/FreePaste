import AppKit
import MicaCore

struct PasteDestination: Equatable, Sendable { let name: String; let bundleID: String?; let processIdentifier: pid_t }

struct PasteDelivery: Equatable, Sendable {
    enum Issue: Equatable, Sendable { case cancelled, noContent, writeFailed, unreadableClipboard, noText, clipboardChanged, permission, noTarget, targetClosed, activation, focusChanged, eventFailed, preparation }
    let outcome: PasteOutcome; var writtenVersion: Int?; var issue: Issue?
}

struct PasteFeedback: Identifiable, Equatable, Sendable {
    enum Kind: Equatable, Sendable { case information, warning }
    let id = UUID(); let kind: Kind; let title, message, actionTitle: String; let destinationName: String?; var clipboardVersion: Int? = nil

    static func make(delivery: PasteDelivery, clipboardIsCurrent: Bool, destination: PasteDestination?, isQueue: Bool = false, chinese: Bool) -> PasteFeedback? {
        if delivery.outcome == .sent { return nil }
        func t(_ en: String, _ zh: String) -> String { chinese ? zh : en }
        let copied = delivery.writtenVersion != nil && clipboardIsCurrent, kind: Kind = (copied && delivery.outcome == .copiedOnly) ? .information : .warning
        let title = copied ? (delivery.outcome == .copiedOnly ? t("Copied — press ⌘V", "已复制，请按 ⌘V") : t("Copied, ready for manual paste", "已复制，等待手动粘贴")) : t("Couldn’t paste", "未能粘贴")
        var message: String
        if copied {
            message = switch delivery.issue {
            case .targetClosed: t("The destination app closed. Open your app and press ⌘V.", "目标应用已退出，打开需要的应用后按 ⌘V。")
            case .activation, .focusChanged: t("The destination did not keep focus. Switch to your app and press ⌘V.", "目标应用未获得焦点，切换到需要的应用后按 ⌘V。")
            #if APP_STORE
            case .permission: destination.map { t("Switch to \($0.name) and press ⌘V.", "切换到\($0.name)，按 ⌘V 完成粘贴。") } ?? t("Press ⌘V in your app to paste.", "在目标应用中按 ⌘V 即可完成粘贴。")
            #else
            case .permission: t("Direct paste is unavailable. Paste in your app with ⌘V.", "直接粘贴暂不可用，请在目标应用按 ⌘V。")
            #endif
            default: destination.map { t("Switch to \($0.name) and press ⌘V.", "切换到\($0.name)，按 ⌘V 完成粘贴。") } ?? t("Switch to your destination app and press ⌘V.", "切换到需要粘贴的应用，再按 ⌘V。")
            }
        } else {
            message = switch delivery.issue {
            case .clipboardChanged: t("The clipboard changed. Choose your clip again.", "剪贴板内容已更新，请重新选择需要的内容。")
            case .noText: t("This clipboard content has no plain text. Choose a text clip to continue.", "当前剪贴板中没有纯文本，请选择文字内容后重试。")
            case .unreadableClipboard: t("The clipboard could not be read. Copy the content again, then retry.", "暂时无法读取剪贴板，请重新复制内容后再试。")
            case .noContent, .writeFailed: t("The content could not be copied. Open the clipboard and try again.", "内容未能写入剪贴板，请打开剪贴板后重试。")
            case .cancelled: t("Paste was interrupted. Choose your clip again.", "粘贴已中断，请重新选择需要的内容。")
            case .preparation: { if case .failed(let d) = delivery.outcome { let p = d.components(separatedBy: " / "); return p.count == 2 ? p[chinese ? 1 : 0] : d }; return t("This clip could not be prepared. Choose it again.", "暂时无法准备这条内容，请重新选择。") }()
            default: t("The clipboard has changed. Choose your clip again before pasting.", "剪贴板内容已变化，请重新选择后粘贴。")
            }
        }
        if isQueue { message += t(" The queue has not advanced.", " 队列仍保留在当前项。") }
        return PasteFeedback(kind: kind, title: title, message: message, actionTitle: t("Open clipboard", "打开剪贴板"), destinationName: destination?.name, clipboardVersion: copied ? delivery.writtenVersion : nil)
    }
}
