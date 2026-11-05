import AppKit
import MicaCore

extension AppModel {
    func seedDemoIfNeeded() async throws {
        guard try await repository.stats().itemCount == 0 else { return }
        settings.hasCompletedOnboarding = true
        settings.language = "zh-Hans"
        try await repository.saveSettings(settings)
        let studio = try await repository.createBoard(name: "设计灵感", color: "#6C7DEB")
        let work = try await repository.createBoard(name: "工作", color: "#439B85")
        _ = try await repository.createBoard(name: "日常", color: "#C09363")
        let examples: [(String, String, String, String, ClipKind)] = [
            ("把好想法留在手边", "做一个让人愿意每天打开的工具。\n\n细节应当安静，内容应当清晰。\n让复制、寻找和再次使用，自然地连接起来。", "备忘录", "com.apple.Notes", .text),
            ("Apple Human Interface Guidelines", "https://developer.apple.com/design/human-interface-guidelines", "Safari", "com.apple.Safari", .link),
            ("Warm ember", "#FC6B2D", "Figma", "com.figma.Desktop", .color),
            ("项目交接 · 本周待办", "01  确认最终设计稿\n02  整理组件与间距规范\n03  验证键盘与辅助功能\n04  准备发布说明", "Notion", "notion.id", .text),
            ("A quieter workspace", "Less, but better.\n\nKeep the things that matter.\nMake room for the next idea.", "备忘录", "com.apple.Notes", .text),
            ("SwiftUI · Observation", "@Observable\nfinal class Library {\n    var collections: [Collection] = []\n    var query = \"\"\n}", "Xcode", "com.apple.dt.Xcode", .text),
            ("Sage green", "#8FAEA2", "Figma", "com.figma.Desktop", .color),
            ("SF Symbols", "https://developer.apple.com/sf-symbols/", "Safari", "com.apple.Safari", .link),
            ("会议纪要", "让内容成为界面的主角。\n\n• 减少重复操作\n• 保留清晰的反馈\n• 每一个状态都有出口\n\n下次评审：周四下午", "备忘录", "com.apple.Notes", .text)
        ]
        var ids: [UUID] = []
        for (index, example) in examples.enumerated() {
            var draft = ClipDraft.text(example.1, title: example.0)
            draft.kind = example.4; draft.sourceName = example.2; draft.sourceBundleID = example.3
            draft.copiedAt = Date().addingTimeInterval(-Double(index * 480 + 30))
            if draft.kind == .color { draft.colorHex = example.1 }
            let item = try await repository.upsert(draft); ids.append(item.id)
        }
        let image = Self.makeDemoImage()
        let photo = try await repository.upsert(ClipDraft(kind: .image, title: "Quiet landscapes · 视觉方向", sourceBundleID: "com.apple.Safari", sourceName: "Safari", records: [.init(representations: [.init(type: "public.png", data: image)])], imageData: image, copiedAt: Date().addingTimeInterval(-720)))
        try await repository.updateOCR(id: photo.id, text: "MAKE SPACE FOR IDEAS Quiet landscapes", state: .complete)
        try await repository.addToBoard(itemIDs: [ids[0], ids[2], photo.id, ids[6]], boardID: studio.id)
        try await repository.addToBoard(itemIDs: [ids[3], ids[5]], boardID: work.id)
        let folder = repository.root.appendingPathComponent("demo-files", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let fileURL = folder.appendingPathComponent("FreePaste — Brand notes.txt")
        try "FreePaste\nA trace worth keeping.\n\nColor: #FC6B2D\nType: SF Pro\n".write(to: fileURL, atomically: true, encoding: .utf8)
        let reference = FileReference(originalPath: fileURL.path, name: fileURL.lastPathComponent, bookmark: try? fileURL.bookmarkData())
        _ = try await repository.upsert(ClipDraft(kind: .file, title: fileURL.lastPathComponent, text: fileURL.lastPathComponent, sourceBundleID: "com.apple.finder", sourceName: "Finder", records: [.init(representations: [.init(type: "public.file-url", data: Data(fileURL.absoluteString.utf8))])], files: [reference], copiedAt: Date().addingTimeInterval(-1200)))
    }

    private static func makeDemoImage() -> Data {
        let size = NSSize(width: 1000, height: 700)
        let image = NSImage(size: size)
        image.lockFocus()
        NSColor(calibratedRed: 0.91, green: 0.92, blue: 0.88, alpha: 1).setFill(); NSRect(origin: .zero, size: size).fill()
        NSColor(calibratedRed: 0.98, green: 0.96, blue: 0.88, alpha: 1).setFill()
        NSBezierPath(ovalIn: NSRect(x: 710, y: 430, width: 128, height: 128)).fill()
        let back = NSBezierPath(); back.move(to: .zero); back.line(to: NSPoint(x: 0, y: 250))
        back.curve(to: NSPoint(x: 1000, y: 320), controlPoint1: NSPoint(x: 380, y: 600), controlPoint2: NSPoint(x: 640, y: 90))
        back.line(to: NSPoint(x: 1000, y: 0)); back.close()
        NSColor(calibratedRed: 0.55, green: 0.67, blue: 0.60, alpha: 1).setFill(); back.fill()
        let front = NSBezierPath(); front.move(to: .zero); front.line(to: NSPoint(x: 0, y: 130))
        front.curve(to: NSPoint(x: 1000, y: 140), controlPoint1: NSPoint(x: 380, y: 60), controlPoint2: NSPoint(x: 620, y: 400))
        front.line(to: NSPoint(x: 1000, y: 0)); front.close()
        NSColor(calibratedRed: 0.31, green: 0.46, blue: 0.41, alpha: 1).setFill(); front.fill()
        let text = "MAKE SPACE\nFOR IDEAS" as NSString
        text.draw(at: NSPoint(x: 72, y: 455), withAttributes: [.font: NSFont.systemFont(ofSize: 46, weight: .semibold), .foregroundColor: NSColor(calibratedRed: 0.22, green: 0.34, blue: 0.29, alpha: 1)])
        image.unlockFocus()
        let bitmap = NSBitmapImageRep(data: image.tiffRepresentation!)!
        return bitmap.representation(using: .png, properties: [:])!
    }
}
