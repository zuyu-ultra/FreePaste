import AppKit
import XCTest
@testable import Mica
import MicaCore

private struct SysRNG {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
    mutating func int(_ bound: Int) -> Int { Int(next() % UInt64(max(1, bound))) }
    mutating func bool() -> Bool { (next() & 1) == 1 }
    mutating func pick<T>(_ a: [T]) -> T { a[int(a.count)] }
}

final class SystemPropertyTests: XCTestCase, @unchecked Sendable {

    // MARK: - 1. HTML Extraction: Single-Pass Non-Double-Unescaping & Script/Style Stripping (CE#3)
    func testProperty_PlainHTMLNoDoubleUnescapingAndScriptStripping() {
        // Explicit regression checks for CE#3
        XCTAssertEqual(ClipboardText.plainHTML("&amp;#65;"), "&#65;")
        XCTAssertEqual(ClipboardText.plainHTML("&amp;#x4e8c;"), "&#x4e8c;")
        XCTAssertEqual(ClipboardText.plainHTML("&amp;lt;script&amp;gt;"), "&lt;script&gt;")
        XCTAssertEqual(ClipboardText.plainHTML("&amp;amp;"), "&amp;")

        var rng = SysRNG(state: 0xFACE0001)
        let tokens = ["hello", "克莱因蓝", "&amp;#65;", "&amp;lt;", "&lt;", "&gt;", "&quot;", "&#39;", "&#x4e8c;", "&#66;", "<br>", "</p><p>", "<script>alert('bad')</script>", "<style>body{color:red}</style>"]
        for _ in 0..<200 {
            let html = "<div>" + (0..<(1 + rng.int(8))).map { _ in rng.pick(tokens) }.joined(separator: " ") + "</div>"
            let plain = ClipboardText.plainHTML(html)
            XCTAssertFalse(plain.contains("alert('bad')"), "Script content leaked in: \(plain)")
            XCTAssertFalse(plain.contains("color:red"), "Style content leaked in: \(plain)")
            if html.contains("&amp;#65;") && !html.contains("&#65;") {
                XCTAssertTrue(plain.contains("&#65;"), "Double-unescaping corrupted &amp;#65; in: \(plain)")
            }
        }
    }

    // MARK: - 2. BOM-less UTF-16LE & BOM UTF-16 Round-Trip (CE#4)
    func testProperty_DecodeUTF16RoundTrip() {
        var rng = SysRNG(state: 0xFACE0002)
        let chars = Array("Hello World 123 克莱因蓝剪贴板 🔥✨éñ")
        for _ in 0..<150 {
            let s = String((0..<(1 + rng.int(40))).map { _ in rng.pick(chars) })
            let leNoBOM = s.data(using: .utf16LittleEndian)!
            let leBOM = Data([0xFF, 0xFE]) + leNoBOM
            let beBOM = Data([0xFE, 0xFF]) + s.data(using: .utf16BigEndian)!
            XCTAssertEqual(ClipboardText.decodeUTF16(leNoBOM), s)
            XCTAssertEqual(ClipboardText.decodeUTF16(leBOM), s)
            XCTAssertEqual(ClipboardText.decodeUTF16(beBOM), s)
        }
    }

    // MARK: - 3. ColorHex Validity & Idempotence
    func testProperty_ColorHexValidityAndIdempotence() {
        var rng = SysRNG(state: 0xFACE0003)
        let hexChars = Array("0123456789abcdefABCDEF")
        for _ in 0..<200 {
            let len = rng.pick([3, 6, 8])
            let raw = "  #" + String((0..<len).map { _ in rng.pick(hexChars) }) + "\n"
            guard let norm = ClipboardSnapshot.colorHex(raw) else { return XCTFail("Valid hex rejected: \(raw)") }
            XCTAssertTrue(norm.count == 7 || norm.count == 9)
            XCTAssertEqual(norm, norm.uppercased())
            XCTAssertEqual(ClipboardSnapshot.colorHex(norm), norm, "colorHex must be idempotent")
        }
        for bad in ["", "#", "#1", "#12", "#1234", "#12345", "#1234567", "#123456789", "1426E8", "#GGGGGG", "#123 456"] {
            XCTAssertNil(ClipboardSnapshot.colorHex(bad), "Invalid hex accepted: \(bad)")
        }
    }

    // MARK: - 4. SearchPresentation Unicode Grapheme Safety, Monotonicity & Bounds
    func testProperty_SearchPresentationUnicodeSafetyAndBounds() {
        var rng = SysRNG(state: 0xFACE0004)
        let pieces = ["abc", "ABC", "e\u{0301}", "👨‍👩‍👧‍👦", "克莱因蓝", "FreePaste", "\n", "  ", "123", "⚡️"]
        for _ in 0..<200 {
            let text = (0..<(1 + rng.int(20))).map { _ in rng.pick(pieces) }.joined()
            let query = rng.pick(["a", "e", "e\u{0301}", "👨‍👩‍👧‍👦", "克莱", "freepaste", "  123  ", "", "   ", "zzz"])
            let ranges = SearchPresentation.matchRanges(in: text, query: query)
            var prevEnd = text.startIndex
            for r in ranges {
                XCTAssertLessThan(r.lowerBound, r.upperBound)
                XCTAssertGreaterThanOrEqual(r.lowerBound, prevEnd, "Overlapping or unsorted ranges")
                XCTAssertLessThanOrEqual(r.upperBound, text.endIndex)
                prevEnd = r.upperBound
            }
            let lim = 1 + rng.int(60)
            let snip = SearchPresentation.snippet(text, query: query, limit: lim, leadingContext: rng.int(20))
            XCTAssertLessThanOrEqual(snip.count, lim + 2, "Snippet exceeded limit + 2 ellipses")
        }
    }

    // MARK: - 5. Exhaustive Proof of PasteTargetPolicy Total Function (All 24 States)
    func testProperty_ExhaustivePasteTargetPolicyTotalFunction() {
        let selfPID: pid_t = 100
        let pids: [pid_t?] = [nil, selfPID, 200]
        let policies: [NSApplication.ActivationPolicy] = [.regular, .accessory, .prohibited]
        let captures: [PasteTargetPolicy.Capture] = [.explicit, .activation]
        var checked = 0
        for pid in pids {
            for policy in policies {
                for terminated in [false, true] {
                    for capture in captures {
                        let action = PasteTargetPolicy.action(processIdentifier: pid, currentProcessIdentifier: selfPID, activationPolicy: policy, isTerminated: terminated, capture: capture)
                        checked += 1
                        if pid == nil { XCTAssertEqual(action, capture == .activation ? .preserve : .clear) }
                        else if pid == selfPID { XCTAssertEqual(action, .preserve) }
                        else if terminated { XCTAssertEqual(action, .clear) }
                        else { XCTAssertEqual(action, (capture == .explicit || policy == .regular) ? .replace : .clear) }
                    }
                }
            }
        }
        XCTAssertEqual(checked, 36)
    }

    // MARK: - 6. PasteFeedback Truthfulness & Zero Bilingual Slash Leakage
    func testProperty_PasteFeedbackTruthfulnessAndNoBilingualLeakage() {
        let issues: [PasteDelivery.Issue?] = [nil, .cancelled, .noContent, .writeFailed, .unreadableClipboard, .noText, .clipboardChanged, .permission, .noTarget, .targetClosed, .activation, .focusChanged, .eventFailed, .preparation]
        let outcomes: [PasteOutcome] = [.sent, .copiedOnly, .failed("Could not open / 无法打开"), .failed("Plain detail")]
        let dests: [PasteDestination?] = [nil, PasteDestination(name: "Notes", bundleID: "com.apple.Notes", processIdentifier: 77)]

        for outcome in outcomes {
            for issue in issues {
                for version in [nil, 42] as [Int?] {
                    for current in [false, true] {
                        for dest in dests {
                            for isQueue in [false, true] {
                                for zh in [false, true] {
                                    let del = PasteDelivery(outcome: outcome, writtenVersion: version, issue: issue)
                                    let fb = PasteFeedback.make(delivery: del, clipboardIsCurrent: current, destination: dest, isQueue: isQueue, chinese: zh)
                                    if outcome == .sent {
                                        XCTAssertNil(fb, ".sent must never emit a fallback HUD")
                                        continue
                                    }
                                    guard let fb else { return XCTFail("Non-sent outcome must emit feedback") }
                                    let copied = version != nil && current
                                    XCTAssertEqual(fb.clipboardVersion, copied ? version : nil)
                                    XCTAssertFalse(fb.title.contains(" / "), "Bilingual slash leaked in title: \(fb.title)")
                                    XCTAssertFalse(fb.message.contains(" / "), "Bilingual slash leaked in message: \(fb.message)")
                                    if !copied {
                                        XCTAssertEqual(fb.kind, .warning)
                                        XCTAssertFalse(fb.message.contains("⌘V"), "Uncopied failure must not instruct ⌘V: \(fb.message)")
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - 7. DrawerLayout Geometric Bounds & NaN/Infinity Safety (CE#6)
    func testProperty_DrawerLayoutGeometricBoundsAndNonFiniteSafety() {
        var rng = SysRNG(state: 0xFACE0007)
        let heights: [CGFloat] = [.nan, .infinity, -.infinity, -500, 0, 100, 240, 320, 640, 9999]
        for i in 0..<250 {
            let screen = NSRect(x: CGFloat(rng.int(4000) - 2000), y: CGFloat(rng.int(2000) - 1000), width: CGFloat(rng.int(4000)), height: CGFloat(rng.int(2000)))
            let h = i < heights.count ? heights[i] : CGFloat(rng.int(1200) - 200)
            let frame = DrawerLayout.frame(on: screen, height: h)
            XCTAssertTrue(frame.origin.x.isFinite && frame.origin.y.isFinite && frame.width.isFinite && frame.height.isFinite)
            XCTAssertEqual(frame.minX, screen.minX)
            XCTAssertEqual(frame.minY, screen.minY)
            XCTAssertEqual(frame.width, screen.width)
            XCTAssertGreaterThanOrEqual(frame.height, 0)
            XCTAssertLessThanOrEqual(frame.height, min(640, max(0, screen.height - 40)))
        }
    }

    // MARK: - 8. HotkeyEventPolicy Monotonicity & NaN/Infinity Immunity (CE#7)
    func testProperty_HotkeyEventPolicyMonotonicityAndNonFiniteImmunity() {
        var rng = SysRNG(state: 0xFACE0008)
        var policy = HotkeyEventPolicy()
        for _ in 0..<300 {
            let prev = policy.acceptsEventsAfter
            let t: Double = switch rng.int(8) {
            case 0: .nan; case 1: .infinity; case 2: -.infinity; case 3: -100
            default: Double(rng.int(1000)) / 10.0
            }
            policy.discard(through: t)
            XCTAssertTrue(policy.acceptsEventsAfter.isFinite, "acceptsEventsAfter became non-finite!")
            XCTAssertGreaterThanOrEqual(policy.acceptsEventsAfter, prev, "acceptsEventsAfter decreased!")
            XCTAssertFalse(policy.accepts(occurredAt: .nan))
            XCTAssertFalse(policy.accepts(occurredAt: .infinity))
            XCTAssertFalse(policy.accepts(occurredAt: -.infinity))
            XCTAssertFalse(policy.accepts(occurredAt: policy.acceptsEventsAfter))
            XCTAssertTrue(policy.accepts(occurredAt: policy.acceptsEventsAfter + 0.001))
        }
    }

    // MARK: - 9. ShortcutDispatchGate Settling State Machine
    func testProperty_ShortcutDispatchGateSettlingStateMachine() {
        var rng = SysRNG(state: 0xFACE0009)
        var gate = ShortcutDispatchGate()
        var now = 10.0
        var quietStart: Double?
        for _ in 0..<300 {
            if rng.int(12) == 0 {
                gate.suspend(); quietStart = nil
                XCTAssertFalse(gate.allowsCommands)
                continue
            }
            now += Double(1 + rng.int(10)) * 0.03
            let mods = rng.int(4) == 0
            let alert = rng.int(5) == 0
            let wasAllowed = gate.allowsCommands
            gate.advance(modifiersHeld: mods, alertVisible: alert, now: now)
            if wasAllowed {
                XCTAssertTrue(gate.allowsCommands)
            } else if mods || alert {
                quietStart = nil
                XCTAssertFalse(gate.allowsCommands)
            } else if let qs = quietStart {
                XCTAssertEqual(gate.allowsCommands, now - qs >= ShortcutDispatchGate.settlingInterval)
            } else {
                quietStart = now
                XCTAssertFalse(gate.allowsCommands)
            }
        }
    }

    // MARK: - 10. AppModel Selection Anchor (CE#5), UniqueURL (CE#9) & 1-Minute Retention End-to-End
    @MainActor func testProperty_AppModelSelectionAnchorUniqueURLAndMinuteMaintenance() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("mica-sysprop-\(UUID().uuidString)")
        let exportDir = FileManager.default.temporaryDirectory.appendingPathComponent("mica-uniqueurl-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root); try? FileManager.default.removeItem(at: exportDir) }
        try FileManager.default.createDirectory(at: exportDir, withIntermediateDirectories: true)

        // CE#9: Extensionless collision must NOT leave a trailing dot
        let f1 = AppModel.uniqueURL(in: exportDir, name: "README")
        try Data("1".utf8).write(to: f1)
        let f2 = AppModel.uniqueURL(in: exportDir, name: "README")
        XCTAssertEqual(f2.lastPathComponent, "README 2", "Extensionless uniqueURL must not append trailing dot")
        XCTAssertEqual(AppModel.uniqueURL(in: exportDir, name: "..").lastPathComponent, "FreePaste")
        XCTAssertEqual(AppModel.uniqueURL(in: exportDir, name: "a:b/c\nd.txt").lastPathComponent, "c-d.txt")

        // CE#5: moveSelection updates selectionAnchor so Shift-click range starts at the moved item
        let model = try AppModel(root: root, demoMode: true)
        let clips = (0..<6).map { ClipItem(kind: .text, title: "Item \($0)") }
        model.items = clips
        model.select(clips[0])
        model.moveSelection(3) // now at clips[3]
        XCTAssertEqual(model.selectedIDs, [clips[3].id])
        model.select(clips[5], range: true)
        XCTAssertEqual(model.selectedIDs, Set([clips[3].id, clips[4].id, clips[5].id]), "Range selection must anchor at moved item, not stale clips[0]")

        // Minute-precision auto-delete (1 minute) + exact date/minute cleanup end-to-end
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var oldMin = ClipDraft.text("2 minutes old"); oldMin.copiedAt = now.addingTimeInterval(-120)
        var fresh = ClipDraft.text("30 seconds old"); fresh.copiedAt = now.addingTimeInterval(-30)
        var pinnedOld = ClipDraft.text("Pinned 5 min old"); pinnedOld.copiedAt = now.addingTimeInterval(-300)
        _ = try await model.repository.upsert(oldMin)
        let freshItem = try await model.repository.upsert(fresh)
        let pinnedItem = try await model.repository.upsert(pinnedOld)
        let board = try await model.repository.createBoard(name: "Pinned", color: "#1426E8")
        try await model.repository.addToBoard(itemIDs: [pinnedItem.id], boardID: board.id)

        model.settings.setRetention(minutes: 1)
        XCTAssertEqual(model.settings.effectiveRetentionMinutes, 1)
        let removed = try await model.runRetentionMaintenance(now: now)
        XCTAssertEqual(removed, 1)
        XCTAssertEqual(Set(model.items.map(\.id)), [freshItem.id, pinnedItem.id])

        // Exact date/minute manual cleanup removes 30-second-old clip while preserving pinned clip
        let cutoff = now.addingTimeInterval(-10)
        let count = await model.countUnpinned(olderThan: cutoff)
        XCTAssertEqual(count, 1)
        let manual = try await model.cleanHistory(scope: .olderThan(cutoff))
        XCTAssertEqual(manual.removedCount, 1)
        XCTAssertEqual(model.items.map(\.id), [pinnedItem.id])
    }

    // MARK: - 11. Multi-Term Highlighting, Compressed JPEG, Quick Pin & Default Plain Paste
    @MainActor func testProperty_MultiTermHighlightingCompressedJPEGAndQuickPin() async throws {
        // Multi-term highlighting finds non-adjacent terms in sorted non-overlapping order
        let text = "克莱因蓝 FreePaste 剪贴板设计"
        let ranges = SearchPresentation.matchRanges(in: text, query: "img: 设计 克莱")
        XCTAssertEqual(ranges.map { String(text[$0]) }, ["克莱", "设计"])

        // Compressed JPEG bounds dimensions and shrinks large PNG
        let png = try SystemTests.ocrFixture() // 1800x600 PNG
        let jpeg = try XCTUnwrap(ClipboardImage.compressedJPEG(from: png, maxPixelSize: 1200, quality: 0.78))
        let dim = try XCTUnwrap(ClipboardImage.dimensions(of: jpeg))
        XCTAssertLessThanOrEqual(max(dim.width, dim.height), 1200)
        XCTAssertEqual(ClipboardImage.typeIdentifier(for: jpeg), "public.jpeg")

        // Default plain paste setting round-trips and legacy JSON defaults to false
        let legacy = try JSONDecoder().decode(MicaSettings.self, from: Data("{}".utf8))
        XCTAssertFalse(legacy.defaultPlainPaste)
        var s = MicaSettings(); s.defaultPlainPaste = true
        let decoded = try JSONDecoder().decode(MicaSettings.self, from: try JSONEncoder().encode(s))
        XCTAssertTrue(decoded.defaultPlainPaste)

        // AppModel copyTransformed & toggleQuickPin work end-to-end on isolated pasteboard
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("mica-qp-\(UUID().uuidString)")
        let board = NSPasteboard(name: .init("mica-qp-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: root); board.releaseGlobally() }
        let model = try AppModel(root: root, demoMode: true, pasteboard: board)
        let color = try await model.repository.upsert(ClipDraft(kind: .color, title: "Klein", text: "#1426E8", records: ClipDraft.text("#1426E8").records, colorHex: "#1426E8"))
        model.items = try await model.repository.search(.init())
        model.select(color)
        let rgb = try XCTUnwrap(ClipTransform.actions(for: color).first(where: { $0.id == "color.rgb" }))
        model.copyTransformed(rgb)
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertEqual(board.string(forType: .string), "rgb(20, 38, 232)")

        // Quick pin auto-creates default collection and pins the clip
        model.toggleQuickPin()
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(model.boards.count, 1)
        XCTAssertEqual(model.items.first?.boardIDs.count, 1)

        // Inline settings toggle stays in main window & sidebar actions exit settings
        model.openSettings(); XCTAssertTrue(model.showingSettings)
        model.selectHistory(); XCTAssertFalse(model.showingSettings)
        model.openSettings(); XCTAssertTrue(model.showingSettings)
        model.selectFavorites(); XCTAssertFalse(model.showingSettings)

        // cleanHistory(.everything) removes even the pinned clip cleanly
        let wiped = try await model.cleanHistory(scope: .everything)
        XCTAssertEqual(wiped.removedCount, 1)
        XCTAssertTrue(model.items.isEmpty)
        XCTAssertEqual(model.totalCount, 0)
        await model.shutdown()
    }

    // MARK: - 12. Per-App Drawer Card Background Tint Determinism, Distinctness & Icon Extraction
    func testProperty_AppTintColorDeterminismDistinctnessAndIconExtraction() {
        // Major apps must resolve deterministically, case-insensitively, and pairwise distinctly
        let commonApps: [(String, String)] = [
            ("com.apple.Safari", "Safari"),
            ("com.apple.Notes", "备忘录"),
            ("com.tencent.xinWeChat", "微信"),
            ("com.figma.Desktop", "Figma"),
            ("com.apple.dt.Xcode", "Xcode"),
            ("com.apple.finder", "Finder"),
            ("com.google.Chrome", "Google Chrome"),
            ("notion.id", "Notion"),
            ("com.apple.Terminal", "终端"),
            ("com.tinyspeck.slackmacgap", "Slack"),
            ("local.joey.mica", "FreePaste"),
            ("org.mozilla.firefox", "Firefox"),
            ("com.microsoft.VSCode", "Code"),
            ("com.todesktop.230313mzl4w4u92", "Cursor")
        ]
        var seen = Set<UInt32>()
        for (bid, name) in commonApps {
            var iconQueried = false
            let h1 = AppTintColor.resolveHex(bundleID: bid, name: name) { iconQueried = true; return nil }
            let h2 = AppTintColor.resolveHex(bundleID: "  \(bid.uppercased())  ", name: name)
            XCTAssertFalse(iconQueried, "Curated bundleID \(bid) should not need bitmap icon extraction")
            XCTAssertEqual(h1, h2)
            XCTAssertTrue(seen.insert(h1).inserted, "Expected distinct tint for \(bid) (\(name)), collided with \(String(format: "#%06X", h1))")
        }

        // Empty bundleID falls back to localized app name mapping
        XCTAssertEqual(AppTintColor.resolveHex(bundleID: "", name: "备忘录"), AppTintColor.resolveHex(bundleID: "com.apple.Notes", name: "Notes"))
        XCTAssertEqual(AppTintColor.resolveHex(bundleID: "", name: "微信"), AppTintColor.resolveHex(bundleID: "com.tencent.xinWeChat", name: "WeChat"))
        XCTAssertEqual(AppTintColor.resolveHex(bundleID: "", name: ""), AppTintColor.fallbackHex)

        // Random unknown bundleIDs are deterministic and always map into the curated palette
        var rng = SysRNG(state: 0xFACE0012)
        let alphabet = Array("abcdefghijklmnopqrstuvwxyz0123456789.-")
        var paletteHits = Set<UInt32>()
        for _ in 0..<200 {
            let bid = "com.unknown." + String((0..<(4 + rng.int(12))).map { _ in rng.pick(alphabet) })
            let h1 = AppTintColor.resolveHex(bundleID: bid, name: "Unknown")
            let h2 = AppTintColor.resolveHex(bundleID: bid.uppercased(), name: "Unknown")
            XCTAssertEqual(h1, h2)
            XCTAssertTrue(AppTintColor.palette.contains(h1))
            paletteHits.insert(h1)
        }
        XCTAssertEqual(paletteHits.count, AppTintColor.palette.count, "FNV-1a hash should spread across the full palette")

        // Dominant chromatic color extraction on synthetic icons
        func solidImage(r: UInt8, g: UInt8, b: UInt8, a: UInt8) -> NSImage {
            let dim = 16
            var buf = [UInt8](repeating: 0, count: dim * dim * 4)
            for i in 0..<(dim * dim) { buf[i * 4] = r; buf[i * 4 + 1] = g; buf[i * 4 + 2] = b; buf[i * 4 + 3] = a }
            let cs = CGColorSpace(name: CGColorSpace.sRGB)!
            let ctx = CGContext(data: &buf, width: dim, height: dim, bitsPerComponent: 8, bytesPerRow: dim * 4, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            return NSImage(cgImage: ctx.makeImage()!, size: NSSize(width: dim, height: dim))
        }
        let redHex = AppTintColor.dominantHex(from: solidImage(r: 230, g: 30, b: 30, a: 255))
        XCTAssertNotNil(redHex)
        if let redHex { XCTAssertGreaterThan((redHex >> 16) & 255, ((redHex >> 8) & 255) + 100) }

        let greenHex = AppTintColor.dominantHex(from: solidImage(r: 20, g: 210, b: 70, a: 255))
        XCTAssertNotNil(greenHex)
        if let greenHex { XCTAssertGreaterThan((greenHex >> 8) & 255, ((greenHex >> 16) & 255) + 100) }

        XCTAssertNil(AppTintColor.dominantHex(from: solidImage(r: 128, g: 128, b: 128, a: 255)), "Neutral gray icon should fall back to palette")
        XCTAssertNil(AppTintColor.dominantHex(from: solidImage(r: 255, g: 255, b: 255, a: 255)), "Pure white icon should fall back to palette")
        XCTAssertNil(AppTintColor.dominantHex(from: solidImage(r: 0, g: 0, b: 0, a: 0)), "Transparent icon should fall back to palette")

        // Uncurated app uses icon dominant color when available
        let resolvedFromIcon = AppTintColor.resolveHex(bundleID: "com.custom.chromatic", name: "Chromatic") { solidImage(r: 20, g: 210, b: 70, a: 255) }
        XCTAssertEqual(resolvedFromIcon, greenHex)
    }
}
