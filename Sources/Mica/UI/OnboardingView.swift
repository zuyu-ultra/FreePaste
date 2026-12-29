import SwiftUI
import MicaCore

struct OnboardingView: View {
    @Bindable var model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 10) {
                MicaMark(size: 32); Text("FreePaste").font(.system(size: 18, weight: .medium)); Spacer()
                SettingsMenuPicker(title: "Language / 语言", selection: $model.settings.language, options: [("en", "English"), ("zh-Hans", "简体中文"), ("system", model.t("System", "跟随系统"))], width: 124)
            }.padding(.horizontal, 4)
            VStack(alignment: .leading, spacing: 0) {
                Text(model.t("Set up your clipboard", "设置剪贴板")).font(.system(size: 18, weight: .medium)).padding(.horizontal, 26).padding(.vertical, 22)
                Hairline()
                VStack(alignment: .leading, spacing: 0) {
                    permRow("doc.on.clipboard", model.t("Clipboard history", "剪贴板记录"), model.t("Allow background access to save new copies. You can pause recording or exclude apps in Settings.", "允许后台读取以保存新复制的内容。可在设置中暂停记录，或排除指定应用。")) { Button(model.t("Check Access", "检查权限")) { model.requestReadAccess() } }
                    Hairline()
                    #if APP_STORE
                    permRow("doc.on.clipboard.fill", model.t("Quick copy & paste", "快速复制与粘贴"), model.t("Press ⌘⇧V anytime to open your clipboard drawer, pick a clip with Return or double-click, then press ⌘V to paste.", "随时按 ⌘⇧V 呼出剪贴板抽屉，回车或双击即可放回剪贴板，在目标应用按 ⌘V 完成粘贴。")) {
                        Label(model.t("Ready", "已就绪"), systemImage: "checkmark").font(.system(size: 11.5)).foregroundStyle(MicaStyle.accentInk)
                    }
                    #else
                    permRow("cursorarrow.click", model.t("Direct paste", "直接粘贴"), model.t("Accessibility access lets FreePaste paste into your active app. You can also copy here and press ⌘V manually.", "辅助功能权限用于向当前应用粘贴。也可在这里复制，再手动按 ⌘V。")) {
                        if model.canDirectPaste { Label(model.t("Enabled", "已启用"), systemImage: "checkmark").font(.system(size: 11.5)).foregroundStyle(MicaStyle.accentInk) }
                        else { Button(model.t("Enable…", "启用…")) { model.requestPastePermission() } }
                    }
                    #endif
                    if !model.captureStatus.isEmpty { Text(model.captureStatus).font(.system(size: 11.5)).foregroundStyle(MicaStyle.secondary).fixedSize(horizontal: false, vertical: true).padding(.bottom, 14) }
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "lock").font(.system(size: 11)).foregroundStyle(MicaStyle.accentInk).padding(.top, 1)
                        Text(model.t("Your history is stored on this Mac. No account required.", "历史记录保存在这台 Mac，无需账号。")).font(.system(size: 11.5)).fixedSize(horizontal: false, vertical: true)
                    }.foregroundStyle(MicaStyle.secondary).padding(13).frame(maxWidth: .infinity, alignment: .leading).background(MicaStyle.accentTint, in: RoundedRectangle(cornerRadius: 10))
                }.padding(.horizontal, 26)
                Spacer(minLength: 20); Hairline()
                HStack(spacing: 8) {
                    KeyBadge(label: "⌘⇧V"); Text(model.t("Open clipboard", "呼出剪贴板")).font(.system(size: 11.5)).foregroundStyle(MicaStyle.secondary); Spacer()
                    Button(model.t("Start Using FreePaste", "开始使用 FreePaste")) { model.completeOnboarding() }.buttonStyle(AccentCapsuleButtonStyle()).keyboardShortcut(.defaultAction)
                }.padding(.horizontal, 26).padding(.vertical, 18)
            }.surfaceCard(20)
        }.padding(24).frame(width: 650, height: 580).background(MicaStyle.canvas).tint(MicaStyle.accent).foregroundStyle(MicaStyle.text).font(.system(size: 13)).controlSize(.small).micaErrorAlert(model)
    }
    private func permRow<C: View>(_ sym: String, _ title: String, _ text: String, @ViewBuilder action: () -> C) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: sym).font(.system(size: 16)).foregroundStyle(MicaStyle.accentInk).frame(width: 20).padding(.top, 2)
            VStack(alignment: .leading, spacing: 6) { Text(title).font(.system(size: 13, weight: .medium)); Text(text).font(.system(size: 11.5)).foregroundStyle(MicaStyle.secondary).fixedSize(horizontal: false, vertical: true).lineSpacing(2) }
            Spacer(minLength: 4); action().buttonStyle(SettingsCapsuleButtonStyle()).fixedSize().padding(.top, 1)
        }.padding(.vertical, 22)
    }
}
