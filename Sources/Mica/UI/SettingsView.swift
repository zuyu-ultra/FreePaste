import SwiftUI
import AppKit
import MicaCore

private enum SettingsTab: String, CaseIterable, Identifiable {
    case general, appearance, shortcuts, privacy, storage
    var id: String { rawValue }
    var symbol: String {
        switch self { case .general: "slider.horizontal.3"; case .appearance: "circle.lefthalf.filled"; case .shortcuts: "command"; case .privacy: "hand.raised"; case .storage: "externaldrive" }
    }
    @MainActor func title(_ model: AppModel) -> String {
        switch self { case .general: model.t("General", "通用"); case .appearance: model.t("Appearance", "外观"); case .shortcuts: model.t("Shortcuts", "快捷键"); case .privacy: model.t("Privacy", "隐私"); case .storage: model.t("Storage", "存储") }
    }
}

struct SettingsView: View {
    @Bindable var model: AppModel
    @Environment(\.colorScheme) private var colorScheme
    @State private var tab = SettingsTab.general
    @State private var showStorageDetails = false

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            VStack(alignment: .leading, spacing: 0) {
                Text(tab.title(model))
                    .font(.system(size: 18, weight: .medium))
                    .padding(.horizontal, 26).padding(.vertical, 21)
                sectionDivider
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        switch tab {
                        case .general: general
                        case .appearance: appearance
                        case .shortcuts: shortcuts
                        case .privacy: privacy
                        case .storage: storage
                        }
                    }
                    .buttonStyle(SettingsCapsuleButtonStyle())
                    .padding(26)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                if model.errorMessage != nil || model.statusMessage != nil || model.isBusy {
                    sectionDivider
                    HStack(spacing: 8) {
                        if model.isBusy { ProgressView().controlSize(.mini) }
                        if let message = model.errorMessage ?? model.statusMessage {
                            Text(message)
                                .foregroundStyle(model.errorMessage == nil ? MicaStyle.secondary : Color.red)
                                .lineLimit(2).help(message)
                        }
                        Spacer(minLength: 0)
                    }
                    .font(.system(size: 11.5))
                    .padding(.horizontal, 26).padding(.vertical, 12)
                }
            }
            .background(MicaStyle.card, in: RoundedRectangle(cornerRadius: 20))
            .clipShape(RoundedRectangle(cornerRadius: 20))
            .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(MicaStyle.line, lineWidth: 1))
            .padding(.vertical, 14).padding(.trailing, 14)
        }
        .frame(minWidth: 760, idealWidth: 820, minHeight: 540, idealHeight: 620)
        .background(MicaStyle.canvas).tint(MicaStyle.accent)
        .foregroundStyle(MicaStyle.text)
        .font(.system(size: 13)).controlSize(.small)
        .onChange(of: model.settings) { _, _ in model.saveSettings() }
        .micaErrorAlert(model)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(model.t("Settings", "设置"))
                .font(.system(size: 18, weight: .medium))
                .padding(.horizontal, 12).padding(.top, 22).padding(.bottom, 29)
            sidebarHeading(model.t("APPLICATION", "应用"))
            VStack(spacing: 3) {
                sidebarItem(.general)
                sidebarItem(.appearance)
                sidebarItem(.shortcuts)
            }
            sidebarHeading(model.t("DATA & PRIVACY", "数据与隐私"))
                .padding(.top, 25)
            VStack(spacing: 3) {
                sidebarItem(.privacy)
                sidebarItem(.storage)
            }
            Spacer(minLength: 24)
            HStack(spacing: 9) {
                MicaMark(size: 24)
                VStack(alignment: .leading, spacing: 3) {
                    Text("FreePaste").font(.system(size: 11.5, weight: .medium)).foregroundStyle(MicaStyle.secondary)
                Text(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.2.8")
                        .font(.system(size: 10.5)).foregroundStyle(MicaStyle.muted)
                }
            }
            .padding(.horizontal, 12).padding(.bottom, 23)
        }
        .padding(.horizontal, 12)
        .frame(width: 180)
    }

    private func sidebarHeading(_ title: String) -> some View {
        Text(title).font(.system(size: 9.5, weight: .medium)).tracking(0.8)
            .foregroundStyle(MicaStyle.muted)
            .padding(.horizontal, 12).padding(.bottom, 9)
    }

    private func sidebarItem(_ item: SettingsTab) -> some View {
        Button { tab = item } label: {
            HStack(spacing: 10) {
                Image(systemName: item.symbol).font(.system(size: 14)).frame(width: 17)
                Text(item.title(model)).font(.system(size: 13, weight: tab == item ? .medium : .regular))
                Spacer(minLength: 0)
                if tab == item {
                    Capsule().fill(MicaStyle.text.opacity(0.8)).frame(width: 2, height: 15)
                }
            }
            .foregroundStyle(tab == item ? MicaStyle.text : MicaStyle.secondary)
            .padding(.leading, 12).padding(.trailing, 9).frame(height: 38)
            .background(tab == item ? MicaStyle.raised : .clear, in: RoundedRectangle(cornerRadius: 10))
            .contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(tab == item ? .isSelected : [])
    }

    private var sectionDivider: some View {
        Rectangle().fill(MicaStyle.line).frame(height: 1).accessibilityHidden(true)
    }

    private var general: some View {
        VStack(alignment: .leading, spacing: 27) {
            settingsGroup(model.t("App preferences", "应用偏好")) {
                settingRow(model.t("Launch at login", "登录时启动"), description: model.t("Keep FreePaste in the menu bar after signing in.", "登录 Mac 后在菜单栏运行。")) {
                    Toggle(model.t("Launch at login", "登录时启动"), isOn: Binding(get: { model.settings.launchAtLogin }, set: { model.setLoginItem($0) })).toggleStyle(.switch).labelsHidden()
                }
                sectionDivider
                settingRow(model.t("Language", "语言")) {
                    SettingsMenuPicker(title: model.t("Language", "语言"), selection: $model.settings.language, options: [
                        ("system", model.t("System", "跟随系统")), ("en", "English"), ("zh-Hans", "简体中文")
                    ])
                }
            }
            settingsGroup(model.t("Recording", "记录")) {
                settingRow(model.t("Clipboard history", "剪贴板记录"), description: model.settings.isPaused ? model.t("Recording is paused.", "当前已暂停记录。") : model.t("Save new copies automatically.", "自动保存新复制的内容。")) {
                    Button(model.settings.isPaused ? model.t("Resume", "恢复") : model.t("Pause", "暂停")) { if model.settings.isPaused { model.resume() } else { model.pause(minutes: nil) } }
                }
                if let until = model.settings.pausedUntil {
                    helpText(model.t("Resumes at ", "恢复时间：") + until.formatted(date: .omitted, time: .shortened))
                }
            }
            settingsGroup(model.t("Copy & paste", "复制与粘贴")) {
                settingRow(model.t("Batch separator", "批量文本分隔符")) {
                    SettingsMenuPicker(title: model.t("Batch separator", "批量文本分隔符"), selection: Binding(get: { model.settings.batchSeparator == "\n" ? "newline" : model.settings.batchSeparator == " " ? "space" : "custom" }, set: { value in model.settings.batchSeparator = value == "newline" ? "\n" : value == "space" ? " " : " · " }), options: [
                        ("newline", model.t("New line", "换行")), ("space", model.t("Space", "空格")), ("custom", model.t("Custom", "自定义"))
                    ])
                }
                if model.settings.batchSeparator != "\n" && model.settings.batchSeparator != " " {
                    TextField(model.t("Separator", "分隔符"), text: $model.settings.batchSeparator).textFieldStyle(.roundedBorder)
                }
                helpText(model.t("Inserted between text clips when you copy or paste them together.", "合并复制或粘贴多条文本时，在内容之间插入。"))
            }
        }
    }

    private var appearance: some View {
        VStack(alignment: .leading, spacing: 27) {
            settingsGroup(model.t("Theme", "主题")) {
                settingRow(model.t("Color scheme", "主题")) {
                    HStack(spacing: 2) {
                        themeOption(model.t("Light", "浅色"), value: "light")
                        themeOption(model.t("Dark", "深色"), value: "dark")
                        themeOption(model.t("System", "跟随系统"), value: "system")
                    }
                    .padding(3).frame(width: 245)
                    .background(MicaStyle.canvas, in: Capsule())
                    .overlay { Capsule().strokeBorder(MicaStyle.line, lineWidth: 1) }
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel(model.t("Color scheme", "主题"))
                }
            }
            settingsGroup(model.t("Clipboard drawer", "剪贴板抽屉")) {
                settingRow(model.t("Compact cards", "紧凑卡片"), description: model.t("Show more clips in the drawer.", "在抽屉中显示更多内容。")) {
                    Toggle(model.t("Compact cards", "紧凑卡片"), isOn: $model.settings.compactCards).toggleStyle(.switch).labelsHidden()
                }
                sectionDivider
                HStack {
                    Text(model.t("Drawer height", "抽屉高度")).font(.system(size: 13))
                    Spacer()
                    Text("\(Int(model.settings.drawerHeight)) pt").monospacedDigit().foregroundStyle(MicaStyle.secondary)
                }
                Slider(value: $model.settings.drawerHeight, in: 260...640, step: 10)
                    .tint(MicaStyle.secondary)
                    .accessibilityLabel(model.t("Drawer height", "抽屉高度"))
                helpText(model.t("You can also drag the top edge of the drawer.", "也可拖动抽屉顶部边缘调整。"))
            }
        }
    }

    private func themeOption(_ title: String, value: String) -> some View {
        let selected = model.settings.appearance == value
        return Button { model.settings.appearance = value } label: {
            Text(title).font(.system(size: 12, weight: selected ? .medium : .regular))
                .foregroundStyle(selected ? MicaStyle.text : MicaStyle.secondary)
                .frame(maxWidth: .infinity).frame(height: 27)
                .background(selected ? (colorScheme == .dark ? MicaStyle.raised : MicaStyle.card) : .clear, in: Capsule())
                .overlay { if selected { Capsule().strokeBorder(MicaStyle.line, lineWidth: 1) } }
                .contentShape(Capsule())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var shortcuts: some View {
        VStack(alignment: .leading, spacing: 27) {
            settingsGroup(model.t("Global shortcuts", "全局快捷键")) {
                ShortcutEditor(title: model.t("Show clipboard", "呼出剪贴板"), shortcut: $model.settings.drawerShortcut, model: model)
                sectionDivider
                ShortcutEditor(title: model.t("Paste clipboard as plain text", "粘贴当前剪贴板为纯文本"), shortcut: $model.settings.plainTextShortcut, model: model)
                sectionDivider
                ShortcutEditor(title: model.t("Paste next in queue", "粘贴队列下一项"), shortcut: $model.settings.nextShortcut, model: model)
            }
            helpText(model.t("⌘V keeps the original formatting. The plain-text shortcut removes formatting for that paste. Click any shortcut to change it.", "⌘V 保留原格式；纯文本快捷键去掉本次粘贴的格式。点击快捷键即可修改，冲突时会提示。"))
            settingsGroup(model.t("Inside the drawer", "抽屉内操作")) {
                shortcutRow(model.t("Choose a clip", "选择内容"), "←  →")
                shortcutRow(model.t("Paste selection", "粘贴所选内容"), "↵")
                shortcutRow(model.t("Paste as plain text", "粘贴为纯文本"), "⇧ ↵")
                shortcutRow(model.t("Quick paste", "快速粘贴"), "⌘ 1–9")
                shortcutRow(model.t("Preview selection", "预览所选内容"), "Space")
                shortcutRow(model.t("Close drawer", "关闭抽屉"), "esc")
            }
            Button(model.t("Restore Defaults", "恢复默认快捷键")) { model.settings.drawerShortcut = .drawer; model.settings.nextShortcut = .next; model.settings.plainTextShortcut = .plainText }
        }
    }

    private func shortcutRow(_ label: String, _ keys: String) -> some View {
        HStack { Text(label); Spacer(); Text(keys).font(.system(size: 12, design: .monospaced)).foregroundStyle(MicaStyle.secondary) }
    }

    private var privacy: some View {
        VStack(alignment: .leading, spacing: 27) {
            settingsGroup(model.t("Permissions", "权限")) {
                settingRow(model.t("Clipboard access", "剪贴板读取"), description: model.captureStatus.isEmpty ? model.t("Read copied content for your history.", "读取复制的内容并保存到历史记录。") : model.captureStatus) {
                    Button(model.t("Check Access", "检查权限")) { model.requestReadAccess() }
                }
                sectionDivider
                settingRow(model.t("Direct paste", "直接粘贴"), description: model.canDirectPaste ? model.t("Accessibility access is enabled.", "辅助功能权限已启用。") : model.t("Allow Accessibility access to paste into other apps.", "开启辅助功能权限后，可直接粘贴到其他应用。")) {
                    if model.canDirectPaste { Label(model.t("Enabled", "已启用"), systemImage: "checkmark").font(.system(size: 11.5)).foregroundStyle(MicaStyle.secondary) }
                    else { Button(model.t("Enable…", "启用…")) { model.requestPastePermission() } }
                }
            }
            settingsGroup(model.t("Content filtering", "内容过滤")) {
                settingRow(model.t("Ignore confidential content", "忽略机密内容"), description: model.t("Skip copies marked as sensitive by the source app.", "跳过来源应用标记为敏感的数据。")) {
                    Toggle(model.t("Ignore confidential content", "忽略机密内容"), isOn: $model.settings.ignoreConfidential).toggleStyle(.switch).labelsHidden()
                }
                sectionDivider
                settingRow(model.t("Ignore transient content", "忽略临时内容"), description: model.t("Skip copies marked for temporary use.", "跳过标记为临时使用的数据。")) {
                    Toggle(model.t("Ignore transient content", "忽略临时内容"), isOn: $model.settings.ignoreTransient).toggleStyle(.switch).labelsHidden()
                }
            }
            settingsGroup(model.t("Excluded apps", "排除应用")) {
                HStack {
                    helpText(model.t("Copies from these apps are not saved.", "不保存这些应用中复制的内容。"))
                    Spacer()
                    Button { model.chooseExcludedApp() } label: { Image(systemName: "plus") }
                        .help(model.t("Add app", "添加应用")).accessibilityLabel(model.t("Add app", "添加应用"))
                }
                if model.settings.ignoredBundleIDs.isEmpty { helpText(model.t("No apps excluded.", "尚未添加排除应用。")) }
                ForEach(model.settings.ignoredBundleIDs, id: \.self) { id in
                    HStack(spacing: 8) {
                        Image(systemName: "app").foregroundStyle(MicaStyle.secondary)
                        Text(appName(id)).lineLimit(1).help(id)
                        Spacer()
                        Button { model.removeExcludedApp(id) } label: { Image(systemName: "minus.circle").foregroundStyle(MicaStyle.secondary) }
                            .buttonStyle(.plain).accessibilityLabel(model.t("Remove exclusion", "移除排除项"))
                    }
                }
            }
            helpText(model.t("Unmarked passwords cannot always be identified. Exclude apps that contain sensitive information.", "未标记的密码不一定能被识别。可将含敏感信息的应用加入排除列表。"))
        }
    }

    private func appName(_ id: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return id }
        return url.deletingPathExtension().lastPathComponent
    }

    private var storage: some View {
        VStack(alignment: .leading, spacing: 27) {
            settingsGroup(model.t("History & storage", "历史与空间")) {
                HStack(spacing: 12) {
                    Text(model.t("Keep history", "历史保留时间")).font(.system(size: 13))
                    Spacer(minLength: 0)
                    SettingsMenuPicker(title: model.t("Keep history for", "历史保留时间"), selection: $model.settings.retentionDays, options: [
                        (7, model.t("7 days", "7 天")), (30, model.t("30 days", "30 天")),
                        (90, model.t("90 days", "90 天")), (0, model.t("Forever", "永久"))
                    ], width: 96)
                    Rectangle().fill(MicaStyle.line).frame(width: 1, height: 23).padding(.horizontal, 2)
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(storageSize(model.storageBytes)).font(.system(size: 13, weight: .medium)).monospacedDigit()
                        Text(model.t("ON DISK", "磁盘占用")).font(.system(size: 9)).foregroundStyle(MicaStyle.muted)
                    }
                    .frame(minWidth: 60)
                    .accessibilityElement(children: .combine)
                    cleanupMenu
                }
                helpText(model.t("History older than this period is removed automatically, based on its last copy or use. Clips in collections are kept.", "按最近复制或使用时间计算，超过期限的历史自动清除，收藏内容始终保留。"))
                sectionDivider
                HStack(spacing: 8) {
                    Button { showStorageDetails.toggle() } label: {
                        HStack(spacing: 7) {
                            Image(systemName: showStorageDetails ? "chevron.down" : "chevron.right").font(.system(size: 9, weight: .medium)).frame(width: 10)
                            Text(model.t("Storage details", "空间详情"))
                        }
                        .font(.system(size: 12)).foregroundStyle(MicaStyle.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityValue(showStorageDetails ? model.t("Expanded", "已展开") : model.t("Collapsed", "已折叠"))
                    Spacer(minLength: 0)
                    Text(model.t("\(model.totalCount) clips", "\(model.totalCount) 条内容")).font(.system(size: 11)).monospacedDigit().foregroundStyle(MicaStyle.secondary)
                    if model.isRefreshingStorage { ProgressView().controlSize(.mini).frame(width: 16) }
                    else {
                        Button { model.refreshStorageUsage() } label: { Image(systemName: "arrow.clockwise").font(.system(size: 11)) }
                            .buttonStyle(.plain).frame(width: 24, height: 24)
                            .help(model.t("Refresh disk usage", "刷新磁盘占用")).accessibilityLabel(model.t("Refresh disk usage", "刷新磁盘占用"))
                    }
                }
                if showStorageDetails {
                    if let usage = model.storageUsage {
                        VStack(spacing: 12) {
                            storageRow(model.t("Content, images & archived files", "内容、图片与归档文件"), bytes: usage.contentBytes)
                            storageRow(model.t("Thumbnails", "缩略图"), bytes: usage.thumbnailBytes)
                            storageRow(model.t("Database & search index", "数据库与搜索索引"), bytes: usage.databaseBytes)
                            storageRow(model.t("Settings & other files", "设置与其他文件"), bytes: usage.otherBytes)
                            sectionDivider
                            HStack {
                                Text(model.t("\(usage.pinnedCount) in collections", "已收藏 \(usage.pinnedCount) 条"))
                                Spacer()
                                Text(model.t("\(usage.unpinnedCount) can be cleared", "可清理 \(usage.unpinnedCount) 条"))
                            }.font(.system(size: 11)).foregroundStyle(MicaStyle.secondary)
                        }
                        .padding(16).background(MicaStyle.canvas, in: RoundedRectangle(cornerRadius: 12))
                        helpText(model.t("Shows files stored by FreePaste, not memory (RAM). Original files referenced from Finder are excluded.", "这里显示资料库实际文件大小，不是运行内存。Finder 中仅被引用的原文件不计入。"))
                    } else { helpText(model.t("Calculating disk usage…", "正在统计磁盘占用…")) }
                }
            }
            settingsGroup(model.t("One copy is enough", "相同内容，只留一份")) {
                helpText(model.t("Copying the same content again moves it to the front. Your title and collections stay with it; formatting differences are preserved.", "重复复制会更新原记录并移到最前，保留自定义标题与收藏。格式不同的内容会分别保留。"))
            }
            settingsGroup(model.t("Backup & restore", "备份与恢复")) {
                helpText(model.t("Includes clips, collections, settings, images and archived files. Referenced files stay in their original location.", "包含内容、收藏夹、设置、图片及已归档文件。仅引用的文件仍保留在原位置。"))
                HStack(spacing: 8) {
                    Button(model.t("Export Backup…", "导出备份…")) { model.exportBackup() }
                    Button(model.t("Restore Backup…", "恢复备份…")) { model.restoreBackup() }
                }.disabled(model.isBusy)
                helpText(model.t("A recovery snapshot is saved before restoring.", "恢复前会保存当前资料库快照，以便回退。"))
            }
        }
        .onAppear { model.setStorageVisible(true) }
        .onDisappear { model.setStorageVisible(false) }
    }

    private var cleanupMenu: some View {
        Menu {
            Button(model.t("Remove expired history & compact…", "清理过期历史并压缩…")) { model.requestHistoryCleanup(.expired) }
            Divider()
            Button(model.t("Clear all unpinned history…", "清空所有未收藏历史…"), role: .destructive) { model.requestHistoryCleanup(.allUnpinned) }
                .disabled(model.storageUsage?.unpinnedCount == 0)
        } label: {
            Text(model.t("Clean up", "清理"))
        }
        .menuStyle(.borderlessButton).fixedSize()
        .font(.system(size: 12)).padding(.horizontal, 12).frame(height: 30)
        .background(MicaStyle.card, in: Capsule())
        .overlay(Capsule().strokeBorder(MicaStyle.line, lineWidth: 1))
        .disabled(model.isBusy || model.isRefreshingStorage)
        .accessibilityLabel(model.t("Clean up clipboard history", "清理剪贴板历史"))
    }

    private func storageSize(_ bytes: Int64) -> String {
        model.storageSize(bytes)
    }

    private func storageRow(_ title: String, bytes: Int64) -> some View {
        HStack {
            Text(title).foregroundStyle(MicaStyle.secondary)
            Spacer(minLength: 12)
            Text(storageSize(bytes)).monospacedDigit().foregroundStyle(MicaStyle.text)
        }.font(.system(size: 12))
    }

    private func settingsGroup<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Text(title).font(.system(size: 13, weight: .medium)).fixedSize()
                sectionDivider
            }
            VStack(alignment: .leading, spacing: 18, content: content)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func settingRow<Content: View>(_ title: String, description: String? = nil, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 13))
                if let description { helpText(description) }
            }
            Spacer(minLength: 6)
            content().fixedSize(horizontal: true, vertical: false)
        }.frame(minHeight: 28)
    }

    private func helpText(_ text: String) -> some View {
        Text(text).font(.system(size: 11.5)).foregroundStyle(MicaStyle.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

struct SettingsMenuPicker<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [(Value, String)]
    var width: CGFloat = 130
    @State private var hovering = false
    private var selectedTitle: String { options.first(where: { $0.0 == selection })?.1 ?? "" }

    var body: some View {
        Menu {
            Picker(title, selection: $selection) {
                ForEach(options.indices, id: \.self) { index in
                    Text(options[index].1).tag(options[index].0)
                }
            }.pickerStyle(.inline)
        } label: {
            HStack(spacing: 9) {
                Text(selectedTitle).lineLimit(1)
                Spacer(minLength: 0)
            }
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).buttonStyle(.plain)
        .font(.system(size: 12)).tint(MicaStyle.text).foregroundStyle(MicaStyle.text)
        .padding(.leading, 12).padding(.trailing, 29)
        .frame(width: width, height: 30)
        .background(hovering ? MicaStyle.canvas : MicaStyle.card, in: Capsule())
        .overlay { Capsule().strokeBorder(MicaStyle.line, lineWidth: 1).allowsHitTesting(false) }
        .overlay(alignment: .trailing) {
            // AppKit flattens Menu label images into a leading icon. Keep the
            // trailing indicator outside the native label so its position holds.
            Image(systemName: "chevron.down").font(.system(size: 9, weight: .medium))
                .foregroundStyle(MicaStyle.muted).padding(.trailing, 12).allowsHitTesting(false)
        }
        .contentShape(Capsule())
        .onHover { hovering = $0 }
        .accessibilityLabel(title).accessibilityValue(selectedTitle)
    }
}

struct SettingsCapsuleButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(configuration.role == .destructive ? Color.red : MicaStyle.text)
            .padding(.horizontal, 13).frame(minWidth: 30, minHeight: 30)
            .background(configuration.isPressed ? MicaStyle.raised : hovering && isEnabled ? MicaStyle.canvas : MicaStyle.card, in: Capsule())
            .overlay { Capsule().strokeBorder(MicaStyle.line, lineWidth: 1) }
            .contentShape(Capsule())
            .opacity(isEnabled ? 1 : 0.45)
            .onHover { hovering = $0 }
    }
}

private struct ShortcutEditor: View {
    let title: String
    @Binding var shortcut: HotkeySetting
    let model: AppModel
    @State private var hint: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.system(size: 13))
                Spacer(minLength: 16)
                ShortcutRecorder(shortcut: $shortcut, label: title,
                                 recordingTitle: model.t("Type shortcut…", "按下快捷键…"),
                                 recordingHint: model.t("Press a combination. Esc cancels.", "按下组合键，Esc 取消。"),
                                 invalidHint: model.t("Use ⌘, ⌥ or ⌃ with a letter, number, or Space.", "请使用 ⌘、⌥ 或 ⌃ 搭配字母、数字或空格。"),
                                 onHint: { hint = $0 })
                    .frame(width: 144, height: 28)
                    .background(MicaStyle.canvas, in: Capsule())
                    .overlay { Capsule().strokeBorder(MicaStyle.line, lineWidth: 1).allowsHitTesting(false) }
            }
            if let hint { Text(hint).font(.system(size: 11.5)).foregroundStyle(MicaStyle.secondary) }
        }
    }
}

private struct ShortcutRecorder: NSViewRepresentable {
    @Binding var shortcut: HotkeySetting
    let label: String
    let recordingTitle: String
    let recordingHint: String
    let invalidHint: String
    let onHint: (String?) -> Void

    func makeNSView(context: Context) -> ShortcutCaptureButton {
        let button = ShortcutCaptureButton()
        configure(button)
        return button
    }
    func updateNSView(_ button: ShortcutCaptureButton, context: Context) { configure(button) }
    private func configure(_ button: ShortcutCaptureButton) {
        button.shortcut = shortcut
        button.recordingTitle = recordingTitle
        button.recordingHint = recordingHint
        button.invalidHint = invalidHint
        button.onRecord = { shortcut = $0 }
        button.onHint = onHint
        button.setAccessibilityLabel(label)
        button.toolTip = recordingHint
        button.updateTitle()
    }
    static func dismantleNSView(_ button: ShortcutCaptureButton, coordinator: ()) { button.stopRecording() }
}

@MainActor
private final class ShortcutCaptureButton: NSButton {
    var shortcut = HotkeySetting.drawer
    var recordingTitle = ""
    var recordingHint = ""
    var invalidHint = ""
    var onRecord: ((HotkeySetting) -> Void)?
    var onHint: ((String?) -> Void)?
    private var recording = false
    private var eventMonitor: Any?
    private var resignObserver: NSObjectProtocol?
    private static let keyLabels: [UInt16: String] = [
        0:"A",1:"S",2:"D",3:"F",4:"H",5:"G",6:"Z",7:"X",8:"C",9:"V",11:"B",12:"Q",13:"W",14:"E",15:"R",16:"Y",17:"T",
        18:"1",19:"2",20:"3",21:"4",22:"6",23:"5",25:"9",26:"7",28:"8",29:"0",
        31:"O",32:"U",34:"I",35:"P",37:"L",38:"J",40:"K",45:"N",46:"M",49:"Space"
    ]

    init() {
        super.init(frame: .zero)
        bezelStyle = .roundRect
        isBordered = false
        setButtonType(.momentaryPushIn)
        font = .monospacedSystemFont(ofSize: 12, weight: .medium)
        target = self; action = #selector(toggleRecording)
        focusRingType = .default
    }
    required init?(coder: NSCoder) { nil }
    isolated deinit { stopRecording() }
    override var acceptsFirstResponder: Bool { true }
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { stopRecording() }
        super.viewWillMove(toWindow: newWindow)
    }
    override func resignFirstResponder() -> Bool { stopRecording(); return super.resignFirstResponder() }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard recording else { return super.performKeyEquivalent(with: event) }
        accept(event); return true
    }
    override func keyDown(with event: NSEvent) {
        if recording { accept(event) } else { super.keyDown(with: event) }
    }

    func updateTitle() {
        if recording { title = recordingTitle; return }
        let flags: [(String, UInt32)] = [("⌃",4096),("⌥",2048),("⇧",512),("⌘",256)]
        title = flags.filter { shortcut.modifiers & $0.1 != 0 }.map(\.0).joined() + (Self.keyLabels[UInt16(exactly: shortcut.keyCode) ?? .max] ?? "?")
    }

    @objc private func toggleRecording() {
        if recording { stopRecording(); return }
        guard window?.makeFirstResponder(self) == true else { return }
        recording = true
        updateTitle(); onHint?(recordingHint)
        NotificationCenter.default.post(name: .init("MicaShortcutRecordingChanged"), object: self, userInfo: ["recording": true])
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown]) { [weak self] event in
            let consumed = MainActor.assumeIsolated {
                guard let self, self.recording else { return false }
                if event.type == .leftMouseDown {
                    if event.window !== self.window || !self.bounds.contains(self.convert(event.locationInWindow, from: nil)) { self.stopRecording() }
                    return false
                }
                guard event.window === self.window else { self.stopRecording(); return false }
                self.accept(event)
                return true
            }
            return consumed ? nil : event
        }
        resignObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.stopRecording() }
        }
    }

    private func accept(_ event: NSEvent) {
        if event.keyCode == 53 { stopRecording(); return }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard flags.contains(.command) || flags.contains(.option) || flags.contains(.control), Self.keyLabels[event.keyCode] != nil else {
            onHint?(invalidHint); NSSound.beep(); return
        }
        var modifiers: UInt32 = 0
        if flags.contains(.command) { modifiers |= 256 }
        if flags.contains(.shift) { modifiers |= 512 }
        if flags.contains(.option) { modifiers |= 2048 }
        if flags.contains(.control) { modifiers |= 4096 }
        let value = HotkeySetting(keyCode: UInt32(event.keyCode), modifiers: modifiers)
        shortcut = value
        onRecord?(value)
        stopRecording()
    }

    func stopRecording() {
        guard recording else { return }
        recording = false
        if let eventMonitor { NSEvent.removeMonitor(eventMonitor); self.eventMonitor = nil }
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver); self.resignObserver = nil }
        updateTitle(); onHint?(nil)
        NotificationCenter.default.post(name: .init("MicaShortcutRecordingChanged"), object: self, userInfo: ["recording": false])
    }
}

struct MicaErrorModifier: ViewModifier {
    @Bindable var model: AppModel
    func body(content: Content) -> some View {
        content.alert(model.t("FreePaste needs your attention", "操作未完成"), isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button(model.t("OK", "好")) { model.errorMessage = nil }
        } message: { Text(model.errorMessage ?? "") }
    }
}

extension View {
    func micaErrorAlert(_ model: AppModel) -> some View { modifier(MicaErrorModifier(model: model)) }
}
