import AppKit
import Foundation
import Observation
import ServiceManagement
import UniformTypeIdentifiers
import MicaCore

struct LibrarySection: Identifiable { var id: String; var title: String?; var items: [ClipItem] }

@MainActor @Observable
final class AppModel {
    private struct Runtime {
        var monitor: ClipboardMonitor?, searchTask, statusTask, maintenance, settingsTask, storageTask, shortcutResumeTask: Task<Void, Never>?
        var searchGen = 0, storageGen = 0, dataGen = 0, busyCount = 0, pendingQueuePastes = 0, savedRetention = 30 * 1440
        var started = false, queueBusy = false, recoveringOCR = false, storageVisible = false, restoring = false
        var registeredShortcuts: [HotkeySetting] = [], beforeRecording: [HotkeySetting] = [], recordingObserver: NSObjectProtocol?, activeObserver: NSObjectProtocol?, gate = ShortcutDispatchGate()
        var bgTasks: [UUID: Task<Void, Never>] = [:], selectionAnchor: UUID?
    }

    var items: [ClipItem] = [] { didSet { rebuildSections() } }
    var sections: [LibrarySection] = []
    var boards: [Pinboard] = []
    var sources: [SourceApplication] = []
    var selectedIDs: Set<UUID> = []
    var searchText = "" { didSet { scheduleSearch(immediate: false) } }
    var kindFilter: ClipKind? { didSet { scheduleSearch(immediate: true) } }
    var sourceFilter: String? { didSet { scheduleSearch(immediate: true) } }
    var dateFilter = 0 { didSet { scheduleSearch(immediate: true) } }
    var selectedBoardID: UUID? { didSet { scheduleSearch(immediate: true) } }
    var favoritesOnly = false { didSet { scheduleSearch(immediate: true) } }
    var settings = MicaSettings()
    var statusMessage: String?
    var errorMessage: String?
    var isBusy = false
    var totalCount = 0
    var storageBytes: Int64 = 0
    var storageUsage: StorageUsage?
    var isRefreshingStorage = false
    var queue = PasteQueue()
    var queueItems: [ClipItem] = []
    var isOnboarding = false
    var captureStatus = ""
    var canDirectPaste = false
    private(set) var pasteDestination: PasteDestination?
    var gridView = true
    var showFilters = false
    var showingSettings = false
    var hasMore = true
    private(set) var isRecordingShortcut = false
    private(set) var activeOCR: Set<UUID> = []
    var clockMinute = Date()

    @ObservationIgnored let repository: MicaRepository; @ObservationIgnored let demoMode: Bool
    @ObservationIgnored var windows: WindowCoordinator?; @ObservationIgnored var onPasteFeedback: ((PasteFeedback) -> Void)?; @ObservationIgnored var onPasteFeedbackDismiss: (() -> Void)?
    @ObservationIgnored private let pasteService: PasteService; @ObservationIgnored private let recognizeImage: @Sendable (Data) async throws -> String
    @ObservationIgnored private let hotkeys = HotkeyService(); @ObservationIgnored private var rt = Runtime()
    private let maxOCR = 2

    init(root: URL, demoMode: Bool = false, pasteboard: NSPasteboard = .general, pasteEventDispatcher: (@MainActor (NSRunningApplication?, Int) async -> PasteOutcome)? = nil,
         recognizeImage: @escaping @Sendable (Data) async throws -> String = { try await OCRService.recognize(data: $0) }) throws {
        repository = try MicaRepository(root: root); self.demoMode = demoMode
        pasteService = PasteService(pasteboard: pasteboard, eventDispatcher: pasteEventDispatcher); self.recognizeImage = recognizeImage
        pasteService.onTargetChanged = { [weak self] _ in self?.refreshPasteDestination() }; refreshPasteDestination()
    }
    isolated deinit { rt.shortcutResumeTask?.cancel(); if let o = rt.recordingObserver { NotificationCenter.default.removeObserver(o) }; if let o = rt.activeObserver { NotificationCenter.default.removeObserver(o) } }

    var selectedItems: [ClipItem] { items.filter { selectedIDs.contains($0.id) } }
    var primaryItem: ClipItem? { selectedItems.first }
    var isChinese: Bool { settings.language == "zh-Hans" || (settings.language == "system" && Locale.preferredLanguages.first?.hasPrefix("zh") == true) }
    func t(_ en: String, _ zh: String) -> String { isChinese ? zh : en }
    func storageSize(_ bytes: Int64) -> String { bytes.formatted(.byteCount(style: .file).locale(Locale(identifier: isChinese ? "zh_Hans" : "en_US"))) }
    private func alive(_ gen: Int) -> Bool { gen == rt.dataGen && !rt.restoring && !Task.isCancelled }

    private func rebuildSections() {
        if selectedBoardID != nil || favoritesOnly || !searchText.isEmpty { sections = [.init(id: "results", title: nil, items: items)]; return }
        let cal = Calendar.current, loc = Locale(identifier: isChinese ? "zh_CN" : "en_US"); var out: [LibrarySection] = []
        for item in items {
            let day = cal.startOfDay(for: item.latestActivityDate), key = String(day.timeIntervalSinceReferenceDate)
            if out.last?.id == key { out[out.count - 1].items.append(item) }
            else { out.append(.init(id: key, title: cal.isDateInToday(day) ? t("Today", "今天") : cal.isDateInYesterday(day) ? t("Yesterday", "昨天") : day.formatted(.dateTime.month(.wide).day().locale(loc)), items: [item])) }
        }
        sections = out
    }

    func start() {
        if rt.recordingObserver == nil {
            rt.recordingObserver = NotificationCenter.default.addObserver(forName: .init("MicaShortcutRecordingChanged"), object: nil, queue: .main) { [weak self] n in if let rec = n.userInfo?["recording"] as? Bool { MainActor.assumeIsolated { self?.setShortcutRecording(rec) } } }
        }
        if rt.activeObserver == nil {
            rt.activeObserver = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.refreshPasteDestination() } }
        }
        perform {
            self.settings = try await self.repository.loadSettings(); self.rt.savedRetention = self.settings.effectiveRetentionMinutes; if self.demoMode { try await self.seedDemoIfNeeded() }
            self.rt.started = true; self.rt.monitor = ClipboardMonitor(onCapture: { [weak self] in self?.captured($0) }, onStatus: { [weak self] in self?.captureStatus = $0 })
            self.rt.monitor?.settings = self.settings; self.canDirectPaste = self.pasteService.canPostEvents; self.applyAppearance(); (NSApp.delegate as? AppDelegate)?.refreshMenus(); if !self.demoMode { self.registerHotkeys() }
            self.isOnboarding = !self.settings.hasCompletedOnboarding && !self.demoMode; _ = try await self.repository.consolidateDuplicates()
            if !self.isOnboarding && !self.demoMode { self.rt.monitor?.start() }
            try await self.repository.prune(retentionInterval: self.settings.retentionInterval); await self.reload(); await self.resumePendingOCR(); self.windows?.prepareDrawer()
            if self.isOnboarding { self.windows?.showOnboarding() } else { self.windows?.showLibrary() }; self.startMaintenance()
        }
    }
    func stop() {
        rt.monitor?.stop(); hotkeys.unregister(); rt.maintenance?.cancel(); rt.storageTask?.cancel(); rt.registeredShortcuts = []; rt.beforeRecording = []; isRecordingShortcut = false
        rt.shortcutResumeTask?.cancel(); rt.shortcutResumeTask = nil; rt.gate = ShortcutDispatchGate(); if let o = rt.recordingObserver { NotificationCenter.default.removeObserver(o); rt.recordingObserver = nil }; if let o = rt.activeObserver { NotificationCenter.default.removeObserver(o); rt.activeObserver = nil }
    }
    func shutdown() async { stop(); rt.settingsTask?.cancel(); rt.bgTasks.values.forEach { $0.cancel() }; try? await repository.saveSettings(settings) }

    private func setShortcutRecording(_ recording: Bool) {
        guard isRecordingShortcut != recording else { return }; isRecordingShortcut = recording
        if recording { rt.shortcutResumeTask?.cancel(); rt.shortcutResumeTask = nil; rt.gate.suspend(); rt.beforeRecording = rt.registeredShortcuts; hotkeys.unregister(); rt.registeredShortcuts = []; return }
        let fb = rt.beforeRecording; rt.beforeRecording = []; rt.registeredShortcuts = []; if rt.started && !demoMode { registerHotkeys(fallback: fb) }
        rt.shortcutResumeTask?.cancel()
        rt.shortcutResumeTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, !self.isRecordingShortcut else { return }
                let mods = !NSEvent.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty, alert = self.errorMessage != nil || NSApp.modalWindow != nil || NSApp.windows.contains { $0.attachedSheet != nil }
                self.rt.gate.advance(modifiersHeld: mods, alertVisible: alert, now: ProcessInfo.processInfo.systemUptime)
                if self.rt.gate.allowsCommands { self.hotkeys.discardPendingEvents(); self.rt.shortcutResumeTask = nil; return }
                try? await Task.sleep(for: .milliseconds(20))
            }
        }
    }
    private var canDispatchShortcut: Bool { !isRecordingShortcut && rt.gate.allowsCommands }

    private func startMaintenance() {
        rt.maintenance?.cancel()
        rt.maintenance = Task { [weak self] in
            while !Task.isCancelled {
                let mins = self?.settings.effectiveRetentionMinutes ?? 0; try? await Task.sleep(for: .seconds((mins > 0 && mins <= 60) ? 10 : 30))
                guard !Task.isCancelled, let self else { return }; self.clockMinute = Date(); self.refreshPasteDestination()
                if self.settings.isPaused, let until = self.settings.pausedUntil, until <= Date() { self.resume() }; _ = try? await self.runRetentionMaintenance()
            }
        }
    }
    private func perform(_ op: @escaping @MainActor () async throws -> Void) { guard !rt.restoring else { return }; rt.busyCount += 1; isBusy = true; Task { defer { rt.busyCount -= 1; isBusy = rt.busyCount > 0 }; do { try await op() } catch { errorMessage = error.localizedDescription } } }
    private func mutate(_ op: @escaping @MainActor () async throws -> Void, notice msg: String? = nil) { perform { try await op(); await self.reload(); if let msg { self.notice(msg) } } }
    func notice(_ value: String) { rt.statusTask?.cancel(); statusMessage = value; rt.statusTask = Task { try? await Task.sleep(for: .seconds(4)); if !Task.isCancelled { statusMessage = nil } } }

    private func makeQuery(offset: Int = 0) -> SearchQuery {
        let start: Date? = dateFilter == 0 ? nil : dateFilter < 0 ? Date().addingTimeInterval(Double(dateFilter) * 60) : dateFilter == 1 ? Calendar.current.startOfDay(for: Date()) : Calendar.current.date(byAdding: .day, value: -dateFilter, to: Date())
        return SearchQuery(text: searchText, kind: kindFilter, sourceBundleID: sourceFilter, boardID: selectedBoardID, fromDate: start, favoritesOnly: favoritesOnly, limit: 150, offset: offset)
    }
    private func scheduleSearch(immediate: Bool) {
        guard rt.started else { return }; rt.searchTask?.cancel(); rt.searchGen += 1; let gen = rt.searchGen
        rt.searchTask = Task {
            if !immediate { try? await Task.sleep(for: .milliseconds(12)) }; guard !Task.isCancelled else { return }
            do {
                let r = try await repository.search(makeQuery()); guard !Task.isCancelled, gen == rt.searchGen else { return }
                items = r; hasMore = r.count == 150; selectedIDs.formIntersection(Set(r.map(\.id)))
                if !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, selectedIDs.isEmpty, let first = r.first {
                    selectedIDs = [first.id]; rt.selectionAnchor = first.id
                }
            }
            catch { if !Task.isCancelled { errorMessage = error.localizedDescription } }
        }
    }
    func refresh() { Task { await reload() } }
    private func reload() async {
        rt.searchGen += 1; let gen = rt.searchGen, dv = rt.dataGen
        do {
            let s = try await repository.snapshot(makeQuery()); guard gen == rt.searchGen, dv == rt.dataGen else { return }
            items = s.items; hasMore = s.items.count == 150; boards = s.boards; sources = s.sources; totalCount = s.stats.itemCount; storageBytes = s.stats.byteCount
            selectedIDs.formIntersection(Set(items.map(\.id))); if rt.storageVisible { refreshStorageUsage() }
        } catch { if !Task.isCancelled { errorMessage = error.localizedDescription } }
    }
    func setStorageVisible(_ visible: Bool) { rt.storageVisible = visible; if visible { refreshStorageUsage() } else { rt.storageTask?.cancel(); rt.storageGen += 1; isRefreshingStorage = false } }
    func refreshStorageUsage() {
        rt.storageTask?.cancel(); rt.storageGen += 1; let gen = rt.storageGen, dv = rt.dataGen, iv = settings.retentionInterval; isRefreshingStorage = true
        rt.storageTask = Task {
            defer { if gen == rt.storageGen { isRefreshingStorage = false } }
            do { let u = try await repository.storageUsage(retentionInterval: iv); guard !Task.isCancelled, gen == rt.storageGen, dv == rt.dataGen else { return }; storageUsage = u; storageBytes = u.totalBytes; totalCount = u.itemCount }
            catch { if !Task.isCancelled { errorMessage = error.localizedDescription } }
        }
    }
    @discardableResult func runRetentionMaintenance(now: Date = Date()) async throws -> Int { guard !rt.restoring, !rt.queueBusy else { return 0 }; let n = try await repository.prune(retentionInterval: settings.retentionInterval, now: now); if n > 0 { await reload() }; return n }
    func countUnpinned(olderThan cutoff: Date) async -> Int { (try? await repository.countUnpinned(olderThan: cutoff)) ?? 0 }
    func loadMore() {
        guard hasMore else { return }; hasMore = false; let q = makeQuery(offset: items.count), gen = rt.searchGen
        Task { do { let r = try await repository.search(q); guard gen == rt.searchGen else { return }; let ex = Set(items.map(\.id)); items.append(contentsOf: r.filter { !ex.contains($0.id) }); hasMore = r.count == 150 } catch { errorMessage = error.localizedDescription } }
    }

    // MARK: - Capture & OCR
    private func trackBG(_ op: @escaping @MainActor (Int) async -> Void) { let gen = rt.dataGen, tok = UUID(); rt.bgTasks[tok] = Task { defer { rt.bgTasks.removeValue(forKey: tok) }; await op(gen) } }
    private func captured(_ draft: ClipDraft) {
        guard !rt.restoring else { return }
        trackBG { gen in
            do { guard self.alive(gen) else { return }; let item = try await self.repository.upsert(draft); guard self.alive(gen) else { return }; await self.reload(); if self.alive(gen), item.kind == .image, item.ocrState == .pending { await self.resumePendingOCR() } }
            catch { if !Task.isCancelled { self.errorMessage = error.localizedDescription } }
        }
    }
    func isRecognizing(_ id: UUID) -> Bool { activeOCR.contains(id) }
    func resumePendingOCR() async {
        guard !rt.restoring, !rt.recoveringOCR, activeOCR.count < maxOCR else { return }
        let gen = rt.dataGen; rt.recoveringOCR = true; defer { if gen == rt.dataGen { rt.recoveringOCR = false } }
        do { let pending = try await repository.pendingOCRItems(limit: maxOCR); guard alive(gen) else { return }; for i in pending where !activeOCR.contains(i.id) { guard activeOCR.count < maxOCR else { break }; recognize(i) } }
        catch { if !Task.isCancelled { errorMessage = error.localizedDescription } }
    }
    private func recognize(_ item: ClipItem) {
        guard !rt.restoring, activeOCR.count < maxOCR, activeOCR.insert(item.id).inserted else { return }
        trackBG { gen in
            defer { if gen == self.rt.dataGen { self.activeOCR.remove(item.id) } }
            do {
                var out: [String] = []; for d in try await self.originalImageDatas(item) { try Task.checkCancellation(); out.append(try await self.recognizeImage(d)) }
                guard self.alive(gen) else { return }; try await self.repository.updateOCR(id: item.id, text: out.filter { !$0.isEmpty }.joined(separator: "\n\n"), state: .complete)
            } catch { guard self.alive(gen) else { return }; try? await self.repository.updateOCR(id: item.id, text: "", state: .failed) }
            guard self.alive(gen) else { return }; self.activeOCR.remove(item.id); await self.reload(); await self.resumePendingOCR()
        }
    }

    // MARK: - Selection & Navigation
    func select(_ item: ClipItem, extend: Bool = false, range: Bool = false) {
        if range, let a = rt.selectionAnchor, let f = items.firstIndex(where: { $0.id == a }), let to = items.firstIndex(where: { $0.id == item.id }) { selectedIDs = Set(items[min(f, to)...max(f, to)].map(\.id)) }
        else if extend { if !selectedIDs.insert(item.id).inserted { selectedIDs.remove(item.id) }; rt.selectionAnchor = item.id }
        else { selectedIDs = [item.id]; rt.selectionAnchor = item.id }
    }
    func selectAll() { selectedIDs = Set(items.map(\.id)) }
    func moveSelection(_ delta: Int) {
        guard !items.isEmpty else { return }
        let cur = items.firstIndex(where: { selectedIDs.contains($0.id) }) ?? (delta > 0 ? -1 : items.count)
        let target = items[max(0, min(items.count - 1, cur + delta))].id; selectedIDs = [target]; rt.selectionAnchor = target
    }
    func selectBoard(_ id: UUID?) { showingSettings = false; favoritesOnly = false; selectedBoardID = id; selectedIDs = [] }
    func selectHistory() { showingSettings = false; favoritesOnly = false; selectedBoardID = nil; selectedIDs = [] }
    func selectFavorites() { showingSettings = false; selectedBoardID = nil; favoritesOnly = true; selectedIDs = [] }
    func rememberTarget() { pasteService.rememberTarget(); refreshPasteDestination() }
    private func refreshPasteDestination() { pasteDestination = pasteService.destination; canDirectPaste = pasteService.canPostEvents }
    func closeDrawer() { windows?.hideDrawer() }
    func openLibrary() { showingSettings = false; windows?.showLibrary() }
    func openSettings() { showingSettings = true; windows?.showSettings() }

    // MARK: - Unified Copy, Paste & Queue Engine
    private func records(for clips: [ClipItem], plain: Bool) async throws -> (records: [ClipboardRecord], text: String?)? {
        guard !clips.isEmpty else { return nil }
        if plain || (clips.count > 1 && clips.allSatisfy({ $0.kind != .image && $0.kind != .file })) {
            let text = clips.map { $0.kind == .image ? $0.ocrText : $0.text }.joined(separator: settings.batchSeparator)
            guard !text.isEmpty else { throw MicaAppError.message(t("There is no text to copy.", "这条内容没有可复制的文字。")) }; return ([], text)
        }
        if clips.count > 1 && !clips.allSatisfy({ $0.kind == .file }) { beginQueue(); return nil }
        var out: [ClipboardRecord] = []
        for clip in clips {
            if clip.kind == .file {
                for f in clip.files {
                    #if APP_STORE
                    let u = resolvedFileURL(f) ?? URL(fileURLWithPath: f.originalPath)
                    out.append(.init(representations: [.init(type: NSPasteboard.PasteboardType.fileURL.rawValue, data: Data(u.absoluteString.utf8))]))
                    #else
                    guard let u = resolvedFileURL(f), FileManager.default.fileExists(atPath: u.path) else { throw MicaAppError.message(t("A file is missing. Locate it again before pasting.", "原文件已失效，请重新定位后再粘贴。")) }
                    out.append(.init(representations: [.init(type: NSPasteboard.PasteboardType.fileURL.rawValue, data: Data(u.absoluteString.utf8))]))
                    #endif
                }
            } else {
                let stored = try await repository.records(for: clip.id)
                if clip.kind == .image {
                    _ = try await imageData(in: stored)
                    guard let prep = await Task.detached(priority: .userInitiated, operation: { ClipboardImage.imageRecordsForPaste(stored) }).value else { throw MicaAppError.message(t("Unable to prepare this image for copying.", "无法准备这张图片的复制内容。")) }
                    out.append(contentsOf: prep)
                } else { out.append(contentsOf: stored) }
            }
        }
        return (out, nil)
    }
    private func deliver(ids: [UUID], paste: Bool, isQueue: Bool = false, prepare: @escaping @MainActor () async throws -> (records: [ClipboardRecord], text: String?)?) async -> PasteOutcome {
        if paste { clearPasteFeedback() }
        let gen = rt.dataGen, dest = pasteService.target, info = pasteService.destination
        do {
            guard !rt.restoring else { throw MicaAppError.message(t("Wait for the library to finish restoring.", "请等待资料库恢复完成。")) }
            guard let payload = try await prepare() else { return .copiedOnly }; guard alive(gen) else { throw CancellationError() }
            let outcome: PasteOutcome
            if paste {
                windows?.hideDrawer(animated: false); let del = await pasteService.pasteWithFeedback(records: payload.records, plainText: payload.text, to: dest)
                guard gen == rt.dataGen, !rt.restoring else { return del.outcome }; handlePaste(del, destination: info, isQueue: isQueue); outcome = del.outcome
            } else { outcome = pasteService.copy(records: payload.records, plainText: payload.text); handle(outcome) }
            rt.monitor?.markOwnWrite()
            if outcome == .sent || outcome == .copiedOnly { NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .default) }
            await recordUse(ids, outcome: outcome, generation: gen); return outcome
        } catch {
            let res = PasteOutcome.failed(error.localizedDescription)
            if paste { if gen == rt.dataGen, !rt.restoring { handlePaste(.init(outcome: res, issue: .preparation), destination: info, isQueue: isQueue) } } else { handle(res) }
            return res
        }
    }
    private func deliverItem(id: UUID, imageIndex: Int?, plain: Bool, paste: Bool, missing: String? = nil) async -> PasteOutcome {
        await deliver(ids: [id], paste: paste) {
            guard let item = try await self.repository.item(id: id) else { throw missing.map(MicaAppError.message) ?? RepositoryError.missingItem }
            if let imageIndex, !plain {
                guard item.kind == .image else { throw MicaAppError.message(self.t("This clip is not an image.", "这条内容不是图片。")) }
                let orig = try await self.originalImageData(item, imageIndex: imageIndex)
                guard let recs = await Task.detached(priority: .userInitiated, operation: { ClipboardImage.fullResolutionPNG(from: orig).flatMap { ClipboardImage.imageRecordsForPaste([.init(representations: [.init(type: UTType.png.identifier, data: $0)])]) } }).value else { throw MicaAppError.message(self.t("Unable to prepare this image for copying.", "无法准备这张图片的复制内容。")) }
                return (recs, nil)
            }
            guard let p = try await self.records(for: [item], plain: plain) else { throw MicaAppError.message(self.t("There is no content to copy.", "没有可复制的内容。")) }
            return p
        }
    }
    func pasteSelected(plain: Bool = false) { let c = selectedItems; guard !c.isEmpty, !rt.restoring else { return }; Task { _ = await deliver(ids: c.map(\.id), paste: true) { try await self.records(for: c, plain: plain) } } }
    func copySelected(plain: Bool = false) { let c = selectedItems; guard !rt.restoring else { return }; Task { _ = await deliver(ids: c.map(\.id), paste: false) { try await self.records(for: c, plain: plain) } } }
    @discardableResult func pasteItem(id: UUID, imageIndex: Int? = nil, plain: Bool = false) async -> PasteOutcome { await deliverItem(id: id, imageIndex: imageIndex, plain: plain, paste: true, missing: t("This clip was deleted from the library.", "这条内容已从资料库删除。")) }
    @discardableResult func copyItem(id: UUID, plain: Bool = false) async -> PasteOutcome { await deliverItem(id: id, imageIndex: nil, plain: plain, paste: false, missing: t("This clip was deleted from the library.", "这条内容已从资料库删除。")) }
    @discardableResult func copyImage(id: UUID, imageIndex: Int) async -> PasteOutcome { await deliverItem(id: id, imageIndex: imageIndex, plain: false, paste: false) }

    private func recordUse(_ ids: [UUID], outcome: PasteOutcome, generation: Int) async {
        guard outcome == .copiedOnly || outcome == .sent, generation == rt.dataGen, !rt.restoring else { return }
        do { let now = Date(); for (i, id) in ids.enumerated() { guard generation == rt.dataGen, !rt.restoring else { return }; try await repository.recordUse(id: id, at: now.addingTimeInterval(-Double(i) * 0.000_001)) }; if generation == rt.dataGen, !rt.restoring { await reload() } }
        catch { errorMessage = error.localizedDescription }
    }
    func pasteClipboardAsPlainText() {
        guard !rt.restoring else { return }; clearPasteFeedback(); rememberTarget(); let dest = pasteService.target, info = pasteService.destination, gen = rt.dataGen; windows?.hideDrawer(animated: false)
        Task { guard gen == rt.dataGen, !rt.restoring else { return }; let del = await pasteService.pasteCurrentClipboardAsPlainTextWithFeedback(to: dest); guard gen == rt.dataGen, !rt.restoring else { return }; rt.monitor?.markOwnWrite(); handlePaste(del, destination: info) }
    }
    private func clearPasteFeedback() { rt.statusTask?.cancel(); statusMessage = nil; onPasteFeedbackDismiss?() }
    private func handlePaste(_ del: PasteDelivery, destination: PasteDestination?, isQueue: Bool = false) {
        refreshPasteDestination(); if del.outcome == .sent { onPasteFeedbackDismiss?(); return }
        guard let fb = PasteFeedback.make(delivery: del, clipboardIsCurrent: pasteService.isCurrent(del), destination: destination, isQueue: isQueue, chinese: isChinese) else { return }; notice(fb.title); onPasteFeedback?(fb)
    }
    private func handle(_ o: PasteOutcome) { switch o { case .copiedOnly: notice(t("Copied", "已复制")); case .sent: notice(t("Paste sent", "已发送粘贴请求")); case .failed(let m): errorMessage = m } }

    func beginQueue() { guard !rt.queueBusy, !rt.restoring else { return }; let c = selectedItems; guard !c.isEmpty else { return }; queue.begin(c.map(\.id)); queueItems = c; notice(t("Queue ready · ⌘⌥V pastes the next item", "队列已就绪 · ⌘⌥V 粘贴下一项")) }
    func pasteNext() {
        guard !rt.restoring, queue.current != nil else { return }; if rt.queueBusy { rt.pendingQueuePastes = min(rt.pendingQueuePastes + 1, queue.remaining - 1); return }
        guard let id = queue.current else { return }; let gen = rt.dataGen; rt.queueBusy = true
        Task {
            defer { rt.queueBusy = false; if gen == rt.dataGen, rt.pendingQueuePastes > 0 { rt.pendingQueuePastes -= 1; pasteNext() } }
            let o = await deliver(ids: [id], paste: true, isQueue: true) { guard let i = try await self.repository.item(id: id) else { throw MicaAppError.message(self.t("This queue item was deleted. Skip it to continue.", "队列中的内容已被删除，请跳过后继续。")) }; return try await self.records(for: [i], plain: false) }
            guard gen == rt.dataGen, !rt.restoring else { return }; if o == .sent { queue.advance() } else { rt.pendingQueuePastes = 0 }
        }
    }
    func queuePrevious() { guard !rt.queueBusy else { return }; queue.previous() }
    func queueSkip() { guard !rt.queueBusy else { return }; queue.advance() }
    func queueReverse() { guard !rt.queueBusy else { return }; queue.reverseRemaining(); sortQueueItems() }
    func queueMove(from: Int, to: Int) { guard !rt.queueBusy else { return }; queue.move(from: from, to: to); sortQueueItems() }
    func queueRemove(_ id: UUID) { guard !rt.queueBusy else { return }; queue.remove(id); queueItems.removeAll { $0.id == id } }
    func endQueue() { guard !rt.queueBusy else { return }; queue.end(); queueItems = []; rt.pendingQueuePastes = 0 }
    private func sortQueueItems() { let m = Dictionary(uniqueKeysWithValues: queueItems.map { ($0.id, $0) }); queueItems = queue.items.compactMap { m[$0] } }

    // MARK: - Item, Board, File & Cleanup Actions
    func imageURL(_ item: ClipItem) -> URL? { item.previewPath.map { repository.resourceURL(for: $0) } }
    func resolvedFileURL(_ ref: FileReference) -> URL? { repository.resolvedFileURL(ref) }
    func showPreview(_ item: ClipItem? = nil) { if let item = item ?? primaryItem { windows?.showPreview(item) } }

    private func makeAlert(_ title: String, _ msg: String = "", ok: String, style: NSAlert.Style = .informational) -> NSAlert {
        let a = NSAlert(); a.messageText = title; a.informativeText = msg; a.alertStyle = style; a.addButton(withTitle: ok); a.addButton(withTitle: t("Cancel", "取消")); return a
    }
    private func textPrompt(title: String, message: String = "", value: String = "", multiline: Bool = false) -> String? {
        let a = makeAlert(title, message, ok: t("Save", "保存"))
        if multiline {
            let s = NSScrollView(frame: NSRect(x: 0, y: 0, width: 480, height: 260)); s.hasVerticalScroller = true
            let tv = NSTextView(frame: s.bounds); tv.isRichText = false; tv.string = value; tv.font = .systemFont(ofSize: 14); tv.isVerticallyResizable = true; tv.autoresizingMask = [.width]; tv.textContainer?.widthTracksTextView = true
            s.documentView = tv; a.accessoryView = s; a.window.initialFirstResponder = tv; return a.runModal() == .alertFirstButtonReturn ? tv.string : nil
        }
        let f = NSTextField(string: value); f.frame = NSRect(x: 0, y: 0, width: 320, height: 26); a.accessoryView = f; a.window.initialFirstResponder = f
        return a.runModal() == .alertFirstButtonReturn ? f.stringValue : nil
    }
    private func confirm(title: String, message: String) -> Bool { makeAlert(title, message, ok: t("Continue", "继续"), style: .warning).runModal() == .alertFirstButtonReturn }
    private func openPanel(dirs: Bool, files: Bool, multi: Bool = false, create: Bool = false, types: [UTType]? = nil, dir: String? = nil, title: String? = nil, message: String? = nil, prompt: String? = nil) -> [URL]? {
        let p = NSOpenPanel(); p.canChooseDirectories = dirs; p.canChooseFiles = files; p.allowsMultipleSelection = multi; p.canCreateDirectories = create; p.treatsFilePackagesAsDirectories = false
        if let types { p.allowedContentTypes = types }; if let dir { p.directoryURL = URL(fileURLWithPath: dir) }; if let title { p.title = title }; if let message { p.message = message }; if let prompt { p.prompt = prompt }
        return p.runModal() == .OK ? p.urls : nil
    }

    func newText() { guard let s = textPrompt(title: t("New text", "新建文本"), multiline: true), !s.isEmpty else { return }; captured(.text(s)) }
    func editItem(_ item: ClipItem) {
        guard let txt = textPrompt(title: t("Edit a copy", "编辑副本"), message: t("Your original stays in history.", "原始内容会保留在历史记录中。"), value: item.text, multiline: item.kind != .color), !txt.isEmpty else { return }
        var d = ClipDraft.text(txt, title: item.title)
        if item.kind == .link, let u = URL(string: txt), ["http", "https"].contains(u.scheme?.lowercased() ?? "") { d.kind = .link }
        if item.kind == .color { let c = txt.trimmingCharacters(in: .whitespacesAndNewlines); guard c.range(of: "^#[0-9a-fA-F]{6}$", options: .regularExpression) != nil else { errorMessage = t("Use a six-digit hex color, such as #1426E8.", "请输入六位十六进制颜色，例如 #1426E8。"); return }; d.kind = .color; d.colorHex = c }
        captured(d)
    }
    func renameItem(_ item: ClipItem) { guard let v = textPrompt(title: t("Rename item", "重命名内容"), value: item.title), !v.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }; mutate { try await self.repository.updateTitle(id: item.id, title: v) } }
    func createBoard() { guard let n = textPrompt(title: t("New collection", "新建收藏夹")), !n.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }; mutate { _ = try await self.repository.createBoard(name: n, color: "#1426E8") } }
    func renameBoard(_ b: Pinboard) { guard let n = textPrompt(title: t("Rename collection", "重命名收藏夹"), value: b.name), !n.isEmpty else { return }; var x = b; x.name = n; mutate { try await self.repository.updateBoard(x) } }
    func deleteBoard(_ b: Pinboard) { guard confirm(title: t("Delete collection?", "删除收藏夹？"), message: t("Its items stay in your history.", "其中的内容仍保留在历史记录中。")) else { return }; mutate { try await self.repository.deleteBoard(id: b.id); if self.selectedBoardID == b.id { self.selectedBoardID = nil } } }
    func moveBoard(_ b: Pinboard, delta: Int) { guard let i = boards.firstIndex(where: { $0.id == b.id }), boards.indices.contains(i + delta) else { return }; var ord = boards; ord.swapAt(i, i + delta); mutate { for (p, var x) in ord.enumerated() { x.position = p; try await self.repository.updateBoard(x) } } }
    func setBoardColor(_ b: Pinboard, color: String) { var x = b; x.color = color; mutate { try await self.repository.updateBoard(x) } }
    func addToBoard(_ id: UUID) { addItemsToBoard(Array(selectedIDs), boardID: id) }
    func addItemsToBoard(_ ids: [UUID], boardID: UUID) { mutate({ try await self.repository.addToBoard(itemIDs: ids, boardID: boardID) }, notice: t("Added to collection", "已加入收藏夹")) }
    func toggleQuickPin() {
        let clips = selectedItems; guard !clips.isEmpty else { return }
        let ids = clips.map(\.id)
        if selectedBoardID != nil { removeFromCurrentBoard(); return }
        if clips.allSatisfy({ !$0.boardIDs.isEmpty }) {
            mutate({ try await self.repository.setBoards(itemIDs: ids, boardIDs: []) }, notice: t("Unpinned", "已取消收藏"))
        } else {
            mutate({
                let targetID: UUID = if let first = self.boards.first { first.id } else { try await self.repository.createBoard(name: self.t("Favorites", "常用收藏"), color: "#1426E8").id }
                try await self.repository.addToBoard(itemIDs: ids, boardID: targetID)
            }, notice: t("Pinned to collection", "已加入收藏夹"))
        }
    }
    func copyTransformed(_ action: ClipTransformAction, paste: Bool = false) {
        let label = t(action.titleEN, action.titleZH), txt = action.result
        Task {
            if paste {
                let gen = rt.dataGen, dest = pasteService.target, info = pasteService.destination
                clearPasteFeedback(); windows?.hideDrawer(animated: false)
                let del = await pasteService.pasteWithFeedback(records: [], plainText: txt, to: dest)
                guard gen == rt.dataGen, !rt.restoring else { return }
                rt.monitor?.markOwnWrite(); handlePaste(del, destination: info)
                if del.outcome == .sent { NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .default) }
            } else {
                let res = pasteService.copy(records: [], plainText: txt); rt.monitor?.markOwnWrite()
                if res == .copiedOnly { NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .default); notice("\(t("Copied", "已复制")) · \(label)") }
                else { handle(res) }
            }
        }
    }
    func copyCompressedImage(_ item: ClipItem, imageIndex: Int = 0) {
        let gen = rt.dataGen
        perform {
            let orig = try await self.originalImageData(item, imageIndex: imageIndex)
            guard let jpeg = await Task.detached(priority: .userInitiated, operation: { ClipboardImage.compressedJPEG(from: orig) }).value else {
                throw MicaAppError.message(self.t("Unable to compress this image.", "无法压缩这张图片。"))
            }
            guard self.alive(gen) else { return }
            let res = self.pasteService.copy(records: [.init(representations: [.init(type: UTType.jpeg.identifier, data: jpeg)])])
            self.rt.monitor?.markOwnWrite()
            if res == .copiedOnly {
                NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .default)
                self.notice(self.t("Copied JPEG · \(self.storageSize(Int64(orig.count))) → \(self.storageSize(Int64(jpeg.count)))",
                                   "已复制压缩图 · \(self.storageSize(Int64(orig.count))) → \(self.storageSize(Int64(jpeg.count)))"))
            } else { self.handle(res) }
        }
    }
    func removeFromCurrentBoard() { guard let b = selectedBoardID else { return }; let ids = Array(selectedIDs); mutate { try await self.repository.removeFromBoard(itemIDs: ids, boardID: b) } }
    func reorderInBoard(_ ids: [UUID]) { guard let b = selectedBoardID else { return }; mutate { try await self.repository.reorderItems(boardID: b, itemIDs: ids) } }
    func moveItem(_ item: ClipItem, delta: Int) { guard selectedBoardID != nil, let i = items.firstIndex(where: { $0.id == item.id }), items.indices.contains(i + delta) else { return }; var ids = items.map(\.id); ids.swapAt(i, i + delta); reorderInBoard(ids) }
    func deleteSelected() { let ids = Array(selectedIDs); guard !ids.isEmpty, confirm(title: t("Delete selected items?", "删除所选内容？"), message: t("This also removes them from collections.", "这些内容也会从收藏夹中移除。")) else { return }; mutate { try await self.repository.delete(ids: ids); self.selectedIDs = [] } }

    func requestHistoryCleanup(_ scope: HistoryCleanupScope, expectedCount: Int? = nil) {
        guard !isBusy, !rt.queueBusy else { return }
        let count: Int? = expectedCount ?? (scope == .expired ? storageUsage?.expiredCount : scope == .allUnpinned ? storageUsage?.unpinnedCount : scope == .everything ? totalCount : nil)
        let title = switch scope {
        case .expired: t("Remove expired history and compact the library?", "清理超过保留期限的历史并压缩资料库？")
        case .allUnpinned: t("Clear all history outside collections?", "清空所有未收藏的历史？")
        case .olderThan(let d): t("Clear history before \(d.formatted(date: .abbreviated, time: .shortened))?", "清理 \(d.formatted(date: .abbreviated, time: .shortened)) 之前的历史？")
        case .everything: t("Clear ALL clipboard content (including collections)?", "清空目前全部剪贴板内容（含已收藏）？")
        }
        let body = scope == .everything
            ? t("All clips in history and collections will be removed and the database compacted. Original files in Finder are kept. This cannot be undone.", "历史记录和收藏夹中的全部内容都会被清空并压缩数据库，Finder 中的原始文件不受影响。此操作无法撤销。")
            : t("Clips in collections and original files in Finder are kept. This cannot be undone.", "收藏内容和 Finder 中的原始文件会保留。此操作无法撤销。")
        guard confirm(title: title, message: (count.map { t("\($0) clips will be removed. ", "将删除 \($0) 条内容。") } ?? "") + body) else { return }
        perform {
            let r = try await self.cleanHistory(scope: scope)
            if scope == .everything { self.selectedIDs = [] }
            self.notice(self.t("Removed \(r.removedCount) clips · freed \(self.storageSize(r.freedBytes))", "已清理 \(r.removedCount) 条 · 释放 \(self.storageSize(r.freedBytes))"))
        }
    }
    @discardableResult func cleanHistory(scope: HistoryCleanupScope) async throws -> HistoryCleanupResult { let r = try await repository.cleanupHistory(scope: scope, retentionInterval: settings.retentionInterval); await reload(); refreshStorageUsage(); return r }

    func archiveSelectedFiles() { let fs = selectedItems.filter { $0.kind == .file }; mutate({ for i in fs { try await self.repository.archiveFiles(itemID: i.id) } }, notice: t("Files archived locally", "文件副本已归档到本机")) }
    func relocateFile(_ item: ClipItem, file: FileReference) { guard let u = openPanel(dirs: true, files: true, message: t("Locate \(file.name)", "重新定位 \(file.name)"))?.first else { return }; mutate { try await self.repository.relocateFile(itemID: item.id, fileID: file.id, url: u) } }
    func revealFile(_ file: FileReference) { guard let u = resolvedFileURL(file), FileManager.default.fileExists(atPath: u.path) else { errorMessage = t("The original file is missing.", "原文件已不存在。"); return }; NSWorkspace.shared.activateFileViewerSelecting([u]) }
    func openLink(_ item: ClipItem) { if let u = URL(string: item.text.trimmingCharacters(in: .whitespacesAndNewlines)), ["http", "https", "mailto"].contains(u.scheme?.lowercased() ?? "") { NSWorkspace.shared.open(u) } }
    func copyOCR(_ item: ClipItem) {
        let gen = rt.dataGen
        Task {
            do {
                guard !rt.restoring, let cur = try await repository.item(id: item.id) else { throw MicaAppError.message(t("This clip is no longer available.", "这条内容已不可用。")) }; guard alive(gen) else { return }
                if cur.ocrText.isEmpty {
                    guard !isRecognizing(cur.id) else { return }; try await repository.updateOCR(id: cur.id, text: "", state: .pending); guard alive(gen) else { return }
                    recognize(cur); await reload(); await resumePendingOCR(); notice(t("Text recognition queued", "已加入文字识别队列"))
                } else { let res = pasteService.copy(records: [], plainText: cur.ocrText); handle(res); rt.monitor?.markOwnWrite(); await recordUse([cur.id], outcome: res, generation: gen) }
            } catch { if !Task.isCancelled { errorMessage = error.localizedDescription } }
        }
    }

    // MARK: - Images, Export & Backup
    func rotateImage(_ item: ClipItem, imageIndex: Int? = nil) {
        let gen = rt.dataGen
        perform {
            let originals = try await self.originalImageDatas(item)
            let selected = try imageIndex.map { i -> [Data] in guard originals.indices.contains(i) else { throw MicaAppError.message(self.t("This image is no longer available.", "这张图片已不可用。")) }; return [originals[i]] } ?? originals
            let imgs = try await Task.detached(priority: .userInitiated) { try selected.map { try ClipboardImage.rotateClockwisePNG($0) } }.value
            guard gen == self.rt.dataGen, !self.rt.restoring else { return }; let preview = await Task.detached { imgs.first.flatMap { ClipboardImage.previewPNG(from: $0) } }.value
            if gen == self.rt.dataGen, !self.rt.restoring { self.captured(ClipDraft(kind: .image, title: item.title, records: imgs.map { .init(representations: [.init(type: "public.png", data: $0)]) }, imageData: preview)) }
        }
    }
    func exportSelected() {
        let clips = selectedItems; guard !clips.isEmpty, let folder = openPanel(dirs: true, files: false, create: true, prompt: t("Export here", "导出到此处"))?.first else { return }
        perform {
            for item in clips {
                let raw = String(item.title.prefix(60)).components(separatedBy: CharacterSet(charactersIn: "/:\n\r")).joined(separator: "-"), name = raw.isEmpty ? "FreePaste" : raw
                if item.kind == .file { for f in item.files { guard let u = self.resolvedFileURL(f), FileManager.default.fileExists(atPath: u.path) else { throw MicaAppError.message(self.t("A file is missing.", "部分文件已失效。")) }; let dst = Self.uniqueURL(in: folder, name: f.name); try await Task.detached { try FileManager.default.copyItem(at: u, to: dst) }.value } }
                else if item.kind == .image { _ = try await self.exportImages(id: item.id, to: folder, baseName: name) }
                else {
                    let reps = try await self.repository.records(for: item.id).first?.representations ?? [], rich = reps.first { $0.type == "public.rtf" } ?? reps.first { $0.type == "public.html" }
                    let data = rich?.data ?? Data(item.text.utf8), ext = rich?.type == "public.rtf" ? ".rtf" : rich?.type == "public.html" ? ".html" : ".txt"
                    let dst = Self.uniqueURL(in: folder, name: name + ext); try await Task.detached { try data.write(to: dst, options: .atomic) }.value
                }
            }
            self.notice(self.t("Export complete", "导出完成"))
        }
    }
    static func uniqueURL(in folder: URL, name: String) -> URL {
        var clean = (name as NSString).lastPathComponent.components(separatedBy: CharacterSet(charactersIn: "/:\n\r")).joined(separator: "-")
        if clean.isEmpty || clean == "." || clean == ".." { clean = "FreePaste" }
        var url = folder.appendingPathComponent(clean), idx = 2; let stem = url.deletingPathExtension().lastPathComponent, ext = url.pathExtension
        while FileManager.default.fileExists(atPath: url.path) { let c = folder.appendingPathComponent("\(stem) \(idx)"); url = ext.isEmpty ? c : c.appendingPathExtension(ext); idx += 1 }
        return url
    }
    func originalImageDatas(_ item: ClipItem) async throws -> [Data] { try await imageData(in: try await repository.records(for: item.id)) }
    private func imageData(in records: [ClipboardRecord]) async throws -> [Data] {
        let (imgs, bad) = await Task.detached(priority: .userInitiated) {
            var imgs: [Data] = [], bad = false
            for r in records { if let d = ClipboardImage.originalData(in: [r]) { imgs.append(d) } else if r.representations.contains(where: { UTType($0.type)?.conforms(to: .image) == true || $0.type.lowercased().hasPrefix("image/") || $0.type == "NeXT TIFF v4.0 pasteboard type" }) { bad = true } }
            return (imgs, bad)
        }.value
        guard !imgs.isEmpty, !bad else { throw MicaAppError.message(t("An original image is unavailable. Its thumbnail cannot replace the original.", "部分原始图片无法读取，缩略图不能替代原图。")) }; return imgs
    }
    func originalImageData(_ item: ClipItem, imageIndex: Int = 0) async throws -> Data { let imgs = try await originalImageDatas(item); guard imgs.indices.contains(imageIndex) else { throw MicaAppError.message(t("This image is no longer available.", "这张图片已不可用。")) }; return imgs[imageIndex] }
    @discardableResult func exportImages(id: UUID, to folder: URL, baseName: String? = nil) async throws -> [URL] {
        let gen = rt.dataGen; guard !rt.restoring, let item = try await repository.item(id: id) else { throw RepositoryError.missingItem }
        let imgs = try await originalImageDatas(item), prop = baseName ?? (item.title.isEmpty ? "FreePaste" : String(item.title.prefix(60)))
        let name = UTType(filenameExtension: (prop as NSString).pathExtension)?.conforms(to: .image) == true ? (prop as NSString).deletingPathExtension : prop; var out: [URL] = []
        for (i, d) in imgs.enumerated() {
            guard let png = await Task.detached(priority: .userInitiated, operation: { ClipboardImage.fullResolutionPNG(from: d) }).value else { throw MicaAppError.message(t("Unable to export this image.", "无法导出这张图片。")) }
            guard alive(gen) else { throw CancellationError() }; let dst = Self.uniqueURL(in: folder, name: name + (imgs.count > 1 ? " \(i + 1)" : "") + ".png")
            try await Task.detached { try png.write(to: dst, options: .atomic) }.value; out.append(dst)
        }
        return out
    }
    func exportBackup() {
        let p = NSSavePanel(); p.nameFieldStringValue = "FreePaste-\(Date().formatted(.iso8601.year().month().day())).micabackup"; p.canCreateDirectories = true; p.title = t("Back up your library", "备份资料库")
        guard p.runModal() == .OK, let u = p.url else { return }
        perform { try await self.repository.saveSettings(self.settings); try await self.repository.exportBackup(to: u); self.notice(self.t("Backup saved", "备份已保存")) }
    }
    func restoreBackup() {
        guard !rt.queueBusy else { notice(t("Wait for the current paste to finish.", "请等待当前粘贴完成。")); return }
        guard let u = openPanel(dirs: true, files: true, title: t("Restore a FreePaste backup", "恢复 FreePaste 备份"))?.first,
              confirm(title: t("Replace this library?", "替换当前资料库？"), message: t("The backup is checked first. A rollback copy of your current library will be kept.", "会先校验备份，并保留当前资料库的回滚副本。")) else { return }
        perform {
            self.rt.restoring = true; self.rt.dataGen += 1; self.rt.recoveringOCR = false; self.rt.settingsTask?.cancel(); self.rt.maintenance?.cancel(); self.rt.storageTask?.cancel()
            self.storageUsage = nil; self.rt.bgTasks.values.forEach { $0.cancel() }; self.activeOCR = []; self.queue.end(); self.queueItems = []; self.rt.pendingQueuePastes = 0; self.rt.monitor?.stop()
            defer { self.rt.restoring = false; self.startMaintenance(); if !self.demoMode { self.rt.monitor?.start() }; Task { await self.resumePendingOCR() } }
            let rollback = try await self.repository.restoreBackup(from: u); _ = try await self.repository.consolidateDuplicates()
            self.settings = try await self.repository.loadSettings(); self.applyAppearance(); self.registerHotkeys(); (NSApp.delegate as? AppDelegate)?.refreshMenus()
            self.rt.savedRetention = self.settings.effectiveRetentionMinutes; self.rt.monitor?.settings = self.settings; self.endQueue(); await self.reload()
            self.notice(self.t("Restored. Previous library: \(rollback.lastPathComponent)", "已恢复。原资料库：\(rollback.lastPathComponent)"))
        }
    }
    func requestReadAccess() { rt.monitor?.settings = settings; rt.monitor?.requestReadAccess() }
    func requestPastePermission() { pasteService.requestPermission(); refreshPasteDestination() }
    func completeOnboarding() { settings.hasCompletedOnboarding = true; isOnboarding = false; saveSettings(); if !demoMode { rt.monitor?.start() }; windows?.closeOnboarding(); windows?.showLibrary() }
    func pause(minutes: Int?) { settings.isPaused = true; settings.pausedUntil = minutes.map { Date().addingTimeInterval(Double($0) * 60) }; saveSettings(); notice(t("Clipboard recording paused", "剪贴板记录已暂停")) }
    func resume() { settings.isPaused = false; settings.pausedUntil = nil; saveSettings(); notice(t("Clipboard recording resumed", "剪贴板记录已恢复")) }

    func saveSettings() {
        guard !rt.restoring else { return }; let gen = rt.dataGen
        rt.monitor?.settings = settings; applyAppearance(); (NSApp.delegate as? AppDelegate)?.refreshMenus(); windows?.updateDrawerFrame(); if !demoMode { registerHotkeys() }
        let val = settings; rt.settingsTask?.cancel()
        rt.settingsTask = Task {
            try? await Task.sleep(for: .milliseconds(150)); guard alive(gen) else { return }
            do { try await repository.saveSettings(val); if val.effectiveRetentionMinutes != rt.savedRetention { try await repository.prune(retentionInterval: val.retentionInterval); rt.savedRetention = val.effectiveRetentionMinutes; startMaintenance(); await reload() } }
            catch { if !Task.isCancelled { errorMessage = error.localizedDescription } }
        }
    }
    private func applyAppearance() { NSApp.appearance = settings.appearance == "light" ? NSAppearance(named: .aqua) : settings.appearance == "dark" ? NSAppearance(named: .darkAqua) : nil }
    private func registerHotkeys(fallback: [HotkeySetting] = []) {
        guard !isRecordingShortcut else { return }; let sc = [settings.drawerShortcut, settings.nextShortcut, settings.plainTextShortcut]; guard sc != rt.registeredShortcuts else { return }
        let rec = rt.registeredShortcuts.isEmpty ? fallback : rt.registeredShortcuts
        func install(_ s: [HotkeySetting], plain: Bool = true) throws {
            let d: @MainActor () -> Void = { [weak self] in if let self, self.canDispatchShortcut { self.windows?.toggleDrawer() } }, n: @MainActor () -> Void = { [weak self] in if let self, self.canDispatchShortcut { self.rememberTarget(); self.pasteNext() } }
            if plain { try hotkeys.register(drawer: s[0], next: s[1], plainText: s[2], onDrawer: d, onNext: n, onPlainText: { [weak self] in if let self, self.canDispatchShortcut { self.pasteClipboardAsPlainText() } }) }
            else { try hotkeys.register(drawer: s[0], next: s[1], onDrawer: d, onNext: n) }
        }
        do { try install(sc); rt.registeredShortcuts = sc } catch {
            rt.registeredShortcuts = []
            if rec.count == 3 { settings.drawerShortcut = rec[0]; settings.nextShortcut = rec[1]; settings.plainTextShortcut = rec[2]; if (try? install(rec)) != nil { rt.registeredShortcuts = rec } }
            else if rec.isEmpty { try? install(sc, plain: false) }
            errorMessage = t("Shortcut unavailable: ", "快捷键不可用：") + error.localizedDescription
        }
    }
    func setLoginItem(_ enabled: Bool) {
        do { if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }; settings.launchAtLogin = SMAppService.mainApp.status == .enabled; saveSettings(); if enabled && !settings.launchAtLogin { SMAppService.openSystemSettingsLoginItems() } }
        catch { errorMessage = error.localizedDescription; settings.launchAtLogin = SMAppService.mainApp.status == .enabled }
    }
    func chooseExcludedApp() { guard let urls = openPanel(dirs: false, files: true, multi: true, types: [.applicationBundle], dir: "/Applications") else { return }; for u in urls { if let id = Bundle(url: u)?.bundleIdentifier, !settings.ignoredBundleIDs.contains(id) { settings.ignoredBundleIDs.append(id) } }; saveSettings() }
    func removeExcludedApp(_ id: String) { settings.ignoredBundleIDs.removeAll { $0 == id }; saveSettings() }
}

enum MicaAppError: LocalizedError { case message(String); var errorDescription: String? { if case .message(let v) = self { v } else { nil } } }

struct ShortcutDispatchGate {
    private(set) var allowsCommands = true; private var quietSince: TimeInterval?; static let settlingInterval: TimeInterval = 0.15
    mutating func suspend() { allowsCommands = false; quietSince = nil }
    mutating func advance(modifiersHeld: Bool, alertVisible: Bool, now: TimeInterval) {
        guard !allowsCommands else { return }; guard !modifiersHeld, !alertVisible else { quietSince = nil; return }
        guard let quietSince else { self.quietSince = now; return }; if now - quietSince >= Self.settlingInterval { allowsCommands = true; self.quietSince = nil }
    }
}
