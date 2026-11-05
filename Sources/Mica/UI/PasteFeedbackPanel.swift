import AppKit
import SwiftUI

/// A transient surface that must never become the recipient of a paste.
@MainActor
final class PasteFeedbackPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class PasteFeedbackController {
    private(set) var panel: PasteFeedbackPanel?
    private(set) var currentID: UUID?
    private var dismissal: Task<Void, Never>?
    private var clipboardObservation: Task<Void, Never>?
    private let pasteboard: NSPasteboard
    private var lifetime: Duration = .seconds(8)

    init(pasteboard: NSPasteboard = .general) { self.pasteboard = pasteboard }

    func show(_ feedback: PasteFeedback, on screen: NSScreen?, chinese: Bool, reopen: @escaping () -> Void) {
        dismiss()
        if let version = feedback.clipboardVersion, pasteboard.changeCount != version { return }
        guard let screen = screen ?? NSScreen.main ?? NSScreen.screens.first else { return }
        let panel = PasteFeedbackPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.animationBehavior = .none
        panel.setAccessibilityLabel(feedback.title)
        let width = min(420, screen.visibleFrame.width - 32)
        let view = PasteFeedbackView(feedback: feedback, chinese: chinese, reopen: { [weak self] in
            self?.dismiss()
            reopen()
        }, dismiss: { [weak self] in self?.dismiss() }, hover: { [weak self] hovered in
            guard let self else { return }
            if hovered { self.dismissal?.cancel() }
            else { self.scheduleDismissal() }
        }).frame(width: width)
        let hosting = NSHostingView(rootView: view)
        panel.contentView = hosting
        let size = hosting.fittingSize
        let area = screen.visibleFrame
        panel.setFrame(NSRect(x: area.midX - width / 2, y: area.minY + 20,
                              width: width, height: max(112, size.height)), display: false)
        self.panel = panel
        currentID = feedback.id
        lifetime = feedback.kind == .information ? .seconds(8) : .seconds(12)
        // Ordering a non-key panel, rather than activating the app, leaves the
        // destination's insertion point ready for the user's manual Command-V.
        panel.orderFrontRegardless()
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
            .announcement: feedback.title + ". " + feedback.message,
            .priority: NSAccessibilityPriorityLevel.high.rawValue
        ])
        scheduleDismissal()
        if let version = feedback.clipboardVersion {
            clipboardObservation = Task { @MainActor [weak self] in
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
                    guard let self, self.currentID == feedback.id else { return }
                    if self.pasteboard.changeCount != version { self.dismiss(); return }
                }
            }
        }
    }

    private func scheduleDismissal() {
        dismissal?.cancel()
        let id = currentID
        let delay = lifetime
        dismissal = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: delay) } catch { return }
            guard let self, self.currentID == id else { return }
            self.dismiss()
        }
    }

    func dismiss() {
        dismissal?.cancel(); dismissal = nil
        clipboardObservation?.cancel(); clipboardObservation = nil
        panel?.orderOut(nil); panel = nil
        currentID = nil
    }
}

private struct PasteFeedbackView: View {
    let feedback: PasteFeedback
    let chinese: Bool
    let reopen: () -> Void
    let dismiss: () -> Void
    let hover: (Bool) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: feedback.kind == .information ? "doc.on.clipboard" : "exclamationmark.circle")
                .font(.system(size: 18, weight: .regular))
                .foregroundStyle(feedback.kind == .information ? MicaStyle.secondary : MicaStyle.accent)
                .frame(width: 24).padding(.top, 2).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(feedback.title).font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(MicaStyle.text)
                Text(feedback.message).font(.system(size: 12)).foregroundStyle(MicaStyle.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button(feedback.actionTitle, action: reopen).buttonStyle(.plain)
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(MicaStyle.accent)
                    .padding(.top, 4)
            }.frame(maxWidth: .infinity, alignment: .leading)
            Button(action: dismiss) {
                Image(systemName: "xmark").font(.system(size: 10, weight: .medium))
                    .foregroundStyle(MicaStyle.secondary).frame(width: 22, height: 22).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel(chinese ? "关闭提示" : "Dismiss notification")
        }
        .padding(16)
        .background(MicaStyle.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(MicaStyle.line, lineWidth: 0.7))
        .onHover(perform: hover)
    }
}

struct PasteDestinationLabel: View {
    @Bindable var model: AppModel
    private var canSend: Bool { model.canDirectPaste && model.pasteDestination != nil }
    private var title: String {
        if canSend, let name = model.pasteDestination?.name { return model.t("Paste to ", "粘贴到 ") + name }
        return model.t("Copy, then ⌘V", "复制后按 ⌘V")
    }
    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: canSend ? "arrow.up.right" : "doc.on.clipboard").font(.system(size: 10))
            Text(title).lineLimit(1).truncationMode(.middle)
        }.foregroundStyle(MicaStyle.secondary).frame(maxWidth: 220, alignment: .trailing)
            .accessibilityElement(children: .ignore).accessibilityLabel(title)
            .help(canSend ? model.t("FreePaste will restore this app and send a paste request.", "FreePaste 将切回此应用并发送粘贴请求。") : model.t("Direct paste is unavailable. The clip will be copied for manual paste.", "直接粘贴暂不可用，内容将复制到剪贴板，供你手动粘贴。"))
    }
}
