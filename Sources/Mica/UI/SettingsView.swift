import SwiftUI
import AppKit
import MicaCore

private enum SettingsTab: String, CaseIterable, Identifiable {
    case general, appearance, shortcuts, privacy, storage
    var id: String { rawValue }
    var symbol: String { switch self { case .general: "slider.horizontal.3"; case .appearance: "circle.lefthalf.filled"; case .shortcuts: "command"; case .privacy: "hand.raised"; case .storage: "externaldrive" } }
    @MainActor func title(_ m: AppModel) -> String { switch self { case .general: m.t("General", "通用"); case .appearance: m.t("Appearance", "外观"); case .shortcuts: m.t("Shortcuts", "快捷键"); case .privacy: m.t("Privacy", "隐私"); case .storage: m.t("Storage", "存储") } }
}

struct SettingsView: View {
    @Bindable var model: AppModel
    @Environment(\.colorScheme) private var colorScheme
    @State private var tab = SettingsTab.general
    @State private var showStorageDetails = false
    @State private var customCleanupDate = Date()
    @State private var customCleanupCount = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerBar
            Hairline()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    switch tab {
                    case .general: general
                    case .appearance: appearance
                    case .shortcuts: shortcuts
                    case .privacy: privacy
                    case .storage: storage
                    }
                }.padding(28).frame(maxWidth: 720, alignment: .leading).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(MicaStyle.card).tint(MicaStyle.accent).foregroundStyle(MicaStyle.text).font(.system(size: 13)).controlSize(.small)
        .onChange(of: model.settings) { _, _ in model.saveSettings() }
    }

    private var headerBar: some View {
        HStack(spacing: 14) {
            HStack(spacing: 8) {
                Text(model.t("Settings", "设置")).font(.system(size: 17, weight: .medium)).tracking(-0.35)
                Text(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.4.0")
                    .font(.system(size: 10, design: .monospaced)).foregroundStyle(MicaStyle.muted)
                    .padding(.horizontal, 6).padding(.vertical, 2).background(MicaStyle.canvas, in: Capsule())
            }
            Spacer(minLength: 8)
            HStack(spacing: 2) {
                ForEach(SettingsTab.allCases) { item in
                    let on = tab == item
                    Button { withAnimation(.snappy(duration: 0.16)) { tab = item } } label: {
                        HStack(spacing: 6) {
                            Image(systemName: item.symbol).font(.system(size: 11.5, weight: .medium))
                            Text(item.title(model)).font(.system(size: 12, weight: on ? .medium : .regular)).lineLimit(1)
                        }.foregroundStyle(on ? MicaStyle.text : MicaStyle.secondary)
                            .padding(.horizontal, 11).frame(height: 28)
                            .capsuleChrome(fill: on ? (colorScheme == .dark ? MicaStyle.raised : MicaStyle.card) : .clear, stroke: on ? MicaStyle.line : .clear, width: 0.9)
                            .contentShape(Capsule())
                    }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
                }
            }.padding(3).capsuleChrome(fill: MicaStyle.canvas)
            Spacer(minLength: 8)
            IconButton(symbol: "xmark", help: model.t("Back to clipboard (Esc)", "返回剪贴板 (Esc)")) {
                withAnimation(.snappy(duration: 0.16)) { model.showingSettings = false }
            }
        }.frame(height: 60).padding(.horizontal, 18)
    }

    private var general: some View {
        VStack(alignment: .leading, spacing: 26) {
            group(model.t("App preferences", "应用偏好")) {
                toggleRow(model.t("Launch at login", "登录时启动"), model.t("Keep FreePaste in the menu bar after signing in.", "登录 Mac 后在菜单栏运行。"), Binding(get: { model.settings.launchAtLogin }, set: { model.setLoginItem($0) }))
                Hairline()
                row(model.t("Language", "语言")) {
                    SettingsMenuPicker(title: model.t("Language", "语言"), selection: $model.settings.language, options: [("system", model.t("System", "跟随系统")), ("en", "English"), ("zh-Hans", "简体中文")])
                }
            }
            group(model.t("Recording", "记录")) {
                row(model.t("Clipboard history", "剪贴板记录"), desc: model.settings.isPaused ? model.t("Recording is paused.", "当前已暂停记录。") : model.t("Save new copies automatically.", "自动保存新复制的内容。")) {
                    Button(model.settings.isPaused ? model.t("Resume", "恢复") : model.t("Pause", "暂停")) { if model.settings.isPaused { model.resume() } else { model.pause(minutes: nil) } }.buttonStyle(SettingsCapsuleButtonStyle())
                }
                if let u = model.settings.pausedUntil { help(model.t("Resumes at ", "恢复时间：") + u.formatted(date: .omitted, time: .shortened)) }
            }
            group(model.t("Copy & paste", "复制与粘贴")) {
                toggleRow(model.t("Paste as plain text by default", "默认粘贴为纯文本"), model.t("Press ↵ for plain text, or ⇧↵ to keep formatting.", "回车默认贴出纯文本，按住 ⇧↵ 保留原格式。"), $model.settings.defaultPlainPaste)
                Hairline()
                row(model.t("Batch separator", "批量文本分隔符")) {
                    SettingsMenuPicker(title: model.t("Batch separator", "批量文本分隔符"),
                                       selection: Binding(get: { model.settings.batchSeparator == "\n" ? "newline" : model.settings.batchSeparator == " " ? "space" : "custom" }, set: { model.settings.batchSeparator = $0 == "newline" ? "\n" : $0 == "space" ? " " : " · " }),
                                       options: [("newline", model.t("New line", "换行")), ("space", model.t("Space", "空格")), ("custom", model.t("Custom", "自定义"))])
                }
                if model.settings.batchSeparator != "\n" && model.settings.batchSeparator != " " { TextField(model.t("Separator", "分隔符"), text: $model.settings.batchSeparator).textFieldStyle(.roundedBorder) }
                help(model.t("Inserted between text clips when you copy or paste them together.", "合并复制或粘贴多条文本时，在内容之间插入。"))
            }
        }
    }

    private var appearance: some View {
        VStack(alignment: .leading, spacing: 26) {
            group(model.t("Theme", "主题")) {
                row(model.t("Color scheme", "主题")) {
                    HStack(spacing: 2) {
                        ForEach([(model.t("Light", "浅色"), "light"), (model.t("Dark", "深色"), "dark"), (model.t("System", "跟随系统"), "system")], id: \.1) { title, val in
                            let on = model.settings.appearance == val
                            Button { withAnimation(.snappy(duration: 0.16)) { model.settings.appearance = val } } label: {
                                Text(title).font(.system(size: 12, weight: on ? .medium : .regular)).foregroundStyle(on ? MicaStyle.text : MicaStyle.secondary)
                                    .frame(maxWidth: .infinity).frame(height: 27).capsuleChrome(fill: on ? (colorScheme == .dark ? MicaStyle.raised : MicaStyle.card) : .clear, stroke: on ? MicaStyle.line : .clear).contentShape(Capsule())
                            }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
                        }
                    }.padding(3).frame(width: 245).capsuleChrome(fill: MicaStyle.canvas).accessibilityElement(children: .contain).accessibilityLabel(model.t("Color scheme", "主题"))
                }
            }
            group(model.t("Clipboard drawer", "剪贴板抽屉")) {
                toggleRow(model.t("Compact cards", "紧凑卡片"), model.t("Show more clips in the drawer.", "在抽屉中显示更多内容。"), $model.settings.compactCards)
                Hairline()
                HStack { Text(model.t("Drawer height", "抽屉高度")); Spacer(); Text("\(Int(model.settings.drawerHeight)) pt").monospacedDigit().foregroundStyle(MicaStyle.accentInk) }
                Slider(value: $model.settings.drawerHeight, in: 260...640, step: 10).tint(MicaStyle.accent).accessibilityLabel(model.t("Drawer height", "抽屉高度"))
                help(model.t("You can also drag the top edge of the drawer.", "也可拖动抽屉顶部边缘调整。"))
            }
        }
    }

    private var shortcuts: some View {
        VStack(alignment: .leading, spacing: 26) {
            group(model.t("Global shortcuts", "全局快捷键")) {
                ShortcutEditor(title: model.t("Show clipboard", "呼出剪贴板"), shortcut: $model.settings.drawerShortcut, model: model); Hairline()
                ShortcutEditor(title: model.t("Paste clipboard as plain text", "粘贴当前剪贴板为纯文本"), shortcut: $model.settings.plainTextShortcut, model: model); Hairline()
                ShortcutEditor(title: model.t("Paste next in queue", "粘贴队列下一项"), shortcut: $model.settings.nextShortcut, model: model)
            }
            help(model.t("⌘V keeps the original formatting. The plain-text shortcut removes formatting for that paste. Click any shortcut to change it.", "⌘V 保留原格式；纯文本快捷键去掉本次粘贴的格式。点击快捷键即可修改，冲突时会提示。"))
            group(model.t("Inside the drawer", "抽屉内操作")) {
                ForEach([(model.t("Choose a clip", "选择内容"), "←  →"), (model.t("Paste selection", "粘贴所选内容"), "↵"), (model.t("Toggle plain / rich paste", "切换纯文本 / 原格式粘贴"), "⇧ ↵"), (model.t("Quick paste", "快速粘贴"), "⌘ 1–9"), (model.t("Pin / unpin selection", "快速收藏 / 取消收藏"), "⌘ P"), (model.t("Preview selection", "预览所选内容"), "Space"), (model.t("Close drawer", "关闭抽屉"), "esc")], id: \.0) { l, k in
                    HStack { Text(l); Spacer(); Text(k).font(.system(size: 12, design: .monospaced)).foregroundStyle(MicaStyle.secondary) }
                }
            }
            Button(model.t("Restore Defaults", "恢复默认快捷键")) { model.settings.drawerShortcut = .drawer; model.settings.nextShortcut = .next; model.settings.plainTextShortcut = .plainText }.buttonStyle(SettingsCapsuleButtonStyle())
        }
    }

    private var privacy: some View {
        VStack(alignment: .leading, spacing: 26) {
            group(model.t("Permissions", "权限")) {
                row(model.t("Clipboard access", "剪贴板读取"), desc: model.captureStatus.isEmpty ? model.t("Read copied content for your history.", "读取复制的内容并保存到历史记录。") : model.captureStatus) { Button(model.t("Check Access", "检查权限")) { model.requestReadAccess() }.buttonStyle(SettingsCapsuleButtonStyle()) }
                #if !APP_STORE
                Hairline()
                row(model.t("Direct paste", "直接粘贴"), desc: model.canDirectPaste ? model.t("Accessibility access is enabled.", "辅助功能权限已启用。") : model.t("Allow Accessibility access to paste into other apps.", "开启辅助功能权限后，可直接粘贴到其他应用。")) {
                    if model.canDirectPaste { Label(model.t("Enabled", "已启用"), systemImage: "checkmark").font(.system(size: 11.5)).foregroundStyle(MicaStyle.accentInk) }
                    else { Button(model.t("Enable…", "启用…")) { model.requestPastePermission() }.buttonStyle(SettingsCapsuleButtonStyle()) }
                }
                #endif
            }
            group(model.t("Content filtering", "内容过滤")) {
                toggleRow(model.t("Ignore confidential content", "忽略机密内容"), model.t("Skip copies marked as sensitive by the source app.", "跳过来源应用标记为敏感的数据。"), $model.settings.ignoreConfidential)
                Hairline()
                toggleRow(model.t("Ignore transient content", "忽略临时内容"), model.t("Skip copies marked for temporary use.", "跳过标记为临时使用的数据。"), $model.settings.ignoreTransient)
            }
            group(model.t("Excluded apps", "排除应用")) {
                HStack { help(model.t("Copies from these apps are not saved.", "不保存这些应用中复制的内容。")); Spacer(); Button { model.chooseExcludedApp() } label: { Image(systemName: "plus") }.buttonStyle(SettingsCapsuleButtonStyle()).help(model.t("Add app", "添加应用")).accessibilityLabel(model.t("Add app", "添加应用")) }
                if model.settings.ignoredBundleIDs.isEmpty { help(model.t("No apps excluded.", "尚未添加排除应用。")) }
                ForEach(model.settings.ignoredBundleIDs, id: \.self) { id in
                    HStack(spacing: 8) {
                        SourceIcon(bundleID: id, size: 16); Text(NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)?.deletingPathExtension().lastPathComponent ?? id).lineLimit(1).help(id); Spacer()
                        Button { model.removeExcludedApp(id) } label: { Image(systemName: "minus.circle").foregroundStyle(MicaStyle.secondary) }.buttonStyle(.plain).accessibilityLabel(model.t("Remove exclusion", "移除排除项"))
                    }
                }
            }
            help(model.t("Unmarked passwords cannot always be identified. Exclude apps that contain sensitive information.", "未标记的密码不一定能被识别。可将含敏感信息的应用加入排除列表。"))
        }
    }

    // MARK: - Storage: Draggable Retention Timeline + Full Cleanup (Expired / Date / Unpinned / Everything)
    private var storage: some View {
        VStack(alignment: .leading, spacing: 26) {
            group(model.t("History retention timeline", "历史保留时间轴")) {
                RetentionTimelineSlider(model: model)
            }
            group(model.t("Clean up & disk space", "清理与磁盘空间")) {
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(model.storageSize(model.storageBytes)).font(.system(size: 18, weight: .semibold)).monospacedDigit()
                        Text(model.t("\(model.totalCount) clips stored on this Mac", "本机共保存 \(model.totalCount) 条内容") + (model.storageUsage.map { model.t(" · \($0.pinnedCount) pinned", " · 其中 \($0.pinnedCount) 条已收藏") } ?? ""))
                            .font(.system(size: 11.5)).foregroundStyle(MicaStyle.secondary)
                    }
                    Spacer(minLength: 8)
                    if model.isRefreshingStorage { ProgressView().controlSize(.mini).frame(width: 20) }
                    else { IconButton(symbol: "arrow.clockwise", help: model.t("Refresh disk usage", "刷新磁盘占用")) { model.refreshStorageUsage() } }
                }
                HStack(spacing: 8) {
                    Button(model.t("Remove Expired", "清理过期历史")) { model.requestHistoryCleanup(.expired) }
                        .buttonStyle(SettingsCapsuleButtonStyle()).disabled(model.isBusy || model.isRefreshingStorage)
                    Button(model.t("Clear Unpinned (\(model.storageUsage?.unpinnedCount ?? model.totalCount))", "清空未收藏（\(model.storageUsage?.unpinnedCount ?? model.totalCount) 条）")) { model.requestHistoryCleanup(.allUnpinned) }
                        .buttonStyle(SettingsCapsuleButtonStyle()).disabled(model.isBusy || (model.storageUsage?.unpinnedCount == 0))
                    Spacer(minLength: 0)
                    Button(model.t("Clear All (\(model.totalCount))", "清空全部内容（\(model.totalCount) 条）"), role: .destructive) {
                        model.requestHistoryCleanup(.everything, expectedCount: model.totalCount)
                    }.buttonStyle(SettingsCapsuleButtonStyle()).disabled(model.isBusy || model.totalCount == 0)
                }
                Hairline()
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        Text(model.t("Delete before date & time", "按日期时间清理")).font(.system(size: 12.5, weight: .medium)); Spacer(minLength: 0)
                        DatePicker("", selection: $customCleanupDate, in: ...Date(), displayedComponents: [.date, .hourAndMinute]).labelsHidden().datePickerStyle(.compact)
                        Button(model.t("Clean (\(customCleanupCount))", "清理此前（\(customCleanupCount) 条）"), role: .destructive) {
                            model.requestHistoryCleanup(.olderThan(customCleanupDate), expectedCount: customCleanupCount)
                        }.buttonStyle(SettingsCapsuleButtonStyle()).disabled(model.isBusy || customCleanupCount == 0)
                    }
                    help(model.t("Pick an exact date and minute to remove older unpinned history, or use “Clear All” above to wipe everything including collections.", "可精确到分钟自选截止时间清理未收藏历史；如需连同收藏夹一起全部清空，请使用上方「清空全部内容」。"))
                }
                Hairline()
                HStack(spacing: 8) {
                    Button { withAnimation(.snappy(duration: 0.18)) { showStorageDetails.toggle() } } label: {
                        HStack(spacing: 7) { Image(systemName: showStorageDetails ? "chevron.down" : "chevron.right").font(.system(size: 9, weight: .medium)).frame(width: 10); Text(model.t("Storage details", "空间详情")) }.font(.system(size: 12)).foregroundStyle(MicaStyle.secondary)
                    }.buttonStyle(.plain).accessibilityValue(showStorageDetails ? model.t("Expanded", "已展开") : model.t("Collapsed", "已折叠"))
                    Spacer(minLength: 0)
                }
                if showStorageDetails {
                    if let u = model.storageUsage {
                        VStack(spacing: 11) {
                            ForEach([(model.t("Content, images & archived files", "内容、图片与归档文件"), u.contentBytes), (model.t("Thumbnails", "缩略图"), u.thumbnailBytes), (model.t("Database & search index", "数据库与搜索索引"), u.databaseBytes), (model.t("Settings & other files", "设置与其他文件"), u.otherBytes)], id: \.0) { t, b in
                                HStack { Text(t).foregroundStyle(MicaStyle.secondary); Spacer(minLength: 12); Text(model.storageSize(b)).monospacedDigit() }.font(.system(size: 12))
                            }
                            Hairline(); HStack { Text(model.t("\(u.pinnedCount) in collections", "已收藏 \(u.pinnedCount) 条")); Spacer(); Text(model.t("\(u.unpinnedCount) unpinned", "未收藏 \(u.unpinnedCount) 条")) }.font(.system(size: 11)).foregroundStyle(MicaStyle.secondary)
                        }.padding(15).background(MicaStyle.canvas, in: RoundedRectangle(cornerRadius: 12))
                        help(model.t("Shows files stored by FreePaste, not memory (RAM). Original files referenced from Finder are excluded.", "这里显示资料库实际文件大小，不是运行内存。Finder 中仅被引用的原文件不计入。"))
                    } else { help(model.t("Calculating disk usage…", "正在统计磁盘占用…")) }
                }
            }
            group(model.t("Backup & restore", "备份与恢复")) {
                help(model.t("Includes clips, collections, settings, images and archived files. A recovery snapshot is saved before restoring.", "包含内容、收藏夹、设置、图片及已归档文件。恢复前自动保存当前资料库快照以便回退。"))
                HStack(spacing: 8) {
                    Button(model.t("Export Backup…", "导出备份…")) { model.exportBackup() }.buttonStyle(SettingsCapsuleButtonStyle())
                    Button(model.t("Restore Backup…", "恢复备份…")) { model.restoreBackup() }.buttonStyle(SettingsCapsuleButtonStyle())
                }.disabled(model.isBusy)
            }
        }
        .onAppear { model.setStorageVisible(true); customCleanupDate = Date() }
        .onDisappear { model.setStorageVisible(false) }
        .task(id: "\(customCleanupDate.timeIntervalSince1970)-\(model.totalCount)") { customCleanupCount = await model.countUnpinned(olderThan: customCleanupDate) }
    }

    private func group<C: View>(_ title: String, @ViewBuilder content: () -> C) -> some View { VStack(alignment: .leading, spacing: 16) { HStack(spacing: 12) { Text(title).font(.system(size: 13, weight: .medium)).fixedSize(); Hairline() }; VStack(alignment: .leading, spacing: 16, content: content) }.frame(maxWidth: .infinity, alignment: .leading) }
    private func row<C: View>(_ title: String, desc: String? = nil, @ViewBuilder content: () -> C) -> some View { HStack(spacing: 18) { VStack(alignment: .leading, spacing: 4) { Text(title); if let desc { help(desc) } }; Spacer(minLength: 6); content().fixedSize(horizontal: true, vertical: false) }.frame(minHeight: 28) }
    private func toggleRow(_ title: String, _ desc: String, _ isOn: Binding<Bool>) -> some View { row(title, desc: desc) { Toggle(title, isOn: isOn).toggleStyle(.switch).labelsHidden() } }
    private func help(_ text: String) -> some View { Text(text).font(.system(size: 11.5)).foregroundStyle(MicaStyle.secondary).fixedSize(horizontal: false, vertical: true) }
}

/// Interactive Klein Blue draggable timeline from 1 minute up to 90 days & Forever (commits safely on release).
private struct RetentionTimelineSlider: View {
    @Bindable var model: AppModel
    @State private var draftMinutes: Int?
    @State private var isDragging = false

    private var activeMinutes: Int { draftMinutes ?? model.settings.effectiveRetentionMinutes }
    private var progress: Double { RetentionTimeline.position(for: activeMinutes) }
    private static let hapticMarks: Set<Int> = [1, 5, 15, 30, 60, 1440, 7 * 1440, 30 * 1440, 90 * 1440, 0]

    private func format(_ m: Int) -> String {
        if m <= 0 { return model.t("Forever", "永久") }
        if m.isMultiple(of: 1440) { let d = m / 1440; return model.t(d == 1 ? "1 day" : "\(d) days", "\(d) 天") }
        if m.isMultiple(of: 60) { let h = m / 60; return model.t(h == 1 ? "1 hour" : "\(h) hours", "\(h) 小时") }
        return model.t(m == 1 ? "1 min" : "\(m) min", "\(m) 分钟")
    }
    private func commit(_ mins: Int) {
        draftMinutes = nil; isDragging = false
        model.settings.setRetention(minutes: mins)
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .default)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Text(model.t("Auto-delete unpinned history after", "未收藏历史自动保留")).font(.system(size: 12.5))
                Spacer(minLength: 8)
                HStack(spacing: 6) {
                    Button { commit(RetentionTimeline.stepped(from: activeMinutes, delta: -1)) } label: {
                        Image(systemName: "minus").font(.system(size: 10, weight: .semibold)).frame(width: 24, height: 24).capsuleChrome(fill: MicaStyle.canvas)
                    }.buttonStyle(.plain).disabled(activeMinutes == 1).help(model.t("Shorter", "缩短"))
                    Text(format(activeMinutes))
                        .font(.system(size: 12.5, weight: .semibold, design: .monospaced)).monospacedDigit()
                        .foregroundStyle(MicaStyle.accentInk).padding(.horizontal, 12).frame(minWidth: 74, minHeight: 26)
                        .capsuleChrome(fill: MicaStyle.accentTint, stroke: isDragging ? MicaStyle.text.opacity(0.45) : MicaStyle.line, width: isDragging ? 1.2 : 0.9)
                    Button { commit(RetentionTimeline.stepped(from: activeMinutes, delta: 1)) } label: {
                        Image(systemName: "plus").font(.system(size: 10, weight: .semibold)).frame(width: 24, height: 24).capsuleChrome(fill: MicaStyle.canvas)
                    }.buttonStyle(.plain).disabled(activeMinutes == 0).help(model.t("Longer", "延长"))
                }
            }
            VStack(spacing: 6) {
                GeometryReader { geo in
                    let w = max(1, geo.size.width - 18), thumbX = 9 + CGFloat(progress) * w
                    ZStack(alignment: .leading) {
                        Capsule().fill(MicaStyle.raised).frame(height: 6).padding(.horizontal, 9)
                        Capsule()
                            .fill(MicaStyle.text.opacity(0.85))
                            .frame(width: max(6, thumbX - 9), height: 6).padding(.leading, 9)
                        ForEach(RetentionTimeline.ticks, id: \.minutes) { tick in
                            let tx = 9 + CGFloat(tick.position) * w
                            Circle().fill(tick.position <= progress ? MicaStyle.card.opacity(0.9) : MicaStyle.muted.opacity(0.45))
                                .frame(width: 4, height: 4).position(x: tx, y: geo.size.height / 2)
                        }
                        Circle().fill(MicaStyle.card).frame(width: 18, height: 18)
                            .overlay(Circle().strokeBorder(MicaStyle.accent, lineWidth: 2.5))
                            .shadow(color: .black.opacity(isDragging ? 0.24 : 0.14), radius: isDragging ? 6 : 3, y: 1.5)
                            .scaleEffect(isDragging ? 1.14 : 1.0)
                            .position(x: thumbX, y: geo.size.height / 2)
                            .animation(.snappy(duration: 0.14), value: isDragging)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                        isDragging = true
                        let p = Double((v.location.x - 9) / w)
                        let next = RetentionTimeline.minutes(for: p)
                        if next != draftMinutes {
                            if Self.hapticMarks.contains(next) { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .default) }
                            draftMinutes = next
                        }
                    }.onEnded { v in
                        let p = Double((v.location.x - 9) / w)
                        commit(RetentionTimeline.minutes(for: p))
                    })
                }.frame(height: 30)
                GeometryReader { geo in
                    let w = max(1, geo.size.width - 18)
                    ZStack(alignment: .leading) {
                        ForEach(RetentionTimeline.ticks, id: \.minutes) { tick in
                            let on = activeMinutes == tick.minutes
                            Button { withAnimation(.snappy(duration: 0.16)) { commit(tick.minutes) } } label: {
                                Text(model.t(tick.labelEN, tick.labelZH))
                                    .font(.system(size: 10.5, weight: on ? .semibold : .regular, design: .monospaced))
                                    .foregroundStyle(on ? MicaStyle.accentInk : MicaStyle.muted)
                            }.buttonStyle(.plain)
                                .position(x: min(geo.size.width - 18, max(18, 9 + CGFloat(tick.position) * w)), y: 9)
                        }
                    }
                }.frame(height: 18)
            }.padding(.horizontal, 12).padding(.vertical, 12).surfaceCard(14, fill: MicaStyle.canvas)
            Text(isDragging
                 ? model.t("Release to apply: \(format(activeMinutes)). Clips in collections are always kept.", "松手后生效：\(format(activeMinutes))（拖动过程中不会误删，收藏内容始终保留）。")
                 : model.t("Drag smoothly from 1 minute to Forever, or click any scale stop. Clips in collections are always kept.", "拖动时间轴可精确调节（最短 1 分钟，最长永久），也可点击刻度快速切换；收藏内容始终保留。"))
                .font(.system(size: 11.5)).foregroundStyle(isDragging ? MicaStyle.accentInk : MicaStyle.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Native AppKit-backed capsule popup picker — guaranteed instant click opening on all macOS versions.
struct SettingsMenuPicker<Value: Hashable>: View {
    let title: String; @Binding var selection: Value; let options: [(Value, String)]; var width: CGFloat = 136
    @State private var hovering = false
    private var selectedTitle: String { options.first(where: { $0.0 == selection })?.1 ?? "" }
    var body: some View {
        ZStack {
            HStack(spacing: 8) {
                Text(selectedTitle).font(.system(size: 12)).foregroundStyle(MicaStyle.text).lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .medium)).foregroundStyle(MicaStyle.muted)
            }.padding(.horizontal, 12).frame(width: width, height: 30).capsuleChrome(fill: hovering ? MicaStyle.canvas : MicaStyle.card).allowsHitTesting(false)
            NativePopUpOverlay(title: title, options: options.map(\.1), selectedIndex: options.firstIndex(where: { $0.0 == selection }) ?? 0) { idx in
                if options.indices.contains(idx) { selection = options[idx].0 }
            }.frame(width: width, height: 30)
        }.contentShape(Capsule()).onHover { hovering = $0 }.accessibilityLabel(title).accessibilityValue(selectedTitle)
    }
}

private struct NativePopUpOverlay: NSViewRepresentable {
    let title: String; let options: [String]; let selectedIndex: Int; let onSelect: (Int) -> Void
    func makeCoordinator() -> Coord { Coord(onSelect: onSelect) }
    func makeNSView(context: Context) -> NSPopUpButton {
        let b = NSPopUpButton(frame: .zero, pullsDown: false)
        b.isBordered = false; b.isTransparent = true; b.target = context.coordinator; b.action = #selector(Coord.picked(_:))
        updateNSView(b, context: context); return b
    }
    func updateNSView(_ b: NSPopUpButton, context: Context) {
        context.coordinator.onSelect = onSelect; b.setAccessibilityLabel(title)
        if b.itemTitles != options { b.removeAllItems(); b.addItems(withTitles: options) }
        if selectedIndex >= 0 && selectedIndex < b.numberOfItems { b.selectItem(at: selectedIndex) }
    }
    @MainActor final class Coord: NSObject {
        var onSelect: (Int) -> Void
        init(onSelect: @escaping (Int) -> Void) { self.onSelect = onSelect }
        @objc func picked(_ sender: NSPopUpButton) { onSelect(sender.indexOfSelectedItem) }
    }
}

struct SettingsCapsuleButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled; @State private var hovering = false
    func makeBody(configuration: Configuration) -> some View {
        let destructive = configuration.role == .destructive
        configuration.label.font(.system(size: 12, weight: .medium)).foregroundStyle(destructive ? Color.red : MicaStyle.text)
            .padding(.horizontal, 13).frame(minWidth: 30, minHeight: 30)
            .capsuleChrome(fill: configuration.isPressed ? MicaStyle.raised : hovering && isEnabled ? (destructive ? Color.red.opacity(0.08) : MicaStyle.canvas) : MicaStyle.card,
                           stroke: destructive ? Color.red.opacity(0.35) : MicaStyle.line)
            .contentShape(Capsule()).opacity(isEnabled ? 1 : 0.45).onHover { hovering = $0 }
    }
}

private struct ShortcutEditor: View {
    let title: String; @Binding var shortcut: HotkeySetting; let model: AppModel; @State private var hint: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title); Spacer(minLength: 16)
                ShortcutRecorder(shortcut: $shortcut, label: title, recordingTitle: model.t("Type shortcut…", "按下快捷键…"), recordingHint: model.t("Press a combination. Esc cancels.", "按下组合键，Esc 取消。"), invalidHint: model.t("Use ⌘, ⌥ or ⌃ with a letter, number, or Space.", "请使用 ⌘、⌥ 或 ⌃ 搭配字母、数字或空格。"), onHint: { hint = $0 }).frame(width: 144, height: 28).capsuleChrome(fill: MicaStyle.canvas)
            }
            if let hint { Text(hint).font(.system(size: 11.5)).foregroundStyle(MicaStyle.secondary) }
        }
    }
}

private struct ShortcutRecorder: NSViewRepresentable {
    @Binding var shortcut: HotkeySetting; let label, recordingTitle, recordingHint, invalidHint: String; let onHint: (String?) -> Void
    func makeNSView(context: Context) -> ShortcutCaptureButton { let b = ShortcutCaptureButton(); updateNSView(b, context: context); return b }
    func updateNSView(_ b: ShortcutCaptureButton, context: Context) { b.shortcut = shortcut; b.recordingTitle = recordingTitle; b.recordingHint = recordingHint; b.invalidHint = invalidHint; b.onRecord = { shortcut = $0 }; b.onHint = onHint; b.setAccessibilityLabel(label); b.toolTip = recordingHint; b.updateTitle() }
    static func dismantleNSView(_ b: ShortcutCaptureButton, coordinator: ()) { b.stopRecording() }
}

@MainActor private final class ShortcutCaptureButton: NSButton {
    var shortcut = HotkeySetting.drawer, recordingTitle = "", recordingHint = "", invalidHint = "", onRecord: ((HotkeySetting) -> Void)?, onHint: ((String?) -> Void)?
    private var recording = false, eventMonitor: Any?, resignObserver: NSObjectProtocol?
    private static let keys: [UInt16: String] = [0:"A",1:"S",2:"D",3:"F",4:"H",5:"G",6:"Z",7:"X",8:"C",9:"V",11:"B",12:"Q",13:"W",14:"E",15:"R",16:"Y",17:"T",18:"1",19:"2",20:"3",21:"4",22:"6",23:"5",25:"9",26:"7",28:"8",29:"0",31:"O",32:"U",34:"I",35:"P",37:"L",38:"J",40:"K",45:"N",46:"M",49:"Space"]
    init() { super.init(frame: .zero); bezelStyle = .roundRect; isBordered = false; setButtonType(.momentaryPushIn); font = .monospacedSystemFont(ofSize: 12, weight: .medium); target = self; action = #selector(toggleRecording); focusRingType = .default }
    required init?(coder: NSCoder) { nil }
    isolated deinit { stopRecording() }
    override var acceptsFirstResponder: Bool { true }
    override func viewWillMove(toWindow w: NSWindow?) { if w == nil { stopRecording() }; super.viewWillMove(toWindow: w) }
    override func resignFirstResponder() -> Bool { stopRecording(); return super.resignFirstResponder() }
    override func performKeyEquivalent(with e: NSEvent) -> Bool { guard recording else { return super.performKeyEquivalent(with: e) }; accept(e); return true }
    override func keyDown(with e: NSEvent) { if recording { accept(e) } else { super.keyDown(with: e) } }
    func updateTitle() { title = recording ? recordingTitle : [("⌃",4096 as UInt32),("⌥",2048),("⇧",512),("⌘",256)].filter { shortcut.modifiers & $0.1 != 0 }.map(\.0).joined() + (Self.keys[UInt16(exactly: shortcut.keyCode) ?? .max] ?? "?") }
    @objc private func toggleRecording() {
        if recording { stopRecording(); return }; guard window?.makeFirstResponder(self) == true else { return }
        recording = true; updateTitle(); onHint?(recordingHint); NotificationCenter.default.post(name: .init("MicaShortcutRecordingChanged"), object: self, userInfo: ["recording": true])
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown]) { [weak self] e in
            MainActor.assumeIsolated {
                guard let self, self.recording else { return false }
                if e.type == .leftMouseDown { if e.window !== self.window || !self.bounds.contains(self.convert(e.locationInWindow, from: nil)) { self.stopRecording() }; return false }
                guard e.window === self.window else { self.stopRecording(); return false }; self.accept(e); return true
            } ? nil : e
        }
        resignObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.stopRecording() } }
    }
    private func accept(_ e: NSEvent) {
        if e.keyCode == 53 { stopRecording(); return }
        let f = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard f.contains(.command) || f.contains(.option) || f.contains(.control), Self.keys[e.keyCode] != nil else { onHint?(invalidHint); NSSound.beep(); return }
        shortcut = HotkeySetting(keyCode: UInt32(e.keyCode), modifiers: (f.contains(.command) ? 256 : 0) | (f.contains(.shift) ? 512 : 0) | (f.contains(.option) ? 2048 : 0) | (f.contains(.control) ? 4096 : 0))
        onRecord?(shortcut); stopRecording()
    }
    func stopRecording() {
        guard recording else { return }; recording = false
        if let m = eventMonitor { NSEvent.removeMonitor(m); eventMonitor = nil }; if let o = resignObserver { NotificationCenter.default.removeObserver(o); resignObserver = nil }
        updateTitle(); onHint?(nil); NotificationCenter.default.post(name: .init("MicaShortcutRecordingChanged"), object: self, userInfo: ["recording": false])
    }
}
