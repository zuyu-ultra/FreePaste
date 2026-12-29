import AppKit
import MicaCore

extension AppModel {
    func seedDemoIfNeeded() async throws {
        guard try await repository.stats().itemCount == 0 else { return }
        settings.hasCompletedOnboarding = true; settings.language = "zh-Hans"; try await repository.saveSettings(settings)
        let studio = try await repository.createBoard(name: "设计灵感", color: "#1426E8")
        let work = try await repository.createBoard(name: "工作", color: "#0F8A6E")
        _ = try await repository.createBoard(name: "日常", color: "#4F56D9")
        let examples: [(String, String, String, String, ClipKind)] = [
            ("把好想法留在手边", "做一个让人愿意每天打开的工具。\n\n细节应当安静，内容应当清晰。\n让复制、寻找和再次使用，自然地连接起来。", "备忘录", "com.apple.Notes", .text),
            ("Apple Human Interface Guidelines", "https://developer.apple.com/design/human-interface-guidelines", "Safari", "com.apple.Safari", .link),
            ("Klein Blue", "#1426E8", "Figma", "com.figma.Desktop", .color),
            ("项目交接 · 本周待办", "01  确认最终设计稿\n02  整理组件与间距规范\n03  验证键盘与辅助功能\n04  准备发布说明", "Notion", "notion.id", .text),
            ("A quieter workspace", "Less, but better.\n\nKeep the things that matter.\nMake room for the next idea.", "备忘录", "com.apple.Notes", .text),
            ("SwiftUI · Observation", "@Observable\nfinal class Library {\n    var collections: [Collection] = []\n    var query = \"\"\n}", "Xcode", "com.apple.dt.Xcode", .text),
            ("Ice Cyan", "#8CECFF", "Figma", "com.figma.Desktop", .color),
            ("SF Symbols", "https://developer.apple.com/sf-symbols/", "Safari", "com.apple.Safari", .link),
            ("会议纪要", "让内容成为界面的主角。\n\n• 减少重复操作\n• 保留清晰的反馈\n• 每一个状态都有出口\n\n下次评审：周四下午", "备忘录", "com.apple.Notes", .text)
        ]
        var ids: [UUID] = []
        for (i, ex) in examples.enumerated() {
            var d = ClipDraft.text(ex.1, title: ex.0); d.kind = ex.4; d.sourceName = ex.2; d.sourceBundleID = ex.3; d.copiedAt = Date().addingTimeInterval(-Double(i * 480 + 30))
            if d.kind == .color { d.colorHex = ex.1 }; ids.append((try await repository.upsert(d)).id)
        }
        let img = Self.makeDemoImage()
        let photo = try await repository.upsert(ClipDraft(kind: .image, title: "Quiet landscapes · 视觉方向", sourceBundleID: "com.apple.Safari", sourceName: "Safari", records: [.init(representations: [.init(type: "public.png", data: img)])], imageData: img, copiedAt: Date().addingTimeInterval(-720)))
        try await repository.updateOCR(id: photo.id, text: "MAKE SPACE FOR IDEAS Quiet landscapes", state: .complete)
        try await repository.addToBoard(itemIDs: [ids[0], ids[2], photo.id, ids[6]], boardID: studio.id)
        try await repository.addToBoard(itemIDs: [ids[3], ids[5]], boardID: work.id)
        let folder = repository.root.appendingPathComponent("demo-files", isDirectory: true); try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let fileURL = folder.appendingPathComponent("FreePaste — Brand notes.txt")
        try "FreePaste\nA trace worth keeping.\n\nColor: #1426E8\nType: SF Pro\n".write(to: fileURL, atomically: true, encoding: .utf8)
        _ = try await repository.upsert(ClipDraft(kind: .file, title: fileURL.lastPathComponent, text: fileURL.lastPathComponent, sourceBundleID: "com.apple.finder", sourceName: "Finder", records: [.init(representations: [.init(type: "public.file-url", data: Data(fileURL.absoluteString.utf8))])], files: [.init(originalPath: fileURL.path, name: fileURL.lastPathComponent, bookmark: try? fileURL.bookmarkData())], copiedAt: Date().addingTimeInterval(-1200)))
    }
    private static func makeDemoImage() -> Data {
        let size = NSSize(width: 1000, height: 700), img = NSImage(size: size); img.lockFocus()
        NSColor(srgbRed: 0.067, green: 0.098, blue: 0.918, alpha: 1).setFill(); NSRect(origin: .zero, size: size).fill()
        NSColor(srgbRed: 0.549, green: 0.925, blue: 1.0, alpha: 0.22).setStroke()
        for r in [240.0, 340.0, 440.0] { let p = NSBezierPath(ovalIn: NSRect(x: 620 - r, y: 350 - r, width: r * 2, height: r * 2)); p.lineWidth = 1.5; p.stroke() }
        ("MAKE SPACE\nFOR IDEAS" as NSString).draw(at: NSPoint(x: 72, y: 455), withAttributes: [.font: NSFont.systemFont(ofSize: 48, weight: .semibold), .foregroundColor: NSColor(srgbRed: 0.933, green: 0.957, blue: 1.0, alpha: 0.95)])
        img.unlockFocus(); return NSBitmapImageRep(data: img.tiffRepresentation!)!.representation(using: .png, properties: [:])!
    }
}
