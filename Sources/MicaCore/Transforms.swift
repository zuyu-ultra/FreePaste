import Foundation

public struct ClipTransformAction: Identifiable, Equatable, Sendable {
    public let id, titleEN, titleZH, symbol, result: String
    public let isSmart: Bool
    public init(id: String, titleEN: String, titleZH: String, symbol: String, result: String, isSmart: Bool = false) {
        self.id = id; self.titleEN = titleEN; self.titleZH = titleZH; self.symbol = symbol; self.result = result; self.isSmart = isSmart
    }
}

/// Pure, local-only content transformations for colors, JSON, timestamps, URLs, Base64 & text cleanup.
public enum ClipTransform {
    public struct RGBA: Equatable, Sendable { public let r, g, b, a: UInt8 }

    public static func parseHexColor(_ raw: String) -> RGBA? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard s.hasPrefix("#") else { return nil }
        let hex = String(s.dropFirst())
        guard hex.allSatisfy(\.isHexDigit) else { return nil }
        let expanded: String
        switch hex.count {
        case 3: expanded = hex.flatMap { [$0, $0] }.map(String.init).joined() + "FF"
        case 6: expanded = hex + "FF"
        case 8: expanded = hex
        default: return nil
        }
        guard let v = UInt32(expanded, radix: 16) else { return nil }
        return RGBA(r: UInt8((v >> 24) & 0xFF), g: UInt8((v >> 16) & 0xFF), b: UInt8((v >> 8) & 0xFF), a: UInt8(v & 0xFF))
    }

    public static func colorFormats(for raw: String) -> [ClipTransformAction] {
        guard let c = parseHexColor(raw) else { return [] }
        let hex = c.a == 255 ? String(format: "#%02X%02X%02X", c.r, c.g, c.b) : String(format: "#%02X%02X%02X%02X", c.r, c.g, c.b, c.a)
        let rf = Double(c.r) / 255, gf = Double(c.g) / 255, bf = Double(c.b) / 255, af = Double(c.a) / 255
        let rgb = c.a == 255 ? "rgb(\(c.r), \(c.g), \(c.b))" : String(format: "rgba(%d, %d, %d, %.2f)", c.r, c.g, c.b, af)
        let hi = max(rf, gf, bf), lo = min(rf, gf, bf), d = hi - lo, l = (hi + lo) / 2
        let sat = d == 0 ? 0 : d / (1 - abs(2 * l - 1))
        let hueDeg: Double = d == 0 ? 0 : {
            let h = hi == rf ? ((gf - bf) / d).truncatingRemainder(dividingBy: 6) : hi == gf ? ((bf - rf) / d) + 2 : ((rf - gf) / d) + 4
            let deg = h * 60; return deg < 0 ? deg + 360 : deg
        }()
        let hI = Int(hueDeg.rounded()) % 360, sI = Int((sat * 100).rounded()), lI = Int((l * 100).rounded())
        let hsl = c.a == 255 ? "hsl(\(hI), \(sI)%, \(lI)%)" : String(format: "hsla(%d, %d%%, %d%%, %.2f)", hI, sI, lI, af)
        let swiftUI = c.a == 255
            ? String(format: "Color(red: %.3f, green: %.3f, blue: %.3f)", rf, gf, bf)
            : String(format: "Color(red: %.3f, green: %.3f, blue: %.3f, opacity: %.2f)", rf, gf, bf, af)
        return [
            .init(id: "color.hex", titleEN: "HEX", titleZH: "HEX", symbol: "number", result: hex, isSmart: true),
            .init(id: "color.rgb", titleEN: "RGB", titleZH: "RGB", symbol: "paintpalette", result: rgb, isSmart: true),
            .init(id: "color.hsl", titleEN: "HSL", titleZH: "HSL", symbol: "dial.medium", result: hsl, isSmart: true),
            .init(id: "color.swiftui", titleEN: "SwiftUI", titleZH: "SwiftUI", symbol: "swift", result: swiftUI, isSmart: true),
            .init(id: "color.css", titleEN: "CSS Var", titleZH: "CSS 变量", symbol: "chevron.left.forwardslash.chevron.right", result: "--color-accent: \(hex);", isSmart: false)
        ]
    }

    public static func formatJSON(_ raw: String, pretty: Bool) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (trimmed.hasPrefix("{") && trimmed.hasSuffix("}")) || (trimmed.hasPrefix("[") && trimmed.hasSuffix("]")),
              let data = trimmed.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) else { return nil }
        var opts: JSONSerialization.WritingOptions = [.sortedKeys, .withoutEscapingSlashes]
        if pretty { opts.insert(.prettyPrinted) }
        guard let out = try? JSONSerialization.data(withJSONObject: obj, options: opts) else { return nil }
        return String(data: out, encoding: .utf8)
    }

    public static func decodeUnixTimestamp(_ raw: String, timeZone: TimeZone = .current) -> (local: String, iso: String)? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (s.count == 10 || s.count == 13), s.allSatisfy(\.isASCII), let val = Int64(s) else { return nil }
        let seconds = s.count == 13 ? Double(val) / 1000.0 : Double(val)
        guard seconds >= 0 && seconds <= 7_258_118_400 else { return nil } // 1970 .. 2200
        let date = Date(timeIntervalSince1970: seconds)
        let df = DateFormatter(); df.locale = Locale(identifier: "en_US_POSIX"); df.timeZone = timeZone; df.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let iso = ISO8601DateFormatter(); iso.formatOptions = s.count == 13 ? [.withInternetDateTime, .withFractionalSeconds] : [.withInternetDateTime]
        return (df.string(from: date), iso.string(from: date))
    }

    public static func decodeBase64UTF8(_ raw: String) -> String? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard s.count >= 8, s.count <= 65_536, s.count.isMultiple(of: 4),
              s.range(of: "^[A-Za-z0-9+/]+={0,2}$", options: .regularExpression) != nil,
              let data = Data(base64Encoded: s), !data.isEmpty,
              let decoded = String(data: data, encoding: .utf8), decoded != s,
              decoded.unicodeScalars.allSatisfy({ $0.value >= 0x20 || $0 == "\n" || $0 == "\r" || $0 == "\t" }) else { return nil }
        return decoded
    }

    public static func actions(for item: ClipItem) -> [ClipTransformAction] {
        if item.kind == .color { return colorFormats(for: item.colorHex ?? item.text) }
        guard item.kind == .text || item.kind == .richText || item.kind == .link else { return [] }
        let raw = item.text, trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        var out: [ClipTransformAction] = []

        if let pretty = formatJSON(trimmed, pretty: true), pretty != raw {
            out.append(.init(id: "json.pretty", titleEN: "Format JSON", titleZH: "格式化 JSON", symbol: "curlybraces", result: pretty, isSmart: true))
        }
        if let mini = formatJSON(trimmed, pretty: false), mini != raw {
            out.append(.init(id: "json.minify", titleEN: "Minify JSON", titleZH: "压缩 JSON", symbol: "arrow.down.right.and.arrow.up.left", result: mini, isSmart: true))
        }
        if let ts = decodeUnixTimestamp(trimmed) {
            out.append(.init(id: "ts.local", titleEN: ts.local, titleZH: ts.local, symbol: "clock", result: ts.local, isSmart: true))
            out.append(.init(id: "ts.iso", titleEN: "ISO 8601", titleZH: "ISO 8601", symbol: "calendar", result: ts.iso, isSmart: true))
        } else if let isoDate = ISO8601DateFormatter().date(from: trimmed) {
            let secs = String(Int64(isoDate.timeIntervalSince1970))
            out.append(.init(id: "iso.unix", titleEN: "Unix: \(secs)", titleZH: "时间戳: \(secs)", symbol: "number.circle", result: secs, isSmart: true))
        }
        if trimmed.range(of: "%[0-9A-Fa-f]{2}", options: .regularExpression) != nil, let dec = trimmed.removingPercentEncoding, dec != trimmed {
            out.append(.init(id: "url.decode", titleEN: "URL Decode", titleZH: "URL 解码", symbol: "link", result: dec, isSmart: true))
        }
        if let b64 = decodeBase64UTF8(trimmed) {
            out.append(.init(id: "b64.decode", titleEN: "Decode Base64", titleZH: "Base64 解码", symbol: "lock.open", result: b64, isSmart: true))
        }

        // General text utilities (only shown when output actually changes)
        let cleanedLines = raw.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let cleaned = cleanedLines.joined(separator: "\n")
        if cleaned != raw && !cleaned.isEmpty {
            out.append(.init(id: "text.clean", titleEN: "Trim & Clean Blank Lines", titleZH: "清理空格与空行", symbol: "text.alignleft", result: cleaned))
        }
        if cleanedLines.count > 1 {
            let single = cleanedLines.joined(separator: " ")
            out.append(.init(id: "text.singleline", titleEN: "Join into Single Line", titleZH: "合并为单行", symbol: "arrow.right.to.line", result: single))
            var seen = Set<String>(); let dedup = cleanedLines.filter { seen.insert($0).inserted }.joined(separator: "\n")
            if dedup != cleaned { out.append(.init(id: "text.dedup", titleEN: "Deduplicate Lines", titleZH: "去除重复行", symbol: "line.3.horizontal.decrease", result: dedup)) }
        }
        if let enc = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed), enc != trimmed, trimmed.count <= 4096 {
            out.append(.init(id: "url.encode", titleEN: "URL Encode", titleZH: "URL 编码", symbol: "percent", result: enc))
        }
        if raw.utf8.count <= 65_536 {
            out.append(.init(id: "b64.encode", titleEN: "Encode Base64", titleZH: "Base64 编码", symbol: "lock", result: Data(raw.utf8).base64EncodedString()))
        }
        let upper = raw.uppercased(), lower = raw.lowercased()
        if upper != raw { out.append(.init(id: "text.upper", titleEN: "UPPERCASE", titleZH: "转为大写", symbol: "textformat.size.larger", result: upper)) }
        if lower != raw { out.append(.init(id: "text.lower", titleEN: "lowercase", titleZH: "转为小写", symbol: "textformat.size.smaller", result: lower)) }
        return out
    }
}
