import AppKit
import SwiftUI

@MainActor final class PasteFeedbackPanel: NSPanel { override var canBecomeKey: Bool { false }; override var canBecomeMain: Bool { false } }

@MainActor final class PasteFeedbackController {
    private(set) var panel: PasteFeedbackPanel?, currentID: UUID?
    let defaultLifetime: Duration
    private var dismissal: Task<Void, Never>?, clipboardObs: Task<Void, Never>?
    private let pasteboard: NSPasteboard
    init(pasteboard: NSPasteboard = .general, lifetime: Duration = .seconds(3)) { self.pasteboard = pasteboard; self.defaultLifetime = lifetime }

    func show(_ fb: PasteFeedback, on screen: NSScreen?, chinese: Bool, reopen: @escaping () -> Void) {
        dismiss(); if let v = fb.clipboardVersion, pasteboard.changeCount != v { return }
        guard let screen = screen ?? NSScreen.main ?? NSScreen.screens.first else { return }
        let p = PasteFeedbackPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isReleasedWhenClosed = false; p.isFloatingPanel = true; p.level = .floating; p.hidesOnDeactivate = false; p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = true; p.animationBehavior = .none; p.setAccessibilityLabel(fb.title)
        let w = min(420, screen.visibleFrame.width - 32), area = screen.visibleFrame
        let host = NSHostingView(rootView: PasteFeedbackView(feedback: fb, chinese: chinese, reopen: { [weak self] in self?.dismiss(); reopen() }, dismiss: { [weak self] in self?.dismiss() }).frame(width: w))
        p.contentView = host; p.setFrame(NSRect(x: area.midX - w / 2, y: area.minY + 20, width: w, height: max(112, host.fittingSize.height)), display: false)
        panel = p; currentID = fb.id; p.orderFrontRegardless()
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [.announcement: fb.title + ". " + fb.message, .priority: NSAccessibilityPriorityLevel.high.rawValue])
        scheduleDismissal()
        if let v = fb.clipboardVersion {
            clipboardObs = Task { @MainActor [weak self] in
                while !Task.isCancelled { do { try await Task.sleep(for: .milliseconds(200)) } catch { return }; guard let self, self.currentID == fb.id else { return }; if self.pasteboard.changeCount != v { self.dismiss(); return } }
            }
        }
    }
    private func scheduleDismissal() { dismissal?.cancel(); let id = currentID, d = defaultLifetime; dismissal = Task { @MainActor [weak self] in do { try await Task.sleep(for: d) } catch { return }; if let self, self.currentID == id { self.dismiss() } } }
    func dismiss() { dismissal?.cancel(); dismissal = nil; clipboardObs?.cancel(); clipboardObs = nil; panel?.orderOut(nil); panel = nil; currentID = nil }
}

private struct PasteFeedbackView: View {
    let feedback: PasteFeedback, chinese: Bool, reopen: () -> Void, dismiss: () -> Void
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: feedback.kind == .information ? "doc.on.clipboard" : "exclamationmark.circle").font(.system(size: 18)).foregroundStyle(MicaStyle.accentInk).frame(width: 24).padding(.top, 2).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(feedback.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(MicaStyle.text)
                Text(feedback.message).font(.system(size: 12)).foregroundStyle(MicaStyle.secondary).fixedSize(horizontal: false, vertical: true)
                Button(feedback.actionTitle, action: reopen).buttonStyle(.plain).font(.system(size: 12, weight: .medium)).foregroundStyle(MicaStyle.accentInk).padding(.top, 4)
            }.frame(maxWidth: .infinity, alignment: .leading)
            Button(action: dismiss) { Image(systemName: "xmark").font(.system(size: 10, weight: .medium)).foregroundStyle(MicaStyle.secondary).frame(width: 22, height: 22).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel(chinese ? "关闭提示" : "Dismiss notification")
        }.padding(16).surfaceCard(16, stroke: MicaStyle.line, width: 0.9)
    }
}

struct PasteDestinationLabel: View {
    @Bindable var model: AppModel
    private var canSend: Bool { model.canDirectPaste && model.pasteDestination != nil }
    private var title: String { (canSend ? model.pasteDestination.map { model.t("Paste to ", "粘贴到 ") + $0.name } : nil) ?? model.t("Copy, then ⌘V", "复制后按 ⌘V") }
    var body: some View {
        HStack(spacing: 5) { Image(systemName: canSend ? "arrow.up.right" : "doc.on.clipboard").font(.system(size: 10)); Text(title).lineLimit(1).truncationMode(.middle) }
            .foregroundStyle(canSend ? MicaStyle.accentInk : MicaStyle.secondary).frame(maxWidth: 220, alignment: .trailing).accessibilityElement(children: .ignore).accessibilityLabel(title)
            #if APP_STORE
            .help(model.t("Select a clip to copy it to the clipboard, then press ⌘V in your target app.", "选择内容即可放回剪贴板，在目标应用中按 ⌘V 完成粘贴。"))
            #else
            .help(canSend ? model.t("FreePaste will restore this app and send a paste request.", "FreePaste 将切回此应用并发送粘贴请求。") : model.t("Direct paste is unavailable. The clip will be copied for manual paste.", "直接粘贴暂不可用，内容将复制到剪贴板，供你手动粘贴。"))
            #endif
    }
}
