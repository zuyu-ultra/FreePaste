import SwiftUI
import AppKit
import ImageIO
import MicaCore

struct ClipDetailView: View {
    @Bindable var model: AppModel
    let item: ClipItem
    @State private var infoExpanded = false
    @State private var savedImageInfo: String?
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(kindLabel(item.kind, model: model)).font(.system(size: 11, weight: .medium, design: .monospaced)).foregroundStyle(MicaStyle.secondary)
                Spacer(minLength: 4)
                Button { Task { await model.copyItem(id: item.id) } } label: { Label(model.t("Copy", "复制"), systemImage: "doc.on.doc") }
                    .buttonStyle(AccentCapsuleButtonStyle())
                Menu { ClipContextMenu(model: model, item: item) } label: { Image(systemName: "ellipsis").frame(width: 20, height: 24) }
                    .menuStyle(.borderlessButton).tint(MicaStyle.secondary).fixedSize().foregroundStyle(MicaStyle.secondary).help(model.t("More actions", "更多操作"))
            }.frame(height: 60).padding(.horizontal, 16)
            Rectangle().fill(MicaStyle.line).frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let title = customClipTitle(item) {
                        Text(title).font(.system(size: 16, weight: .medium)).tracking(-0.25).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    }
                    detailContent
                    if let savedImageInfo {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(savedImageInfo).font(.system(size: 10, design: .monospaced))
                            Label(model.t("Image content saved on this Mac", "图片内容已保存到本机"), systemImage: "internaldrive")
                                .font(.system(size: 10))
                        }.foregroundStyle(MicaStyle.muted)
                    }
                    HStack(alignment: .top, spacing: 8) {
                        SourceIcon(bundleID: item.sourceBundleID, size: 14).padding(.top, 1)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.sourceName).font(.system(size: 11, weight: .medium)).foregroundStyle(MicaStyle.secondary)
                            Text(item.copiedAt.formatted(date: .abbreviated, time: .shortened))
                                .font(.system(size: 10, design: .monospaced)).foregroundStyle(MicaStyle.muted)
                        }
                    }
                    if item.kind == .image { OCRSection(model: model, item: item) }
                    Rectangle().fill(MicaStyle.line).frame(height: 1)
                    DisclosureGroup(isExpanded: $infoExpanded) {
                        VStack(spacing: 12) {
                            meta(model.t("Size", "大小"), ByteCountFormatter.string(fromByteCount: item.byteCount, countStyle: .file))
                            if !item.text.isEmpty { meta(model.t("Characters", "字符数"), "\(item.text.count)") }
                            meta(model.t("First copied", "首次复制"), item.createdAt.formatted(date: .abbreviated, time: .shortened))
                        }.padding(.top, 12)
                    } label: { Text(model.t("Information", "信息")).font(.system(size: 12, weight: .medium)) }
                    if !item.boardIDs.isEmpty {
                        VStack(alignment: .leading, spacing: 9) {
                            Text(model.t("COLLECTIONS", "收藏夹")).font(.system(size: 10, weight: .medium, design: .monospaced)).tracking(0.4).foregroundStyle(MicaStyle.muted)
                            ForEach(model.boards.filter { item.boardIDs.contains($0.id) }) { board in
                                HStack(spacing: 7) { Circle().fill(MicaStyle.color(board.color)).frame(width: 6, height: 6); Text(board.name).font(.system(size: 12)) }
                            }
                        }
                    }
                    HStack(spacing: 14) {
                        Button { model.showPreview(item) } label: { Label(model.t("Preview", "预览"), systemImage: "arrow.up.left.and.arrow.down.right") }
                        Button { model.select(item); model.exportSelected() } label: { Label(item.kind == .image ? model.t("Export PNG…", "导出 PNG…") : model.t("Export…", "导出…"), systemImage: "square.and.arrow.up") }
                    }.font(.system(size: 11)).foregroundStyle(MicaStyle.secondary).buttonStyle(.plain)
                }.padding(.horizontal, 16).padding(.vertical, 18)
            }
        }.foregroundStyle(MicaStyle.text)
            .task(id: item.id) {
                savedImageInfo = nil
                guard item.kind == .image, item.files.isEmpty else { return }
                guard let images = try? await model.originalImageDatas(item), let first = images.first else { return }
                let dimensions = await Task.detached(priority: .utility) { ImageDimensions.read(first) }.value
                guard !Task.isCancelled, let dimensions else { return }
                let count = images.count > 1 ? model.t(" · \(images.count) images", " · \(images.count) 张") : ""
                savedImageInfo = "\(dimensions.width) × \(dimensions.height) px" + count
            }
    }
    @ViewBuilder private var detailContent: some View {
        switch item.kind {
        case .image:
            ClipThumbnail(url: model.imageURL(item), fit: .fit).frame(height: 260)
                .background(MicaStyle.canvas)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(MicaStyle.line, lineWidth: 1) }
                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .onTapGesture(count: 2) { Task { await model.pasteItem(id: item.id) } }
                .onTapGesture { model.showPreview(item) }
                .accessibilityLabel(model.t("Open full image preview", "打开完整图片预览"))
                .accessibilityAddTraits(.isButton).accessibilityAction { model.showPreview(item) }
                .accessibilityAction(named: model.t("Paste image", "粘贴图片")) { Task { await model.pasteItem(id: item.id) } }
                .help(model.t("Click to preview · Double-click to paste", "单击预览 · 双击粘贴"))
        case .color:
            VStack(alignment: .leading, spacing: 0) {
                Rectangle().fill(MicaStyle.color(item.colorHex ?? item.text)).frame(height: 164)
                HStack {
                    Text(item.colorHex ?? item.text).font(.system(size: 15, weight: .medium, design: .monospaced)).textSelection(.enabled)
                    Spacer()
                    Text("HEX").font(.system(size: 10, design: .monospaced)).foregroundStyle(MicaStyle.muted)
                }.padding(13).background(MicaStyle.canvas)
            }.clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(MicaStyle.line, lineWidth: 1) }
        case .file:
            FileReferencesView(model: model, item: item)
        case .link:
            VStack(alignment: .leading, spacing: 12) {
                if customClipTitle(item) == nil { Text(URL(string: item.text)?.host ?? model.t("Link", "链接")).font(.system(size: 16, weight: .medium)).tracking(-0.2) }
                Text(item.text).font(.system(size: 13)).lineSpacing(3).textSelection(.enabled).foregroundStyle(MicaStyle.secondary)
                Button { model.openLink(item) } label: { Label(model.t("Open Link", "打开链接"), systemImage: "arrow.up.right") }
                    .font(.system(size: 12, weight: .medium)).buttonStyle(.plain).padding(.top, 2)
            }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
                .background(MicaStyle.canvas, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(MicaStyle.line, lineWidth: 1) }
        default:
            ClipReadableText(model: model, item: item, fontSize: 14)
                .padding(14).background(MicaStyle.canvas, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(MicaStyle.line, lineWidth: 1) }
        }
    }
    private func meta(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(label).foregroundStyle(MicaStyle.secondary)
            Spacer(minLength: 0)
            Text(value).multilineTextAlignment(.trailing).textSelection(.enabled)
        }.font(.system(size: 10, design: .monospaced))
    }
}

@MainActor
private func customClipTitle(_ item: ClipItem) -> String? {
    let title = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
    let text = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !title.isEmpty, title != text, title != String(text.prefix(80)), title != String(text.prefix(100)) else { return nil }
    if item.kind == .file && title == item.files.map(\.name).joined(separator: ", ") { return nil }
    return title
}

private struct ClipReadableText: View {
    @Bindable var model: AppModel
    let item: ClipItem
    var fontSize: CGFloat = 14
    @State private var attributed: AttributedString?
    var body: some View {
        Group {
            if let attributed { Text(attributed) }
            else { Text(item.text).font(.system(size: fontSize)) }
        }
        .lineSpacing(4).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
        .task(id: item.id) {
            attributed = nil
            guard item.kind == .richText else { return }
            do {
                let records = try await model.repository.records(for: item.id)
                // RTF decoding is local; HTML remains the already-extracted plain
                // representation so previewing never requests remote resources.
                guard let data = records.flatMap(\.representations).first(where: { $0.type == "public.rtf" })?.data,
                      let richText = try? NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil), !Task.isCancelled else { return }
                attributed = AttributedString(richText)
            } catch { /* A readable plain representation remains available. */ }
        }
    }
}

struct FileReferencesView: View {
    @Bindable var model: AppModel
    let item: ClipItem
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            ForEach(item.files) { file in
                let available = model.resolvedFileURL(file) != nil
                HStack(alignment: .top, spacing: 11) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: file.originalPath)).resizable().frame(width: 34, height: 34).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(file.name).font(.system(size: 13, weight: .medium)).textSelection(.enabled)
                        Text(available ? URL(fileURLWithPath: file.originalPath).deletingLastPathComponent().path : model.t("Original file unavailable", "原文件不可用"))
                            .font(.system(size: 10, design: .monospaced)).foregroundStyle(available ? MicaStyle.muted : MicaStyle.accent).lineLimit(1).truncationMode(.middle)
                        if file.archivedPath != nil { Label(model.t("Archived copy", "已归档副本"), systemImage: "checkmark.circle").font(.system(size: 10, design: .monospaced)).foregroundStyle(MicaStyle.secondary) }
                        if available { Button(model.t("Show in Finder", "在 Finder 显示")) { model.revealFile(file) }.buttonStyle(.plain).font(.system(size: 11, weight: .medium)).padding(.top, 2) }
                        else { Button(model.t("Locate File…", "重新定位文件…")) { model.relocateFile(item, file: file) }.controlSize(.small) }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}

struct OCRSection: View {
    @Bindable var model: AppModel
    let item: ClipItem
    var expansion: Binding<Bool>? = nil
    @State private var localExpanded = false
    @State private var savedItem: ClipItem?
    private var current: ClipItem { model.items.first(where: { $0.id == item.id }) ?? savedItem ?? item }
    var body: some View {
        DisclosureGroup(isExpanded: expansion ?? $localExpanded) {
            VStack(alignment: .leading, spacing: 12) {
                switch current.ocrState {
                case .pending:
                    if model.isRecognizing(current.id) {
                        HStack(spacing: 8) { ProgressView().controlSize(.mini); Text(model.t("Recognizing on this Mac…", "正在本机识别…")) }.font(.system(size: 12)).foregroundStyle(MicaStyle.secondary)
                    } else {
                        Text(model.t("Waiting for text recognition", "等待文字识别")).font(.system(size: 12)).foregroundStyle(MicaStyle.secondary)
                        Button(model.t("Recognize Text", "识别文字")) { model.copyOCR(current) }.controlSize(.small)
                    }
                case .failed:
                    Text(model.t("Text recognition could not finish for this image.", "未能完成这张图片的文字识别。")).font(.system(size: 12)).foregroundStyle(MicaStyle.secondary)
                    Button(model.t("Try Again", "重试")) { model.copyOCR(current) }.controlSize(.small)
                default:
                    Text(current.ocrText.isEmpty ? model.t("No text found in this image.", "这张图片中没有识别到文字。") : current.ocrText)
                        .font(.system(size: 13)).lineSpacing(4).textSelection(.enabled)
                    if !current.ocrText.isEmpty {
                        Button { model.copyOCR(current) } label: { Label(model.t("Copy Text", "复制文字"), systemImage: "doc.on.doc") }.controlSize(.small)
                    }
                }
            }.padding(.top, 12).frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            HStack(spacing: 7) {
                Text(model.t("Recognized text", "识别文字")).font(.system(size: 12, weight: .medium))
                Spacer()
                if model.isRecognizing(current.id) { ProgressView().controlSize(.mini) }
                else if !current.ocrText.isEmpty { Text("\(current.ocrText.count)").font(.system(size: 10, design: .monospaced)).foregroundStyle(MicaStyle.muted) }
            }
        }
        .task(id: "\(item.id)-\(model.isRecognizing(item.id))") {
            savedItem = try? await model.repository.item(id: item.id)
        }
    }
}

struct PreviewView: View {
    @Bindable var model: AppModel
    let item: ClipItem
    @State private var zoom = 1.0
    @State private var gestureZoomStart: Double?
    @State private var originalImage: NSImage?
    @State private var imageFailure: String?
    @State private var ocrExpanded = false
    @State private var imageIndex = 0
    @State private var imageCount = 1
    @State private var copyFeedback: UUID?
    var body: some View {
        VStack(spacing: 0) {
            previewToolbar
            VStack(spacing: 0) {
                if item.kind == .image {
                    imageContent
                    Rectangle().fill(MicaStyle.line).frame(height: 1)
                    ScrollView {
                        OCRSection(model: model, item: item, expansion: $ocrExpanded)
                            .padding(.horizontal, 20).padding(.vertical, 14)
                    }.frame(height: ocrExpanded ? 180 : 47)
                } else {
                    ScrollView {
                        if item.kind == .file { FileReferencesView(model: model, item: item).padding(28) }
                        else {
                            VStack(alignment: .leading, spacing: 24) {
                                if item.kind == .color {
                                    Rectangle().fill(MicaStyle.color(item.colorHex ?? item.text)).frame(height: 220)
                                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                }
                                ClipReadableText(model: model, item: item, fontSize: 15)
                                if item.kind == .link {
                                    Button { model.openLink(item) } label: { Label(model.t("Open in Browser", "在浏览器中打开"), systemImage: "arrow.up.right") }
                                        .buttonStyle(.plain).font(.system(size: 12, weight: .medium))
                                }
                            }.padding(28)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(MicaStyle.card)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(MicaStyle.line, lineWidth: 1) }
            .padding(.horizontal, 8).padding(.bottom, 8)
        }.frame(minWidth: 520, minHeight: 400).foregroundStyle(MicaStyle.text).background(MicaStyle.canvas).tint(MicaStyle.accent)
            .micaErrorAlert(model)
            .onReceive(NotificationCenter.default.publisher(for: PreviewCommand.notificationName)) { notification in
                if let action = PreviewCommand.received(notification, for: model) { perform(action) }
            }
            .task(id: copyFeedback) {
                guard copyFeedback != nil else { return }
                try? await Task.sleep(for: .seconds(2))
                if !Task.isCancelled { copyFeedback = nil }
            }
            .task(id: "\(item.id)-\(imageIndex)") {
                guard item.kind == .image else { return }
                originalImage = nil; imageFailure = nil
                do {
                    let images = try await model.originalImageDatas(item)
                    guard !Task.isCancelled else { return }
                    imageCount = images.count
                    guard images.indices.contains(imageIndex) else { imageIndex = 0; return }
                    let data = images[imageIndex]
                    let decoded = await Task.detached(priority: .userInitiated) { () -> ImmutablePreviewImage? in
                        guard let image = ClipboardImage.normalizedCGImage(from: data) else { return nil }
                        return ImmutablePreviewImage(image: image)
                    }.value
                    guard !Task.isCancelled else { return }
                    if let decoded { originalImage = NSImage(cgImage: decoded.image, size: NSSize(width: decoded.image.width, height: decoded.image.height)) }
                    else { imageFailure = model.t("This image could not be opened.", "无法打开这张图片。") }
                } catch { if !Task.isCancelled { imageFailure = error.localizedDescription } }
            }
    }
    private var previewToolbar: some View {
      VStack(spacing: 0) {
        HStack(spacing: 10) {
            SourceIcon(bundleID: item.sourceBundleID, size: 25)
            VStack(alignment: .leading, spacing: 4) {
                Text(customClipTitle(item) ?? kindLabel(item.kind, model: model)).font(.system(size: 14, weight: .medium)).tracking(-0.2).lineLimit(1)
                Text(item.sourceName).font(.system(size: 10, design: .monospaced)).foregroundStyle(MicaStyle.muted).lineLimit(1)
            }
            Spacer(minLength: 12)
            if item.kind == .image {
                IconButton(symbol: "rotate.left", help: model.t("Rotate a copy", "旋转副本")) { model.rotateImage(item, imageIndex: imageIndex) }
                HStack(spacing: 7) {
                    Slider(value: $zoom, in: 0.5...3).frame(width: 80).tint(MicaStyle.secondary).accessibilityLabel(model.t("Image zoom", "图片缩放"))
                    Text("\(Int(zoom * 100))%").font(.system(size: 10, design: .monospaced)).foregroundStyle(MicaStyle.secondary).frame(width: 34)
                }.padding(.horizontal, 10).frame(height: 30)
                    .background(MicaStyle.card, in: Capsule())
                    .overlay { Capsule().strokeBorder(MicaStyle.line, lineWidth: 1) }
            }
            if item.kind != .image && item.kind != .file {
                IconButton(symbol: "square.and.pencil", help: model.t("Edit a Copy", "编辑副本")) { model.editItem(item) }
            }
            Button { perform(.copy(plain: false)) } label: { Label(copyFeedback == nil ? model.t("Copy", "复制") : model.t("Copied", "已复制"), systemImage: copyFeedback == nil ? "doc.on.doc" : "checkmark") }
                .buttonStyle(AccentCapsuleButtonStyle())
                .help(item.kind == .image ? model.t("Copy the current image", "复制当前图片") : model.t("Copy", "复制"))
        }.controlSize(.small).frame(height: 62).padding(.horizontal, 18)
        if item.kind == .image {
            HStack(spacing: 3) {
                if imageCount > 1 {
                    Button { imageIndex -= 1; copyFeedback = nil } label: { Image(systemName: "chevron.left").frame(width: 25, height: 25) }
                        .disabled(imageIndex == 0).accessibilityLabel(model.t("Previous image", "上一张图片"))
                    Text(model.t("\(imageIndex + 1) of \(imageCount)", "\(imageIndex + 1) / \(imageCount) 张"))
                        .font(.system(size: 10, design: .monospaced)).frame(minWidth: 52)
                    Button { imageIndex += 1; copyFeedback = nil } label: { Image(systemName: "chevron.right").frame(width: 25, height: 25) }
                        .disabled(imageIndex + 1 == imageCount).accessibilityLabel(model.t("Next image", "下一张图片"))
                } else if originalImage != nil, item.files.isEmpty {
                    Label(model.t("Saved on this Mac", "已保存到本机"), systemImage: "internaldrive")
                        .font(.system(size: 10)).foregroundStyle(MicaStyle.muted)
                }
                Spacer()
                if let originalImage {
                    Text("\(Int(originalImage.size.width)) × \(Int(originalImage.size.height)) px")
                        .font(.system(size: 10, design: .monospaced)).foregroundStyle(MicaStyle.muted)
                }
            }.frame(height: 25).buttonStyle(.plain).foregroundStyle(MicaStyle.secondary).padding(.horizontal, 18).padding(.bottom, 8)
        }
      }
    }
    private var imageContent: some View {
        GeometryReader { geo in
            ScrollView([.horizontal, .vertical]) {
                Group {
                    if let originalImage {
                        Image(nsImage: originalImage).resizable().aspectRatio(contentMode: .fit)
                            .contentShape(Rectangle())
                            .onTapGesture(count: 2) { perform(.paste(plain: false)) }
                            .accessibilityLabel(item.title)
                            .accessibilityAction(named: model.t("Paste image", "粘贴图片")) { perform(.paste(plain: false)) }
                            .help(model.t("Double-click to paste this image", "双击粘贴当前图片"))
                    }
                    else if let imageFailure {
                        VStack(spacing: 10) {
                            Image(systemName: "exclamationmark.triangle").font(.system(size: 25, weight: .regular))
                            Text(imageFailure).font(.system(size: 13)).multilineTextAlignment(.center)
                        }.foregroundStyle(MicaStyle.secondary).padding(24)
                    } else { ZStack { ClipThumbnail(url: model.imageURL(item), fit: .fit); ProgressView().controlSize(.small) } }
                }
                .frame(width: geo.size.width * zoom, height: geo.size.height * zoom)
                .frame(minWidth: geo.size.width, minHeight: geo.size.height)
            }.background(MicaStyle.raised.opacity(0.35))
                .gesture(MagnifyGesture().onChanged { value in
                    if gestureZoomStart == nil { gestureZoomStart = zoom }
                    zoom = min(3, max(0.5, (gestureZoomStart ?? zoom) * value.magnification))
                }.onEnded { _ in gestureZoomStart = nil })
        }
    }

    private func perform(_ action: PreviewCommand) {
        let displayedIndex = imageIndex
        Task {
            let result = await action.perform(in: model, item: item, imageIndex: displayedIndex)
            if case .copy = action, result == .copiedOnly { copyFeedback = UUID() }
        }
    }
}

struct AccentCapsuleButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Color.black.opacity(0.9))
            .padding(.horizontal, 13).frame(height: 29)
            .background(MicaStyle.accent.opacity(configuration.isPressed ? 0.8 : 1), in: Capsule())
            .overlay { Capsule().strokeBorder(Color.black.opacity(0.06), lineWidth: 1) }
    }
}

private struct ImmutablePreviewImage: @unchecked Sendable {
    let image: CGImage
}

private struct ImageDimensions: Sendable {
    let width: Int
    let height: Int

    static func read(_ data: Data) -> Self? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? NSNumber,
              let height = properties[kCGImagePropertyPixelHeight] as? NSNumber else { return nil }
        let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        return (5...8).contains(orientation)
            ? Self(width: height.intValue, height: width.intValue)
            : Self(width: width.intValue, height: height.intValue)
    }
}
