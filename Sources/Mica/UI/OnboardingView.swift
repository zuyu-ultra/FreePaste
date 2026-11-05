import SwiftUI
import MicaCore

struct OnboardingView: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 10) {
                MicaMark(size: 32)
                Text("FreePaste").font(.system(size: 18, weight: .medium))
                Spacer()
                SettingsMenuPicker(title: "Language / 语言", selection: $model.settings.language, options: [
                    ("en", "English"), ("zh-Hans", "简体中文"), ("system", model.t("System", "跟随系统"))
                ], width: 124)
            }
            .padding(.horizontal, 4)

            VStack(alignment: .leading, spacing: 0) {
                Text(model.t("Set up your clipboard", "设置剪贴板"))
                    .font(.system(size: 18, weight: .medium))
                    .padding(.horizontal, 26).padding(.vertical, 22)
                sectionDivider
                VStack(alignment: .leading, spacing: 0) {
                    permissionRow(symbol: "doc.on.clipboard", title: model.t("Clipboard history", "剪贴板记录"),
                                  text: model.t("Allow background access to save new copies. You can pause recording or exclude apps in Settings.", "允许后台读取以保存新复制的内容。可在设置中暂停记录，或排除指定应用。")) {
                        Button(model.t("Check Access", "检查权限")) { model.requestReadAccess() }
                    }
                    sectionDivider
                    permissionRow(symbol: "cursorarrow.click", title: model.t("Direct paste", "直接粘贴"),
                                  text: model.t("Accessibility access lets FreePaste paste into your active app. You can also copy here and press ⌘V manually.", "辅助功能权限用于向当前应用粘贴。也可在这里复制，再手动按 ⌘V。")) {
                        if model.canDirectPaste {
                            Label(model.t("Enabled", "已启用"), systemImage: "checkmark")
                                .font(.system(size: 11.5)).foregroundStyle(MicaStyle.secondary)
                        } else {
                            Button(model.t("Enable…", "启用…")) { model.requestPastePermission() }
                        }
                    }
                    if !model.captureStatus.isEmpty {
                        Text(model.captureStatus).font(.system(size: 11.5)).foregroundStyle(MicaStyle.secondary)
                            .fixedSize(horizontal: false, vertical: true).padding(.bottom, 14)
                    }
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "lock").font(.system(size: 11)).padding(.top, 1)
                        Text(model.t("Your history is stored on this Mac. No account required.", "历史记录保存在这台 Mac，无需账号。"))
                            .font(.system(size: 11.5)).fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundStyle(MicaStyle.secondary)
                    .padding(13).frame(maxWidth: .infinity, alignment: .leading)
                    .background(MicaStyle.raised, in: RoundedRectangle(cornerRadius: 10))
                }
                .padding(.horizontal, 26)
                Spacer(minLength: 20)
                sectionDivider
                HStack(spacing: 8) {
                    Text("⌘⇧V").font(.system(size: 11.5, design: .monospaced))
                        .padding(.horizontal, 7).padding(.vertical, 5)
                        .background(MicaStyle.raised, in: RoundedRectangle(cornerRadius: 5))
                    Text(model.t("Open clipboard", "呼出剪贴板"))
                        .font(.system(size: 11.5)).foregroundStyle(MicaStyle.secondary)
                    Spacer()
                    Button(model.t("Start Using FreePaste", "开始使用 FreePaste")) { model.completeOnboarding() }
                        .buttonStyle(AccentCapsuleButtonStyle()).keyboardShortcut(.defaultAction)
                }
                .padding(.horizontal, 26).padding(.vertical, 18)
            }
            .background(MicaStyle.card, in: RoundedRectangle(cornerRadius: 20))
            .clipShape(RoundedRectangle(cornerRadius: 20))
            .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(MicaStyle.line, lineWidth: 1))
        }
        .padding(24).frame(width: 650, height: 580)
        .background(MicaStyle.canvas).tint(MicaStyle.accent)
        .foregroundStyle(MicaStyle.text)
        .font(.system(size: 13)).controlSize(.small)
        .micaErrorAlert(model)
    }

    private var sectionDivider: some View {
        Rectangle().fill(MicaStyle.line).frame(height: 1).accessibilityHidden(true)
    }

    private func permissionRow<Content: View>(symbol: String, title: String, text: String, @ViewBuilder action: () -> Content) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).font(.system(size: 16)).foregroundStyle(MicaStyle.secondary)
                .frame(width: 20).padding(.top, 2)
            VStack(alignment: .leading, spacing: 7) {
                Text(title).font(.system(size: 13, weight: .medium))
                Text(text).font(.system(size: 11.5)).foregroundStyle(MicaStyle.secondary)
                    .fixedSize(horizontal: false, vertical: true).lineSpacing(2)
            }
            Spacer(minLength: 4)
            action().buttonStyle(SettingsCapsuleButtonStyle()).fixedSize().padding(.top, 1)
        }
        .padding(.vertical, 23)
    }
}
