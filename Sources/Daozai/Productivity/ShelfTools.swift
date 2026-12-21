import AppKit
import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import Vision

/// 置物架 macOS 原生实用工具箱：全部基于系统框架与内置工具实现，输出到「下载/岛仔处理」，绝不覆盖原文件。
enum ShelfTools {
    static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "heic", "heif", "tiff", "tif", "webp", "bmp"]
    static let pdfExtensions: Set<String> = ["pdf"]

    struct Classification: Equatable {
        var images: [URL]
        var pdfs: [URL]
        var others: [URL]
    }

    static func classify(urls: [URL]) -> Classification {
        var images: [URL] = []
        var pdfs: [URL] = []
        var others: [URL] = []
        for url in urls {
            let ext = url.pathExtension.lowercased()
            if imageExtensions.contains(ext) {
                images.append(url)
            } else if pdfExtensions.contains(ext) {
                pdfs.append(url)
            } else {
                others.append(url)
            }
        }
        return Classification(images: images, pdfs: pdfs, others: others)
    }

    static func outputDirectory() throws -> URL {
        let base = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads", isDirectory: true)
        let dir = base.appendingPathComponent("岛仔处理", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func uniqueURL(in dir: URL, stem: String, ext: String) -> URL {
        let cleanStem = stem.isEmpty ? "output" : stem
        var candidate = dir.appendingPathComponent("\(cleanStem).\(ext)")
        var index = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = dir.appendingPathComponent("\(cleanStem)-\(index).\(ext)")
            index += 1
        }
        return candidate
    }

    private static func sizeText(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    // MARK: - 1. 压缩图片

    static func compressImages(_ urls: [URL], maxDimension: CGFloat = 2400, quality: Double = 0.78) throws -> (outputs: [URL], summary: String) {
        let dir = try outputDirectory()
        var outputs: [URL] = []
        var totalBefore: Int64 = 0
        var totalAfter: Int64 = 0

        for url in urls {
            let before = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { continue }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxDimension,
            ]
            guard let cgImage = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary) else { continue }
            let dstURL = uniqueURL(in: dir, stem: "\(url.deletingPathExtension().lastPathComponent)-压缩", ext: "jpg")
            guard let dst = CGImageDestinationCreateWithURL(dstURL as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { continue }
            CGImageDestinationAddImage(dst, cgImage, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
            guard CGImageDestinationFinalize(dst) else { continue }
            let after = Int64((try? dstURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            totalBefore += before
            totalAfter += after
            outputs.append(dstURL)
        }
        guard !outputs.isEmpty else { throw ToolError("没有可压缩的有效图片") }
        return (outputs, "已压缩 \(outputs.count) 张：\(sizeText(totalBefore)) → \(sizeText(totalAfter))")
    }

    // MARK: - 2. 多图拼长图

    static func stitchImages(_ urls: [URL], maxWidth: Int = 1600) throws -> (output: URL, summary: String) {
        var loaded: [CGImage] = []
        for url in urls {
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { continue }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxWidth,
            ]
            if let image = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary) {
                loaded.append(image)
            }
        }
        guard loaded.count >= 2 else { throw ToolError("请至少准备 2 张有效图片") }

        let targetWidth = min(maxWidth, max(loaded.map(\.width).max() ?? 1080, 320))
        let heights = loaded.map { img -> Int in
            let ratio = CGFloat(targetWidth) / max(CGFloat(img.width), 1)
            return max(1, Int((CGFloat(img.height) * ratio).rounded()))
        }
        let totalHeight = heights.reduce(0, +)
        guard totalHeight > 0, totalHeight <= 30_000 else {
            throw ToolError("拼接后高度过大（上限 30000 像素），请减少图片数量")
        }

        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: targetWidth, height: totalHeight, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw ToolError("无法创建拼接画布")
        }
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: targetWidth, height: totalHeight))

        var y = totalHeight
        for (idx, img) in loaded.enumerated() {
            let h = heights[idx]
            y -= h
            ctx.draw(img, in: CGRect(x: 0, y: y, width: targetWidth, height: h))
        }
        guard let merged = ctx.makeImage() else { throw ToolError("无法导出拼接图片") }
        let dir = try outputDirectory()
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let dstURL = uniqueURL(in: dir, stem: "长图-\(formatter.string(from: Date()))", ext: "png")
        guard let dst = CGImageDestinationCreateWithURL(dstURL as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw ToolError("无法写入 PNG 文件")
        }
        CGImageDestinationAddImage(dst, merged, nil)
        guard CGImageDestinationFinalize(dst) else { throw ToolError("保存长图失败") }
        return (dstURL, "已拼接 \(loaded.count) 张图片")
    }

    // MARK: - 3. 打包 ZIP（系统内置 ditto）

    static func archiveZIP(_ urls: [URL]) throws -> (output: URL, summary: String) {
        let valid = urls.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !valid.isEmpty else { throw ToolError("没有可打包的文件") }
        let dir = try outputDirectory()
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let stem = valid.count == 1 ? valid[0].deletingPathExtension().lastPathComponent : "打包-\(formatter.string(from: Date()))"
        let dstURL = uniqueURL(in: dir, stem: stem, ext: "zip")

        let tempStage = FileManager.default.temporaryDirectory.appendingPathComponent("daozai-zip-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempStage, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempStage) }

        var usedNames = Set<String>()
        for url in valid {
            var name = url.lastPathComponent
            if usedNames.contains(name) {
                let ext = url.pathExtension
                let base = url.deletingPathExtension().lastPathComponent
                var i = 2
                while usedNames.contains(ext.isEmpty ? "\(base)-\(i)" : "\(base)-\(i).\(ext)") { i += 1 }
                name = ext.isEmpty ? "\(base)-\(i)" : "\(base)-\(i).\(ext)"
            }
            usedNames.insert(name)
            try FileManager.default.copyItem(at: url, to: tempStage.appendingPathComponent(name))
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        proc.arguments = ["-c", "-k", "--sequesterRsrc", tempStage.path, dstURL.path]
        try proc.run()
        proc.waitUntilExit()
        guard proc.terminationStatus == 0, FileManager.default.fileExists(atPath: dstURL.path) else {
            throw ToolError("ZIP 打包失败")
        }
        let size = Int64((try? dstURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        return (dstURL, "已打包 \(valid.count) 项（\(sizeText(size))）")
    }

    // MARK: - 4. Vision OCR 识别文字 & 提取待办

    static func recognizeText(in urls: [URL]) throws -> String {
        var chunks: [String] = []
        for url in urls {
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(src, 0, nil) else { continue }
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]
            request.usesLanguageCorrection = true
            let handler = VNImageRequestHandler(cgImage: image, options: [:])
            try handler.perform([request])
            let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
            if !lines.isEmpty {
                chunks.append(lines.joined(separator: "\n"))
            }
        }
        return chunks.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 清洗 OCR 识别出的行文本并提取有效待办条目（自动去除列表符号、复选框与过短噪点，最多 8 条）。
    static func extractTodoLines(from ocrText: String, limit: Int = 8) -> [String] {
        var result: [String] = []
        var seen = Set<String>()
        for raw in ocrText.components(separatedBy: .newlines) {
            var line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            // 去除常见项目符号与编号前缀，例如 "- "、"• "、"1. "、"[ ] "、"☐ "
            while let range = line.range(of: #"^(?:[-*•·☐☑✓✔]\s+|\[\s?[xX]?\s?\]\s+|\d+[.、)）]\s+)"#, options: .regularExpression) {
                line.removeSubrange(range)
                line = line.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            // 过滤纯数字（如页码、角标）、纯符号或过短/过长噪点：至少需要 2 个汉字或字母。
            let wordCharCount = line.unicodeScalars.filter { CharacterSet.letters.contains($0) || (0x4E00...0x9FFF).contains($0.value) }.count
            guard wordCharCount >= 2, line.count <= 80 else { continue }
            if seen.insert(line).inserted {
                result.append(line)
                if result.count >= limit { break }
            }
        }
        return result
    }

    // MARK: - 5. PDF 摘录文本

    static func extractPDFText(_ urls: [URL], maxPages: Int = 30, maxChars: Int = 12_000) throws -> (text: String, output: URL, summary: String) {
        var parts: [String] = []
        var totalPages = 0
        for url in urls {
            guard let doc = PDFDocument(url: url) else { continue }
            let count = min(doc.pageCount, maxPages)
            var docText: [String] = []
            for i in 0..<count {
                if let pageText = doc.page(at: i)?.string?.trimmingCharacters(in: .whitespacesAndNewlines), !pageText.isEmpty {
                    docText.append(pageText)
                }
            }
            totalPages += count
            if !docText.isEmpty {
                parts.append(urls.count > 1 ? "【\(url.lastPathComponent)】\n" + docText.joined(separator: "\n\n") : docText.joined(separator: "\n\n"))
            }
        }
        var combined = parts.joined(separator: "\n\n---\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !combined.isEmpty else { throw ToolError("PDF 中未提取到文本（可能是纯扫描件）") }
        if combined.count > maxChars {
            combined = String(combined.prefix(maxChars)) + "\n\n…（已截断，仅保留前 \(maxChars) 字）"
        }
        let dir = try outputDirectory()
        let stem = urls.count == 1 ? "\(urls[0].deletingPathExtension().lastPathComponent)-摘录" : "PDF摘录-\(Int(Date().timeIntervalSince1970))"
        let dstURL = uniqueURL(in: dir, stem: stem, ext: "txt")
        try combined.write(to: dstURL, atomically: true, encoding: .utf8)
        return (combined, dstURL, "已摘录 \(totalPages) 页文本（\(combined.count) 字），已复制并保存")
    }

    struct ToolError: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }
}
