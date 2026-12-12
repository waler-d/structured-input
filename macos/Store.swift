import AppKit
import ImageIO

struct Problem: LocalizedError {
    let message: String
    init(_ text: String) { message = text }
    var errorDescription: String? { message }
}

final class Store {
    let root: URL
    let fm = FileManager.default
    var config: [String: Any] = [
        "auto_send": true, "stay_after_send": true, "restore_clipboard": true,
        "text_format": "compact", "image_mode": "paste", "image_max_side": 1280,
        "image_paste_delay": 0.8, "image_send_wait": 1.5, "preamble": "",
        "tags": ["目标", "背景", "现状", "约束", "问题", "验收"],
        "use_skill": false, "skill_marker": "【结构化输入】"
    ]
    var saved: URL { root.appendingPathComponent("保存的导图") }
    var history: URL { root.appendingPathComponent("history") }
    var images: URL { root.appendingPathComponent("images") }
    var settings: URL { root.appendingPathComponent("config.json") }
    var draft: URL { root.appendingPathComponent("draft.json") }
    var stamp: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: Date())
    }

    init(testing: Bool) throws {
        root = testing ? FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            : try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                         appropriateFor: nil, create: true).appendingPathComponent("StructuredInput")
        for url in [root, saved, history, images] {
            try fm.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        if fm.fileExists(atPath: settings.path) {
            let json = try JSONSerialization.jsonObject(with: Data(contentsOf: settings))
            guard let extra = json as? [String: Any] else { throw Problem("config.json 应为 JSON 对象") }
            config.merge(extra) { _, value in value }
        } else {
            try JSONSerialization.data(withJSONObject: config, options: [.prettyPrinted, .sortedKeys])
                .write(to: settings, options: .atomic)
        }
    }

    func image(_ id: String) throws -> URL {
        guard id.range(of: #"\Ai[a-z0-9]{1,63}\z"#, options: .regularExpression) != nil else {
            throw Problem("截图编号无效")
        }
        return images.appendingPathComponent(id + ".png")
    }

    func saveImage(_ id: String, _ value: String) throws {
        let prefix = "data:image/png;base64,"
        guard value.hasPrefix(prefix), let data = Data(base64Encoded: String(value.dropFirst(prefix.count))),
              data.starts(with: [137,80,78,71,13,10,26,10]) else { throw Problem("截图格式无效") }
        try data.write(to: image(id), options: .atomic)
    }

    func png(_ url: URL) throws -> Data {
        let size = config["image_max_side"] as? Int ?? 1280
        let data = try Data(contentsOf: url)
        guard size > 0 else { return data }
        let options: [CFString: Any] = [kCGImageSourceThumbnailMaxPixelSize: size,
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let result = NSBitmapImageRep(cgImage: thumb).representation(using: .png, properties: [:])
        else { throw Problem("读取截图失败") }
        return result
    }

    func saveMap(_ markdown: String, _ ids: [String], _ title: String) throws -> String {
        let clean = title.components(separatedBy: CharacterSet(charactersIn: "/:\\<>").union(.newlines))
            .joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        let base = stamp + " " + (clean.isEmpty ? "未命名导图" : String(clean.prefix(36)))
        var name = base, count = 1, md = markdown
        while fm.fileExists(atPath: saved.appendingPathComponent(name + ".md").path)
            || fm.fileExists(atPath: saved.appendingPathComponent(name + "_图片").path) {
            count += 1
            name = "\(base) (\(count))"
        }
        let folder = saved.appendingPathComponent(name + "_图片")
        let originals = try ids.map(image)
        if !ids.isEmpty { try fm.createDirectory(at: folder, withIntermediateDirectories: false) }
        for (index, file) in originals.enumerated() {
            let n = index + 1
            let path = folder.appendingPathComponent("图\(n).png")
            try fm.copyItem(at: file, to: path)
            md = md.replacingOccurrences(of: "@@IMG\(n)@@", with: "<\(folder.lastPathComponent)/图\(n).png>")
        }
        try md.write(to: saved.appendingPathComponent(name + ".md"), atomically: true, encoding: .utf8)
        return name + ".md"
    }
}
