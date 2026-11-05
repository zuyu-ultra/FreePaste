import AppKit
import Foundation
import Observation
import ServiceManagement
import UniformTypeIdentifiers
import ImageIO
import MicaCore

@MainActor
@Observable
final class AppModel {
    var items: [ClipItem] = []
    var boards: [Pinboard] = []
    var sources: [SourceApplication] = []
    var selectedIDs: Set<UUID> = []
    var searchText = "" { didSet { scheduleSearch() } }
    var kindFilter: ClipKind? { didSet { scheduleSearch() } }
    var sourceFilter: String? { didSet { scheduleSearch() } }
    var dateFilter = 0 { didSet { scheduleSearch() } }
    var selectedBoardID: UUID? { didSet { scheduleSearch() } }
    var favoritesOnly = false { didSet { scheduleSearch() } }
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
    var hasMore = true
    private(set) var isRecordingShortcut = false

    @ObservationIgnored let repository: MicaRepository
    @ObservationIgnored let demoMode: Bool
    @ObservationIgnored var windows: WindowCoordinator?
    @ObservationIgnored var onPasteFeedback: ((PasteFeedback) -> Void)?
    @ObservationIgnored var onPasteFeedbackDismiss: (() -> Void)?
    @ObservationIgnored private var monitor: ClipboardMonitor?
    @ObservationIgnored private let pasteService: PasteService
    @ObservationIgnored private let recognizeImage: @Sendable (Data) async throws -> String
    @ObservationIgnored private let hotkeys = HotkeyService()
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    @ObservationIgnored private var statusTask: Task<Void, Never>?
    @ObservationIgnored private var searchGeneration = 0
    @ObservationIgnored private var started = false
    @ObservationIgnored private var queueBusy = false
    @ObservationIgnored private var busyCount = 0
    private(set) var activeOCR: Set<UUID> = []
    @ObservationIgnored private var recoveringOCR = false
    private let maximumConcurrentOCR = 2
    @ObservationIgnored private var maintenance: Task<Void, Never>?
    @ObservationIgnored private var settingsTask: Task<Void, Never>?
    @ObservationIgnored private var storageTask: Task<Void, Never>?
    @ObservationIgnored private var storageRefreshGeneration = 0
    @ObservationIgnored private var storageVisible = false
    @ObservationIgnored private var registeredShortcuts: [HotkeySetting] = []
    @ObservationIgnored private var shortcutsBeforeRecording: [HotkeySetting] = []
    @ObservationIgnored private var shortcutRecordingObserver: NSObjectProtocol?
    @ObservationIgnored private var shortcutDispatchGate = ShortcutDispatchGate()
    @ObservationIgnored private var shortcutResumeTask: Task<Void, Never>?
    @ObservationIgnored private var savedRetention = 30
    @ObservationIgnored private var dataGeneration = 0
    @ObservationIgnored private var backgroundTasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var restoring = false
    @ObservationIgnored private var selectionAnchor: UUID?
    @ObservationIgnored private var pendingQueuePastes = 0

    init(root: URL, demoMode: Bool = false, pasteboard: NSPasteboard = .general,
         pasteEventDispatcher: (@MainActor (NSRunningApplication?, Int) async -> PasteOutcome)? = nil,
         recognizeImage: @escaping @Sendable (Data) async throws -> String = { try await OCRService.recognize(data: $0) }) throws {
        repository = try MicaRepository(root: root)
        self.demoMode = demoMode
        self.pasteService = PasteService(pasteboard: pasteboard, eventDispatcher: pasteEventDispatcher)
        self.recognizeImage = recognizeImage
        self.pasteService.onTargetChanged = { [weak self] _ in self?.refreshPasteDestination() }
        refreshPasteDestination()
    }

    isolated deinit {
        shortcutResumeTask?.cancel()
        if let shortcutRecordingObserver { NotificationCenter.default.removeObserver(shortcutRecordingObserver) }
    }

    var selectedItems: [ClipItem] { items.filter { selectedIDs.contains($0.id) } }
    var primaryItem: ClipItem? { selectedItems.first }
    var isChinese: Bool {
        settings.language == "zh-Hans" || (settings.language == "system" && Locale.preferredLanguages.first?.hasPrefix("zh") == true)
    }
    func t(_ en: String, _ zh: String) -> String { isChinese ? zh : en }
    func storageSize(_ bytes: Int64) -> String {
        bytes.formatted(.byteCount(style: .file).locale(Locale(identifier: isChinese ? "zh_Hans" : "en_US")))
    }

    func start() {
        observeShortcutRecording()
        perform {
            self.settings = try await self.repository.loadSettings()
            self.savedRetention = self.settings.retentionDays
            if self.demoMode { try await self.seedDemoIfNeeded() }
            self.started = true
            self.monitor = ClipboardMonitor(onCapture: { [weak self] draft in self?.captured(draft) }, onStatus: { [weak self] status in self?.captureStatus = status })
            self.monitor?.settings = self.settings
            self.canDirectPaste = self.pasteService.canPostEvents
            self.applyAppearance()
            (NSApp.delegate as? AppDelegate)?.refreshMenus()
            if !self.demoMode { self.registerHotkeys() }
            self.isOnboarding = !self.settings.hasCompletedOnboarding && !self.demoMode
            _ = try await self.repository.consolidateDuplicates()
            if !self.isOnboarding && !self.demoMode { self.monitor?.start() }
            try await self.repository.prune(retentionDays: self.settings.retentionDays)
            await self.reload()
            await self.resumePendingOCR()
            self.windows?.prepareDrawer()
            if self.isOnboarding { self.windows?.showOnboarding() }
            else { self.windows?.showLibrary() }
            self.startMaintenance()
        }
    }

    func stop() {
        monitor?.stop(); hotkeys.unregister(); maintenance?.cancel(); storageTask?.cancel()
        registeredShortcuts = []; shortcutsBeforeRecording = []; isRecordingShortcut = false
        shortcutResumeTask?.cancel(); shortcutResumeTask = nil
        shortcutDispatchGate = ShortcutDispatchGate()
        if let shortcutRecordingObserver { NotificationCenter.default.removeObserver(shortcutRecordingObserver) }
        shortcutRecordingObserver = nil
    }

    private func observeShortcutRecording() {
        guard shortcutRecordingObserver == nil else { return }
        shortcutRecordingObserver = NotificationCenter.default.addObserver(forName: .init("MicaShortcutRecordingChanged"), object: nil, queue: .main) { [weak self] notification in
            guard let recording = notification.userInfo?["recording"] as? Bool else { return }
            // Native recorders post on the main thread. Handle synchronously so
            // Carbon is unregistered before the first recorded key arrives.
            MainActor.assumeIsolated { self?.setShortcutRecording(recording) }
        }
    }

    private func setShortcutRecording(_ recording: Bool) {
        guard isRecordingShortcut != recording else { return }
        isRecordingShortcut = recording
        if recording {
            shortcutResumeTask?.cancel(); shortcutResumeTask = nil
            shortcutDispatchGate.suspend()
            shortcutsBeforeRecording = registeredShortcuts
            hotkeys.unregister(); registeredShortcuts = []
        } else {
            let fallback = shortcutsBeforeRecording
            shortcutsBeforeRecording = []; registeredShortcuts = []
            if started && !demoMode { registerHotkeys(fallback: fallback) }
            resumeShortcutDispatchAfterRelease()
        }
    }

    private func resumeShortcutDispatchAfterRelease() {
        shortcutResumeTask?.cancel()
        shortcutResumeTask = Task { [weak self] in
            while !Task.isCancelled {
                guard self?.advanceShortcutResume() == true else { return }
                try? await Task.sleep(for: .milliseconds(20))
            }
        }
    }

    private func advanceShortcutResume() -> Bool {
        guard !isRecordingShortcut else { return false }
        let modifiersHeld = !NSEvent.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty
        let alertVisible = errorMessage != nil || NSApp.modalWindow != nil || NSApp.windows.contains { $0.attachedSheet != nil }
        shortcutDispatchGate.advance(modifiersHeld: modifiersHeld, alertVisible: alertVisible, now: ProcessInfo.processInfo.systemUptime)
        if shortcutDispatchGate.allowsCommands {
            // Flush by occurrence timestamp at the exact point command routing
            // resumes. Late tasks from the recorded key cannot bypass the gate.
            hotkeys.discardPendingEvents()
            shortcutResumeTask = nil
            return false
        }
        return true
    }

    private var canDispatchShortcut: Bool { !isRecordingShortcut && shortcutDispatchGate.allowsCommands }

    func shutdown() async {
        stop(); settingsTask?.cancel()
        backgroundTasks.values.forEach { $0.cancel() }
        try? await repository.saveSettings(settings)
    }

    private func startMaintenance() {
        maintenance = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                guard !Task.isCancelled, let self else { return }
                self.refreshPasteDestination()
                if self.settings.isPaused, let until = self.settings.pausedUntil, until <= Date() { self.resume() }
                _ = try? await self.runRetentionMaintenance()
            }
        }
    }

    private func perform(_ operation: @escaping @MainActor () async throws -> Void) {
        guard !restoring else { return }
        busyCount += 1; isBusy = true
        Task {
            defer { busyCount -= 1; isBusy = busyCount > 0 }
            do { try await operation() }
            catch { errorMessage = error.localizedDescription }
        }
    }

    func notice(_ value: String) {
        statusTask?.cancel(); statusMessage = value
        statusTask = Task {
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { statusMessage = nil }
        }
    }

    private func makeQuery(offset: Int = 0) -> SearchQuery {
        let start: Date? = dateFilter == 0 ? nil : (dateFilter == 1 ? Calendar.current.startOfDay(for: Date()) : Calendar.current.date(byAdding: .day, value: -dateFilter, to: Date()))
        return SearchQuery(text: searchText, kind: kindFilter, sourceBundleID: sourceFilter, boardID: selectedBoardID, fromDate: start, favoritesOnly: favoritesOnly, limit: 150, offset: offset)
    }

    private func scheduleSearch() {
        guard started else { return }
        searchTask?.cancel(); searchGeneration += 1
        let generation = searchGeneration
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(90))
            guard !Task.isCancelled else { return }
            do {
                let result = try await repository.search(makeQuery())
                guard !Task.isCancelled, generation == searchGeneration else { return }
                items = result; hasMore = result.count == 150
                selectedIDs.formIntersection(Set(items.map(\.id)))
            } catch { if !Task.isCancelled { errorMessage = error.localizedDescription } }
        }
    }

    func refresh() { Task { await reload() } }

    private func reload() async {
        searchGeneration += 1; let generation = searchGeneration, dataVersion = dataGeneration
        do {
            let result = try await repository.search(makeQuery())
            let updatedBoards = try await repository.boards()
            let updatedSources = try await repository.sources()
            let stats = try await repository.stats()
            guard generation == searchGeneration, dataVersion == dataGeneration else { return }
            items = result; hasMore = result.count == 150
            boards = updatedBoards; sources = updatedSources
            totalCount = stats.itemCount; storageBytes = stats.byteCount
            selectedIDs.formIntersection(Set(items.map(\.id)))
            if storageVisible { refreshStorageUsage() }
        } catch { if !Task.isCancelled { errorMessage = error.localizedDescription } }
    }

    func setStorageVisible(_ visible: Bool) {
        storageVisible = visible
        if visible { refreshStorageUsage() }
        else { storageTask?.cancel(); storageRefreshGeneration += 1; isRefreshingStorage = false }
    }

    func refreshStorageUsage() {
        storageTask?.cancel(); storageRefreshGeneration += 1
        let generation = storageRefreshGeneration, dataVersion = dataGeneration, days = settings.retentionDays
        isRefreshingStorage = true
        storageTask = Task {
            defer { if generation == storageRefreshGeneration { isRefreshingStorage = false } }
            do {
                let usage = try await repository.storageUsage(retentionDays: days)
                guard !Task.isCancelled, generation == storageRefreshGeneration, dataVersion == dataGeneration else { return }
                storageUsage = usage; storageBytes = usage.totalBytes; totalCount = usage.itemCount
            } catch { if !Task.isCancelled { errorMessage = error.localizedDescription } }
        }
    }

    @discardableResult
    func runRetentionMaintenance(now: Date = Date()) async throws -> Int {
        guard !restoring, !queueBusy else { return 0 }
        let removed = try await repository.prune(retentionDays: settings.retentionDays, now: now)
        if removed > 0 { await reload() }
        return removed
    }

    func loadMore() {
        guard hasMore else { return }
        hasMore = false
        let query = makeQuery(offset: items.count), generation = searchGeneration
        Task {
            do {
                let result = try await repository.search(query)
                guard generation == searchGeneration else { return }
                let existing = Set(items.map(\.id))
                items.append(contentsOf: result.filter { !existing.contains($0.id) }); hasMore = result.count == 150
            } catch { errorMessage = error.localizedDescription }
        }
    }

    private func captured(_ draft: ClipDraft) {
        guard !restoring else { return }
        let generation = dataGeneration, token = UUID()
        backgroundTasks[token] = Task {
            defer { backgroundTasks.removeValue(forKey: token) }
            do {
                guard generation == dataGeneration, !Task.isCancelled else { return }
                let item = try await repository.upsert(draft)
                guard generation == dataGeneration, !Task.isCancelled else { return }
                await reload()
                guard generation == dataGeneration, !Task.isCancelled else { return }
                if item.kind == .image, item.ocrState == .pending { await resumePendingOCR() }
            } catch { if !Task.isCancelled { errorMessage = error.localizedDescription } }
        }
    }

    func isRecognizing(_ id: UUID) -> Bool { activeOCR.contains(id) }

    /// Persisted pending rows are the work queue, including jobs interrupted by
    /// shutdown or carried in a backup. Only two full images are loaded at once.
    func resumePendingOCR() async {
        guard !restoring, !recoveringOCR, activeOCR.count < maximumConcurrentOCR else { return }
        let generation = dataGeneration
        recoveringOCR = true
        defer { if generation == dataGeneration { recoveringOCR = false } }
        do {
            let pending = try await repository.pendingOCRItems(limit: maximumConcurrentOCR)
            guard generation == dataGeneration, !restoring, !Task.isCancelled else { return }
            for item in pending where !activeOCR.contains(item.id) {
                guard activeOCR.count < maximumConcurrentOCR else { break }
                recognize(item)
            }
        } catch { if !Task.isCancelled { errorMessage = error.localizedDescription } }
    }

    private func recognize(_ item: ClipItem) {
        guard !restoring else { return }
        guard activeOCR.count < maximumConcurrentOCR else { return }
        guard activeOCR.insert(item.id).inserted else { return }
        let generation = dataGeneration, token = UUID()
        backgroundTasks[token] = Task {
            defer { backgroundTasks.removeValue(forKey: token); if generation == dataGeneration { activeOCR.remove(item.id) } }
            do {
                let images = try await originalImageDatas(item)
                var recognized: [String] = []
                for data in images {
                    try Task.checkCancellation()
                    recognized.append(try await recognizeImage(data))
                }
                let text = recognized.filter { !$0.isEmpty }.joined(separator: "\n\n")
                guard generation == dataGeneration, !Task.isCancelled else { return }
                try await repository.updateOCR(id: item.id, text: text, state: .complete)
            } catch {
                guard generation == dataGeneration, !Task.isCancelled else { return }
                try? await repository.updateOCR(id: item.id, text: "", state: .failed)
            }
            guard generation == dataGeneration, !Task.isCancelled else { return }
            activeOCR.remove(item.id)
            await reload()
            await resumePendingOCR()
        }
    }

    func select(_ item: ClipItem, extend: Bool = false, range: Bool = false) {
        if range, let anchor = selectionAnchor, let from = items.firstIndex(where: { $0.id == anchor }), let to = items.firstIndex(where: { $0.id == item.id }) {
            selectedIDs = Set(items[min(from,to)...max(from,to)].map(\.id))
        } else if extend {
            if !selectedIDs.insert(item.id).inserted { selectedIDs.remove(item.id) }
            selectionAnchor = item.id
        } else { selectedIDs = [item.id]; selectionAnchor = item.id }
    }
    func selectAll() { selectedIDs = Set(items.map(\.id)) }
    func moveSelection(_ delta: Int) {
        guard !items.isEmpty else { return }
        let current = items.firstIndex(where: { selectedIDs.contains($0.id) }) ?? (delta > 0 ? -1 : items.count)
        selectedIDs = [items[max(0, min(items.count - 1, current + delta))].id]
    }
    func selectBoard(_ id: UUID?) { favoritesOnly = false; selectedBoardID = id; selectedIDs = [] }
    func selectHistory() { favoritesOnly = false; selectedBoardID = nil; selectedIDs = [] }
    func selectFavorites() { selectedBoardID = nil; favoritesOnly = true; selectedIDs = [] }

    func rememberTarget() {
        pasteService.rememberTarget()
        refreshPasteDestination()
    }

    private func refreshPasteDestination() {
        pasteDestination = pasteService.destination
        canDirectPaste = pasteService.canPostEvents
    }
    func closeDrawer() { windows?.hideDrawer() }
    func openLibrary() { windows?.showLibrary() }
    func openSettings() { windows?.showSettings() }

    private func records(for clips: [ClipItem], plain: Bool) async throws -> (records: [ClipboardRecord], text: String?)? {
        guard !clips.isEmpty else { return nil }
        if plain || (clips.count > 1 && clips.allSatisfy({ $0.kind != .image && $0.kind != .file })) {
            let text = clips.map { $0.kind == .image ? $0.ocrText : $0.text }.joined(separator: settings.batchSeparator)
            guard !text.isEmpty else { throw MicaAppError.message(t("There is no text to copy.", "这条内容没有可复制的文字。")) }
            return ([], text)
        }
        if clips.count > 1 && !clips.allSatisfy({ $0.kind == .file }) {
            beginQueue(); return nil
        }
        var result: [ClipboardRecord] = []
        for clip in clips {
            if clip.kind == .file {
                for file in clip.files {
                    guard let url = resolvedFileURL(file), FileManager.default.fileExists(atPath: url.path) else {
                        throw MicaAppError.message(t("A file is missing. Locate it again before pasting.", "原文件已失效，请重新定位后再粘贴。"))
                    }
                    result.append(ClipboardRecord(representations: [ClipboardRepresentation(type: NSPasteboard.PasteboardType.fileURL.rawValue, data: Data(url.absoluteString.utf8))]))
                }
            } else {
                let stored = try await repository.records(for: clip.id)
                if clip.kind == .image {
                    _ = try await imageData(in: stored)
                    let prepared = await Task.detached(priority: .userInitiated) { ClipboardImage.imageRecordsForPaste(stored) }.value
                    guard let prepared else { throw MicaAppError.message(t("Unable to prepare this image for copying.", "无法准备这张图片的复制内容。")) }
                    result.append(contentsOf: prepared)
                } else { result.append(contentsOf: stored) }
            }
        }
        return (result, nil)
    }

    func pasteSelected(plain: Bool = false) {
        let clips = selectedItems
        let generation = dataGeneration
        let destination = pasteService.target
        let destinationInfo = pasteService.destination
        guard !clips.isEmpty, !restoring else { return }
        clearPasteFeedback()
        Task {
            do {
                guard let payload = try await records(for: clips, plain: plain) else { return }
                guard generation == dataGeneration, !restoring, !Task.isCancelled else { return }
                windows?.hideDrawer(animated: false)
                let delivery = await pasteService.pasteWithFeedback(records: payload.records, plainText: payload.text, to: destination)
                guard generation == dataGeneration, !restoring else { return }
                handlePaste(delivery, destination: destinationInfo)
                monitor?.markOwnWrite()
                await recordUse(clips.map(\.id), outcome: delivery.outcome, generation: generation)
            } catch {
                guard generation == dataGeneration, !restoring else { return }
                handlePaste(.init(outcome: .failed(error.localizedDescription), issue: .preparation), destination: destinationInfo)
            }
        }
    }

    /// Item actions keep the clicked ID instead of consulting selection after an
    /// asynchronous search/OCR refresh. Previews can also outlive the visible page.
    @discardableResult
    func pasteItem(id: UUID, imageIndex: Int? = nil, plain: Bool = false) async -> PasteOutcome {
        clearPasteFeedback()
        let generation = dataGeneration
        let destination = pasteService.target
        let destinationInfo = pasteService.destination
        do {
            guard !restoring else { throw MicaAppError.message(t("Wait for the library to finish restoring.", "请等待资料库恢复完成。")) }
            guard let item = try await repository.item(id: id) else {
                throw MicaAppError.message(t("This clip was deleted from the library.", "这条内容已从资料库删除。"))
            }
            let payload: (records: [ClipboardRecord], text: String?)
            if let imageIndex, !plain {
                payload = (try await recordsForImage(item, imageIndex: imageIndex), nil)
            } else {
                guard let prepared = try await records(for: [item], plain: plain) else {
                    throw MicaAppError.message(t("There is no content to paste.", "没有可粘贴的内容。"))
                }
                payload = prepared
            }
            guard generation == dataGeneration, !restoring, !Task.isCancelled else { throw CancellationError() }
            windows?.hideDrawer(animated: false)
            let delivery = await pasteService.pasteWithFeedback(records: payload.records, plainText: payload.text, to: destination)
            guard generation == dataGeneration, !restoring else { return delivery.outcome }
            handlePaste(delivery, destination: destinationInfo); monitor?.markOwnWrite()
            await recordUse([id], outcome: delivery.outcome, generation: generation)
            return delivery.outcome
        } catch {
            let result = PasteOutcome.failed(error.localizedDescription)
            if generation == dataGeneration, !restoring {
                handlePaste(.init(outcome: result, issue: .preparation), destination: destinationInfo)
            }
            return result
        }
    }

    func copySelected(plain: Bool = false) {
        let clips = selectedItems
        let generation = dataGeneration
        guard !restoring else { return }
        Task {
            do {
                guard let payload = try await records(for: clips, plain: plain) else { return }
                guard generation == dataGeneration, !restoring, !Task.isCancelled else { return }
                let result = pasteService.copy(records: payload.records, plainText: payload.text)
                handle(result)
                monitor?.markOwnWrite()
                await recordUse(clips.map(\.id), outcome: result, generation: generation)
            } catch { errorMessage = error.localizedDescription }
        }
    }

    /// A preview can outlive the current search page. Resolve its ID against the
    /// repository instead of changing selection in an unrelated visible list.
    @discardableResult
    func copyItem(id: UUID, plain: Bool = false) async -> PasteOutcome {
        let generation = dataGeneration
        do {
            guard !restoring else { throw MicaAppError.message(t("Wait for the library to finish restoring.", "请等待资料库恢复完成。")) }
            guard let item = try await repository.item(id: id) else {
                throw MicaAppError.message(t("This clip was deleted from the library.", "这条内容已从资料库删除。"))
            }
            guard let payload = try await records(for: [item], plain: plain) else {
                throw MicaAppError.message(t("There is no content to copy.", "没有可复制的内容。"))
            }
            guard generation == dataGeneration, !restoring, !Task.isCancelled else { throw CancellationError() }
            let result = pasteService.copy(records: payload.records, plainText: payload.text)
            handle(result); monitor?.markOwnWrite()
            await recordUse([id], outcome: result, generation: generation)
            return result
        } catch {
            let result = PasteOutcome.failed(error.localizedDescription)
            handle(result)
            return result
        }
    }

    @discardableResult
    func copyImage(id: UUID, imageIndex: Int) async -> PasteOutcome {
        let generation = dataGeneration
        do {
            guard !restoring, let item = try await repository.item(id: id) else { throw RepositoryError.missingItem }
            let records = try await recordsForImage(item, imageIndex: imageIndex)
            guard generation == dataGeneration, !restoring, !Task.isCancelled else { throw CancellationError() }
            let result = pasteService.copy(records: records)
            handle(result); monitor?.markOwnWrite()
            await recordUse([id], outcome: result, generation: generation)
            return result
        } catch {
            let result = PasteOutcome.failed(error.localizedDescription); handle(result); return result
        }
    }

    private func recordsForImage(_ item: ClipItem, imageIndex: Int) async throws -> [ClipboardRecord] {
        guard item.kind == .image else { throw MicaAppError.message(t("This clip is not an image.", "这条内容不是图片。")) }
        let original = try await originalImageData(item, imageIndex: imageIndex)
        let records = await Task.detached(priority: .userInitiated) {
            guard let png = ClipboardImage.fullResolutionPNG(from: original) else { return nil as [ClipboardRecord]? }
            return ClipboardImage.imageRecordsForPaste([.init(representations: [.init(type: UTType.png.identifier, data: png)])])
        }.value
        guard let records else { throw MicaAppError.message(t("Unable to prepare this image for copying.", "无法准备这张图片的复制内容。")) }
        return records
    }

    private func recordUse(_ ids: [UUID], outcome: PasteOutcome, generation: Int) async {
        guard outcome == .copiedOnly || outcome == .sent else { return }
        guard generation == dataGeneration, !restoring else { return }
        do {
            // Keep a batch's visible order when promoting its items together.
            let usedAt = Date()
            for (index, id) in ids.enumerated() {
                guard generation == dataGeneration, !restoring else { return }
                try await repository.recordUse(id: id, at: usedAt.addingTimeInterval(-Double(index) * 0.000_001))
            }
            guard generation == dataGeneration, !restoring else { return }
            await reload()
        } catch { errorMessage = error.localizedDescription }
    }

    func pasteClipboardAsPlainText() {
        guard !restoring else { return }
        clearPasteFeedback()
        rememberTarget()
        let destination = pasteService.target
        let destinationInfo = pasteService.destination
        let generation = dataGeneration
        windows?.hideDrawer(animated: false)
        Task {
            guard generation == dataGeneration, !restoring else { return }
            let delivery = await pasteService.pasteCurrentClipboardAsPlainTextWithFeedback(to: destination)
            guard generation == dataGeneration, !restoring else { return }
            monitor?.markOwnWrite()
            handlePaste(delivery, destination: destinationInfo)
        }
    }

    private func clearPasteFeedback() {
        statusTask?.cancel()
        statusMessage = nil
        onPasteFeedbackDismiss?()
    }

    private func handlePaste(_ delivery: PasteDelivery, destination: PasteDestination?, isQueue: Bool = false) {
        refreshPasteDestination()
        if delivery.outcome == .sent { onPasteFeedbackDismiss?(); return }
        guard let feedback = PasteFeedback.make(delivery: delivery, clipboardIsCurrent: pasteService.isCurrent(delivery),
                                                destination: destination, isQueue: isQueue, chinese: isChinese) else { return }
        // The drawer may already be hidden. The coordinator presents this with
        // a nonactivating HUD, never a modal alert that steals the paste target.
        notice(feedback.title)
        onPasteFeedback?(feedback)
    }

    private func handle(_ outcome: PasteOutcome) {
        switch outcome {
        case .copiedOnly: notice(t("Copied", "已复制"))
        case .sent: notice(t("Paste sent", "已发送粘贴请求"))
        case .failed(let message): errorMessage = message
        }
    }

    func beginQueue() {
        guard !queueBusy, !restoring else { return }
        let chosen = selectedItems
        guard !chosen.isEmpty else { return }
        queue.begin(chosen.map(\.id)); queueItems = chosen
        notice(t("Queue ready · ⌘⌥V pastes the next item", "队列已就绪 · ⌘⌥V 粘贴下一项"))
    }

    func pasteNext() {
        guard !restoring, queue.current != nil else { return }
        if queueBusy { pendingQueuePastes = min(pendingQueuePastes + 1, queue.remaining - 1); return }
        guard let id = queue.current else { return }
        clearPasteFeedback()
        let generation = dataGeneration
        let destination = pasteService.target
        let destinationInfo = pasteService.destination
        queueBusy = true
        Task {
            defer {
                queueBusy = false
                if generation == dataGeneration, pendingQueuePastes > 0 { pendingQueuePastes -= 1; pasteNext() }
            }
            do {
                guard let item = try await repository.item(id: id) else { throw MicaAppError.message(t("This queue item was deleted. Skip it to continue.", "队列中的内容已被删除，请跳过后继续。")) }
                guard let payload = try await records(for: [item], plain: false) else { return }
                guard generation == dataGeneration, !restoring else { return }
                windows?.hideDrawer(animated: false)
                let delivery = await pasteService.pasteWithFeedback(records: payload.records, plainText: payload.text, to: destination)
                guard generation == dataGeneration, !restoring else { return }
                monitor?.markOwnWrite(); handlePaste(delivery, destination: destinationInfo, isQueue: true)
                await recordUse([id], outcome: delivery.outcome, generation: generation)
                guard generation == dataGeneration, !restoring else { return }
                if delivery.outcome == .sent { queue.advance() }
                else { pendingQueuePastes = 0 }
            } catch {
                pendingQueuePastes = 0
                guard generation == dataGeneration, !restoring else { return }
                handlePaste(.init(outcome: .failed(error.localizedDescription), issue: .preparation), destination: destinationInfo, isQueue: true)
            }
        }
    }
    func queuePrevious() { guard !queueBusy else { return }; queue.previous() }
    func queueSkip() { guard !queueBusy else { return }; queue.advance() }
    func queueReverse() { guard !queueBusy else { return }; queue.reverseRemaining(); sortQueueItems() }
    func queueMove(from: Int, to: Int) { guard !queueBusy else { return }; queue.move(from: from, to: to); sortQueueItems() }
    func queueRemove(_ id: UUID) { guard !queueBusy else { return }; queue.remove(id); queueItems.removeAll { $0.id == id } }
    func endQueue() { guard !queueBusy else { return }; queue.end(); queueItems = []; pendingQueuePastes = 0 }
    private func sortQueueItems() { let map = Dictionary(uniqueKeysWithValues: queueItems.map { ($0.id, $0) }); queueItems = queue.items.compactMap { map[$0] } }

    func imageURL(_ item: ClipItem) -> URL? { item.previewPath.map { repository.resourceURL(for: $0) } }
    func resolvedFileURL(_ ref: FileReference) -> URL? { repository.resolvedFileURL(ref) }
    func showPreview(_ item: ClipItem? = nil) { if let item = item ?? primaryItem { windows?.showPreview(item) } }

    private func textPrompt(title: String, message: String = "", value: String = "", multiline: Bool = false) -> String? {
        let alert = NSAlert(); alert.messageText = title; alert.informativeText = message
        alert.addButton(withTitle: t("Save", "保存")); alert.addButton(withTitle: t("Cancel", "取消"))
        if multiline {
            let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 480, height: 260)); scroll.hasVerticalScroller = true
            let text = NSTextView(frame: scroll.bounds); text.isRichText = false; text.string = value
            text.font = NSFont.systemFont(ofSize: 14); text.isVerticallyResizable = true
            text.autoresizingMask = [.width]; text.textContainer?.widthTracksTextView = true
            scroll.documentView = text; alert.accessoryView = scroll
            alert.window.initialFirstResponder = text
            return alert.runModal() == .alertFirstButtonReturn ? text.string : nil
        }
        let field = NSTextField(string: value); field.frame = NSRect(x: 0, y: 0, width: 320, height: 26)
        alert.accessoryView = field; alert.window.initialFirstResponder = field
        return alert.runModal() == .alertFirstButtonReturn ? field.stringValue : nil
    }

    func newText() {
        guard let text = textPrompt(title: t("New text", "新建文本"), multiline: true), !text.isEmpty else { return }
        captured(.text(text))
    }
    func editItem(_ item: ClipItem) {
        guard let text = textPrompt(title: t("Edit a copy", "编辑副本"), message: t("Your original stays in history.", "原始内容会保留在历史记录中。"), value: item.text, multiline: item.kind != .color), !text.isEmpty else { return }
        var draft = ClipDraft.text(text, title: item.title)
        if item.kind == .link, let url = URL(string: text), ["http", "https"].contains(url.scheme?.lowercased() ?? "") { draft.kind = .link }
        if item.kind == .color {
            let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard clean.range(of: "^#[0-9a-fA-F]{6}$", options: .regularExpression) != nil else { errorMessage = t("Use a six-digit hex color, such as #4778F5.", "请输入六位十六进制颜色，例如 #4778F5。"); return }
            draft.kind = .color; draft.colorHex = clean
        }
        captured(draft)
    }
    func renameItem(_ item: ClipItem) {
        guard let title = textPrompt(title: t("Rename item", "重命名内容"), value: item.title), !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        perform { try await self.repository.updateTitle(id: item.id, title: title); await self.reload() }
    }

    func createBoard() {
        guard let name = textPrompt(title: t("New collection", "新建收藏夹")), !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        perform { _ = try await self.repository.createBoard(name: name, color: "#4778F5"); await self.reload() }
    }
    func renameBoard(_ board: Pinboard) {
        guard let name = textPrompt(title: t("Rename collection", "重命名收藏夹"), value: board.name), !name.isEmpty else { return }
        var changed = board; changed.name = name
        perform { try await self.repository.updateBoard(changed); await self.reload() }
    }
    func deleteBoard(_ board: Pinboard) {
        guard confirm(title: t("Delete collection?", "删除收藏夹？"), message: t("Its items stay in your history.", "其中的内容仍保留在历史记录中。")) else { return }
        perform {
            try await self.repository.deleteBoard(id: board.id)
            if self.selectedBoardID == board.id { self.selectedBoardID = nil }
            await self.reload()
        }
    }
    func moveBoard(_ board: Pinboard, delta: Int) {
        guard let index = boards.firstIndex(where: { $0.id == board.id }), boards.indices.contains(index + delta) else { return }
        var ordered = boards; ordered.swapAt(index, index + delta)
        perform {
            for (position, var value) in ordered.enumerated() { value.position = position; try await self.repository.updateBoard(value) }
            await self.reload()
        }
    }
    func setBoardColor(_ board: Pinboard, color: String) {
        var value = board; value.color = color
        perform { try await self.repository.updateBoard(value); await self.reload() }
    }
    func addToBoard(_ id: UUID) { addItemsToBoard(Array(selectedIDs), boardID: id) }
    func addItemsToBoard(_ ids: [UUID], boardID: UUID) {
        perform { try await self.repository.addToBoard(itemIDs: ids, boardID: boardID); await self.reload(); self.notice(self.t("Added to collection", "已加入收藏夹")) }
    }
    func removeFromCurrentBoard() {
        guard let boardID = selectedBoardID else { return }; let ids = Array(selectedIDs)
        perform { try await self.repository.removeFromBoard(itemIDs: ids, boardID: boardID); await self.reload() }
    }
    func reorderInBoard(_ ids: [UUID]) {
        guard let id = selectedBoardID else { return }
        perform { try await self.repository.reorderItems(boardID: id, itemIDs: ids); await self.reload() }
    }
    func moveItem(_ item: ClipItem, delta: Int) {
        guard selectedBoardID != nil, let index = items.firstIndex(where: { $0.id == item.id }), items.indices.contains(index + delta) else { return }
        var ids = items.map(\.id); ids.swapAt(index, index + delta); reorderInBoard(ids)
    }

    private func confirm(title: String, message: String) -> Bool {
        let alert = NSAlert(); alert.messageText = title; alert.informativeText = message
        alert.alertStyle = .warning; alert.addButton(withTitle: t("Continue", "继续")); alert.addButton(withTitle: t("Cancel", "取消"))
        return alert.runModal() == .alertFirstButtonReturn
    }
    func deleteSelected() {
        let ids = Array(selectedIDs); guard !ids.isEmpty else { return }
        guard confirm(title: t("Delete selected items?", "删除所选内容？"), message: t("This also removes them from collections.", "这些内容也会从收藏夹中移除。")) else { return }
        perform { try await self.repository.delete(ids: ids); self.selectedIDs = []; await self.reload() }
    }
    func requestHistoryCleanup(_ scope: HistoryCleanupScope) {
        guard !isBusy, !queueBusy else { return }
        let count = scope == .expired ? storageUsage?.expiredCount : storageUsage?.unpinnedCount
        let description = scope == .expired
            ? t("Remove expired history and compact the library?", "清理超过保留期限的历史并压缩资料库？")
            : t("Clear all history outside collections?", "清空所有未收藏的历史？")
        let amount = count.map { t("\($0) clips will be removed. ", "将删除 \($0) 条内容。") } ?? ""
        guard confirm(title: description, message: amount + t("Clips in collections and original files in Finder are kept. This cannot be undone.", "收藏内容和 Finder 中的原始文件会保留。此操作无法撤销。")) else { return }
        perform {
            let result = try await self.cleanHistory(scope: scope)
            let freed = self.storageSize(result.freedBytes)
            self.notice(self.t("Removed \(result.removedCount) clips · freed \(freed)", "已清理 \(result.removedCount) 条 · 释放 \(freed)"))
        }
    }

    @discardableResult
    func cleanHistory(scope: HistoryCleanupScope) async throws -> HistoryCleanupResult {
        let result = try await repository.cleanupHistory(scope: scope, retentionDays: settings.retentionDays)
        await reload()
        refreshStorageUsage()
        return result
    }

    func archiveSelectedFiles() {
        let files = selectedItems.filter { $0.kind == .file }
        perform {
            for item in files { try await self.repository.archiveFiles(itemID: item.id) }
            await self.reload(); self.notice(self.t("Files archived locally", "文件副本已归档到本机"))
        }
    }
    func relocateFile(_ item: ClipItem, file: FileReference) {
        let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = true; panel.allowsMultipleSelection = false
        panel.message = t("Locate \(file.name)", "重新定位 \(file.name)")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        perform { try await self.repository.relocateFile(itemID: item.id, fileID: file.id, url: url); await self.reload() }
    }
    func revealFile(_ file: FileReference) {
        guard let url = resolvedFileURL(file), FileManager.default.fileExists(atPath: url.path) else { errorMessage = t("The original file is missing.", "原文件已不存在。"); return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
    func openLink(_ item: ClipItem) {
        guard let url = URL(string: item.text.trimmingCharacters(in: .whitespacesAndNewlines)), ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") else { return }
        NSWorkspace.shared.open(url)
    }

    func copyOCR(_ item: ClipItem) {
        let generation = dataGeneration
        Task {
            do {
                guard !restoring, let current = try await repository.item(id: item.id) else {
                    throw MicaAppError.message(t("This clip is no longer available.", "这条内容已不可用。"))
                }
                guard generation == dataGeneration, !restoring, !Task.isCancelled else { return }
                if current.ocrText.isEmpty {
                    guard !isRecognizing(current.id) else { return }
                    try await repository.updateOCR(id: current.id, text: "", state: .pending)
                    guard generation == dataGeneration, !restoring, !Task.isCancelled else { return }
                    recognize(current)
                    await reload()
                    await resumePendingOCR()
                    notice(t("Text recognition queued", "已加入文字识别队列"))
                } else {
                    let result = pasteService.copy(records: [], plainText: current.ocrText)
                    handle(result); monitor?.markOwnWrite()
                    await recordUse([current.id], outcome: result, generation: generation)
                }
            } catch { if !Task.isCancelled { errorMessage = error.localizedDescription } }
        }
    }

    func rotateImage(_ item: ClipItem, imageIndex: Int? = nil) {
        let generation = dataGeneration
        perform {
            let originals = try await self.originalImageDatas(item)
            let selected: [Data]
            if let imageIndex {
                guard originals.indices.contains(imageIndex) else { throw MicaAppError.message(self.t("This image is no longer available.", "这张图片已不可用。")) }
                selected = [originals[imageIndex]]
            } else { selected = originals }
            let images = try await Task.detached(priority: .userInitiated) { () throws -> [Data] in
              try selected.map { original in
                guard let image = ClipboardImage.normalizedCGImage(from: original),
                      let context = CGContext(data: nil, width: image.height, height: image.width, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw MicaAppError.message("Unable to open image") }
                context.translateBy(x: CGFloat(image.height), y: 0); context.rotate(by: .pi / 2)
                context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
                guard let rotated = context.makeImage() else { throw MicaAppError.message("Unable to rotate image") }
                let output = NSMutableData()
                guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else { throw MicaAppError.message("Unable to encode image") }
                CGImageDestinationAddImage(destination, rotated, nil); guard CGImageDestinationFinalize(destination) else { throw MicaAppError.message("Unable to encode image") }
                return output as Data
              }
            }.value
            guard generation == self.dataGeneration, !self.restoring else { return }
            let preview = await Task.detached { images.first.flatMap { ClipboardImage.previewPNG(from: $0) } }.value
            guard generation == self.dataGeneration, !self.restoring else { return }
            let draft = ClipDraft(kind: .image, title: item.title, records: images.map { .init(representations: [.init(type: "public.png", data: $0)]) }, imageData: preview)
            self.captured(draft)
        }
    }

    func exportSelected() {
        let clips = selectedItems; guard !clips.isEmpty else { return }
        let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.canCreateDirectories = true
        panel.prompt = t("Export here", "导出到此处")
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        perform {
            for item in clips {
                let base = String(item.title.prefix(60)).components(separatedBy: CharacterSet(charactersIn: "/:\n\r")).joined(separator: "-")
                let name = base.isEmpty ? "FreePaste" : base
                if item.kind == .file {
                    for file in item.files {
                        guard let url = self.resolvedFileURL(file), FileManager.default.fileExists(atPath: url.path) else { throw MicaAppError.message(self.t("A file is missing.", "部分文件已失效。")) }
                        let target = Self.uniqueURL(in: folder, name: file.name)
                        try await Task.detached { try FileManager.default.copyItem(at: url, to: target) }.value
                    }
                } else if item.kind == .image {
                    _ = try await self.exportImages(id: item.id, to: folder, baseName: name)
                } else {
                    let records = try await self.repository.records(for: item.id)
                    let rich = records.first?.representations.first { $0.type == "public.rtf" } ?? records.first?.representations.first { $0.type == "public.html" }
                    let data = rich?.data ?? Data(item.text.utf8)
                    let ext = rich?.type == "public.rtf" ? ".rtf" : rich?.type == "public.html" ? ".html" : ".txt"
                    let target = Self.uniqueURL(in: folder, name: name + ext)
                    try await Task.detached { try data.write(to: target, options: .atomic) }.value
                }
            }
            self.notice(self.t("Export complete", "导出完成"))
        }
    }
    private static func uniqueURL(in folder: URL, name: String) -> URL {
        var name = (name as NSString).lastPathComponent.components(separatedBy: CharacterSet(charactersIn: "/:\n\r")).joined(separator: "-")
        if name.isEmpty || name == "." || name == ".." { name = "FreePaste" }
        var url = folder.appendingPathComponent(name), index = 2
        while FileManager.default.fileExists(atPath: url.path) {
            let original = folder.appendingPathComponent(name)
            url = folder.appendingPathComponent(original.deletingPathExtension().lastPathComponent + " \(index)").appendingPathExtension(original.pathExtension); index += 1
        }
        return url
    }
    func originalImageDatas(_ item: ClipItem) async throws -> [Data] {
        let records = try await repository.records(for: item.id)
        return try await imageData(in: records)
    }

    private func imageData(in records: [ClipboardRecord]) async throws -> [Data] {
        let result = await Task.detached(priority: .userInitiated) {
            var images: [Data] = []
            var invalidImage = false
            for record in records {
                if let data = ClipboardImage.originalData(in: [record]) { images.append(data) }
                else if record.representations.contains(where: {
                    UTType($0.type)?.conforms(to: .image) == true || $0.type.lowercased().hasPrefix("image/") || $0.type == "NeXT TIFF v4.0 pasteboard type"
                }) { invalidImage = true }
            }
            return (images, invalidImage)
        }.value
        guard !result.0.isEmpty, !result.1 else { throw MicaAppError.message(t("An original image is unavailable. Its thumbnail cannot replace the original.", "部分原始图片无法读取，缩略图不能替代原图。")) }
        return result.0
    }

    func originalImageData(_ item: ClipItem, imageIndex: Int = 0) async throws -> Data {
        let images = try await originalImageDatas(item)
        guard images.indices.contains(imageIndex) else { throw MicaAppError.message(t("This image is no longer available.", "这张图片已不可用。")) }
        return images[imageIndex]
    }

    @discardableResult
    func exportImages(id: UUID, to folder: URL, baseName: String? = nil) async throws -> [URL] {
        let generation = dataGeneration
        guard !restoring, let item = try await repository.item(id: id) else { throw RepositoryError.missingItem }
        let images = try await originalImageDatas(item)
        let proposed = baseName ?? (item.title.isEmpty ? "FreePaste" : String(item.title.prefix(60)))
        let sourceExtension = (proposed as NSString).pathExtension
        let name = UTType(filenameExtension: sourceExtension)?.conforms(to: .image) == true
            ? (proposed as NSString).deletingPathExtension : proposed
        var exported: [URL] = []
        for (index, data) in images.enumerated() {
            let png = await Task.detached(priority: .userInitiated) { ClipboardImage.fullResolutionPNG(from: data) }.value
            guard let png else { throw MicaAppError.message(t("Unable to export this image.", "无法导出这张图片。")) }
            guard generation == dataGeneration, !restoring, !Task.isCancelled else { throw CancellationError() }
            let suffix = images.count > 1 ? " \(index + 1)" : ""
            let target = Self.uniqueURL(in: folder, name: name + suffix + ".png")
            try await Task.detached { try png.write(to: target, options: .atomic) }.value
            exported.append(target)
        }
        return exported
    }

    func exportBackup() {
        let panel = NSSavePanel(); panel.nameFieldStringValue = "FreePaste-\(Date().formatted(.iso8601.year().month().day())).micabackup"; panel.canCreateDirectories = true
        panel.title = t("Back up your library", "备份资料库")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        perform {
            try await self.repository.saveSettings(self.settings)
            try await self.repository.exportBackup(to: url)
            self.notice(self.t("Backup saved", "备份已保存"))
        }
    }
    func restoreBackup() {
        guard !queueBusy else { notice(t("Wait for the current paste to finish.", "请等待当前粘贴完成。")); return }
        let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = true; panel.treatsFilePackagesAsDirectories = false
        panel.title = t("Restore a FreePaste backup", "恢复 FreePaste 备份")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard confirm(title: t("Replace this library?", "替换当前资料库？"), message: t("The backup is checked first. A rollback copy of your current library will be kept.", "会先校验备份，并保留当前资料库的回滚副本。")) else { return }
        perform {
            self.restoring = true; self.dataGeneration += 1
            self.recoveringOCR = false
            self.settingsTask?.cancel(); self.maintenance?.cancel(); self.storageTask?.cancel(); self.storageUsage = nil
            self.backgroundTasks.values.forEach { $0.cancel() }; self.activeOCR = []
            self.queue.end(); self.queueItems = []; self.pendingQueuePastes = 0
            self.monitor?.stop()
            defer {
                self.restoring = false; self.startMaintenance(); if !self.demoMode { self.monitor?.start() }
                Task { await self.resumePendingOCR() }
            }
            let rollback = try await self.repository.restoreBackup(from: url)
            _ = try await self.repository.consolidateDuplicates()
            self.settings = try await self.repository.loadSettings(); self.applyAppearance(); self.registerHotkeys()
            (NSApp.delegate as? AppDelegate)?.refreshMenus()
            self.savedRetention = self.settings.retentionDays
            self.monitor?.settings = self.settings; self.endQueue(); await self.reload()
            self.notice(self.t("Restored. Previous library: \(rollback.lastPathComponent)", "已恢复。原资料库：\(rollback.lastPathComponent)"))
        }
    }

    func requestReadAccess() { monitor?.settings = settings; monitor?.requestReadAccess() }
    func requestPastePermission() { pasteService.requestPermission(); refreshPasteDestination() }
    func completeOnboarding() {
        settings.hasCompletedOnboarding = true; isOnboarding = false; saveSettings()
        if !demoMode { monitor?.start() }
        windows?.closeOnboarding(); windows?.showLibrary()
    }
    func pause(minutes: Int?) {
        settings.isPaused = true; settings.pausedUntil = minutes.map { Date().addingTimeInterval(Double($0) * 60) }; saveSettings()
        notice(t("Clipboard recording paused", "剪贴板记录已暂停"))
    }
    func resume() { settings.isPaused = false; settings.pausedUntil = nil; saveSettings(); notice(t("Clipboard recording resumed", "剪贴板记录已恢复")) }
    func saveSettings() {
        guard !restoring else { return }
        let generation = dataGeneration
        monitor?.settings = settings; applyAppearance()
        (NSApp.delegate as? AppDelegate)?.refreshMenus()
        windows?.updateDrawerFrame()
        if !demoMode { registerHotkeys() }
        let value = settings
        settingsTask?.cancel()
        settingsTask = Task {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, generation == dataGeneration, !restoring else { return }
            do {
                try await repository.saveSettings(value)
                if value.retentionDays != savedRetention {
                    try await repository.prune(retentionDays: value.retentionDays)
                    savedRetention = value.retentionDays
                    await reload()
                }
            } catch { if !Task.isCancelled { errorMessage = error.localizedDescription } }
        }
    }
    private func applyAppearance() {
        switch settings.appearance {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: NSApp.appearance = nil
        }
    }
    private func registerHotkeys(fallback: [HotkeySetting] = []) {
        guard !isRecordingShortcut else { return }
        let shortcuts = [settings.drawerShortcut, settings.nextShortcut, settings.plainTextShortcut]
        guard shortcuts != registeredShortcuts else { return }
        let recovery = registeredShortcuts.isEmpty ? fallback : registeredShortcuts
        do {
            try installHotkeys(shortcuts)
            registeredShortcuts = shortcuts
        }
        catch {
            registeredShortcuts = []
            if recovery.count == 3 {
                settings.drawerShortcut = recovery[0]; settings.nextShortcut = recovery[1]; settings.plainTextShortcut = recovery[2]
                if (try? installHotkeys(recovery)) != nil { registeredShortcuts = recovery }
            } else if recovery.isEmpty {
                // An unavailable new binding must not disable the existing drawer
                // and queue shortcuts at startup.
                try? hotkeys.register(drawer: settings.drawerShortcut, next: settings.nextShortcut,
                                      onDrawer: { [weak self] in
                    guard let self, self.canDispatchShortcut else { return }
                    self.windows?.toggleDrawer()
                }, onNext: { [weak self] in
                    guard let self, self.canDispatchShortcut else { return }
                    self.rememberTarget(); self.pasteNext()
                })
            }
            errorMessage = t("Shortcut unavailable: ", "快捷键不可用：") + error.localizedDescription
        }
    }

    private func installHotkeys(_ shortcuts: [HotkeySetting]) throws {
        try hotkeys.register(drawer: shortcuts[0], next: shortcuts[1], plainText: shortcuts[2], onDrawer: { [weak self] in
            guard let self, self.canDispatchShortcut else { return }
            self.windows?.toggleDrawer()
        }, onNext: { [weak self] in
            guard let self, self.canDispatchShortcut else { return }
            self.rememberTarget(); self.pasteNext()
        }, onPlainText: { [weak self] in
            guard let self, self.canDispatchShortcut else { return }
            self.pasteClipboardAsPlainText()
        })
    }
    func setLoginItem(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            settings.launchAtLogin = SMAppService.mainApp.status == .enabled
            saveSettings()
            if enabled && !settings.launchAtLogin { SMAppService.openSystemSettingsLoginItems() }
        } catch { errorMessage = error.localizedDescription; settings.launchAtLogin = SMAppService.mainApp.status == .enabled }
    }
    func chooseExcludedApp() {
        let panel = NSOpenPanel(); panel.allowedContentTypes = [.applicationBundle]; panel.directoryURL = URL(fileURLWithPath: "/Applications"); panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            if let id = Bundle(url: url)?.bundleIdentifier, !settings.ignoredBundleIDs.contains(id) { settings.ignoredBundleIDs.append(id) }
        }
        saveSettings()
    }
    func removeExcludedApp(_ id: String) { settings.ignoredBundleIDs.removeAll { $0 == id }; saveSettings() }
}

enum MicaAppError: LocalizedError {
    case message(String)
    var errorDescription: String? { if case .message(let value) = self { value } else { nil } }
}

/// Carbon may deliver the final recorded key after its new shortcut is installed,
/// including after a conflict alert closes. Registration stays synchronous for
/// validation; command dispatch waits for a quiet interval after release/dismissal.
struct ShortcutDispatchGate {
    private(set) var allowsCommands = true
    private var quietSince: TimeInterval?
    static let settlingInterval: TimeInterval = 0.15

    mutating func suspend() { allowsCommands = false; quietSince = nil }

    mutating func advance(modifiersHeld: Bool, alertVisible: Bool, now: TimeInterval) {
        guard !allowsCommands else { return }
        guard !modifiersHeld, !alertVisible else { quietSince = nil; return }
        guard let quietSince else { self.quietSince = now; return }
        if now - quietSince >= Self.settlingInterval { allowsCommands = true; self.quietSince = nil }
    }
}
