import AppKit
import CoreGraphics

/// 岛仔的十二组表情序列图（16 帧、144×1440、3 倍密度），和矢量表情是两套互斥的表现——
/// 播放序列图时不画矢量眼睛。素材原样取自岛仔 assets/pet/expressions（MIT 许可随上游代码一起沿用）。
/// 移植自岛仔 src/pet_expressions.rs 的 Expression。
enum PetExpression: Int, CaseIterable, Sendable {
    case wink, smug, blush, delighted, sideGlance, praised, heart, giggle, shyPeek, scan, peek, search

    /// 对应 Resources/Assets/PetExpressions 里的文件名（不含扩展名）。
    var assetName: String {
        switch self {
        case .wink: return "wink"
        case .smug: return "smug"
        case .blush: return "blush"
        case .delighted: return "delighted"
        case .sideGlance: return "side-glance"
        case .praised: return "praised"
        case .heart: return "heart"
        case .giggle: return "giggle"
        case .shyPeek: return "shy-peek"
        case .scan: return "scan"
        case .peek: return "peek"
        case .search: return "search"
        }
    }

    /// 16 帧各停留多久（秒）。巡视、张望、寻找这三个（下标 ≥ 9）单独用一组更舒展的时长。
    var frameTimes: [Double] {
        rawValue >= 9
            ? [0.35, 0.13, 0.15, 0.18, 0.35, 0.28, 0.16, 0.11, 0.11, 0.16, 0.35, 0.28, 0.16, 0.14, 0.20, 0.35]
            : [0.35, 0.12, 0.12, 0.12, 0.13, 0.13, 0.14, 0.40, 0.18, 0.14, 0.12, 0.12, 0.12, 0.14, 0.14, 0.45]
    }

    var duration: Double { frameTimes.reduce(0, +) }

    /// 播放到 `time` 秒时该停在第几帧（0–15）。
    func frame(at time: Double) -> Int {
        var end = 0.0
        for (index, seconds) in frameTimes.enumerated() {
            end += seconds
            if time < end { return index }
        }
        return 15
    }
}

/// 播放状态和轮换逻辑，逐函数移植自岛仔 pet_expressions.rs 的 `Expressions`：
/// - 日常待机（Awake）每隔一段时间（22–31 秒）自己触发一个，播完留一段安静间隔；
/// - 悬停（Curious）18 秒内只触发一次撒娇表情；
/// - 喝水满足、完成番茄开心会立即切到对应的反馈表情，优先于日常轮换。
/// 四个轮换池各自独立按顺序走一遍再循环，不是纯随机，保证十二组都会被看到。
final class PetExpressionPlayer: @unchecked Sendable {
    private var clip: (expression: PetExpression, time: Double)?
    private var wait: Double = 8
    private var cooldown: Double = 0
    private var hovered = false
    private var next: [Int] = [0, 0, 0, 0]

    var current: PetExpression? { clip?.expression }
    var currentTime: Double { clip?.time ?? 0 }

    private func choose(_ bucket: Int, _ pool: [PetExpression]) -> PetExpression {
        let expression = pool[next[bucket] % pool.count]
        next[bucket] = (next[bucket] + 1) % pool.count
        return expression
    }

    func play(_ expression: PetExpression, at time: Double = 0) {
        clip = (expression, time)
    }

    func clear() {
        clip = nil
        wait = 8
        cooldown = 0
        hovered = false
    }

    /// 喝水满足、完成番茄开心：立即切到对应表情，返回这段表情的时长（给调用方算反馈状态该保持多久）。
    @discardableResult
    func react(_ state: PetState) -> Double {
        let expression: PetExpression
        switch state {
        case .happy: expression = choose(2, [.praised, .smug, .delighted, .giggle])
        case .satisfied: expression = choose(3, [.heart, .delighted])
        default: return 2.6
        }
        play(expression)
        return expression.duration
    }

    /// 每帧推进。`visible` 为 false（岛仔这会儿没有显示出来）时整段暂停，不计时也不触发新表情；
    /// `reduced` 对应系统「减弱动态效果」，由调用方（已经在主线程）读取后传入，这里不直接碰 NSWorkspace。
    func step(state: PetState, dt: Double, visible: Bool, reduced: Bool) {
        guard visible else { return }
        guard state == .awake || state == .curious || state == .happy || state == .satisfied else {
            clear()
            return
        }
        cooldown = max(0, cooldown - dt)
        if var running = clip {
            running.time += dt
            if running.time >= running.expression.duration {
                clip = nil
                wait = 22 + Double(next[0] % 4) * 3
            } else {
                clip = running
            }
        }
        let isHovered = state == .curious
        if isHovered, !hovered, cooldown <= 0, clip == nil {
            play(choose(1, [.wink, .blush, .sideGlance, .shyPeek]))
            cooldown = 18
        }
        hovered = isHovered
        if state == .awake, clip == nil, !reduced {
            wait -= dt
            if wait <= 0 {
                play(choose(0, [.scan, .delighted, .peek, .smug, .search, .giggle, .praised, .shyPeek]))
            }
        }
    }
}

/// 表情序列图的加载、浅色皮肤换色与裁帧。裁出来的单帧很小，每次播放只有十几次重新裁剪，开销可以忽略。
/// 只在主线程的 Canvas 绘制里使用（和 PetFace 一样，不单独加 actor 隔离）。
final class PetExpressionImages: @unchecked Sendable {
    static let shared = PetExpressionImages()

    private var sheets: [PetExpression: CGImage] = [:]
    /// 按「表情 + 皮肤」缓存换色后的整张序列图；深色皮肤直接复用原图，不占两份。
    private var recolored: [String: CGImage] = [:]

    /// `.copy("Assets/PetExpressions")` 在不同 SwiftPM 版本/运行方式（`swift run` 的调试资源包 vs. 打包进
    /// .app 后的资源包）里，具体落在资源包的哪层目录不完全一致，所以这里不猜固定路径：
    /// 先按最常见的几种候选直接试，找不到就在资源包里递归找同名文件，保证无论路径怎么变都能找到。
    private func sheet(_ expression: PetExpression) -> CGImage? {
        if let cached = sheets[expression] { return cached }
        guard let url = Self.locate(expression.assetName + ".png"),
              let provider = CGDataProvider(url: url as CFURL),
              let image = CGImage(pngDataProviderSource: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else {
            return nil
        }
        sheets[expression] = image
        return image
    }

    private static func locate(_ fileName: String) -> URL? {
        let candidates = ["Assets/PetExpressions", "PetExpressions", "Assets"]
        for subdirectory in candidates {
            if let url = Bundle.module.url(forResource: fileName, withExtension: nil, subdirectory: subdirectory) {
                return url
            }
        }
        if let url = Bundle.module.url(forResource: fileName, withExtension: nil) {
            return url
        }
        guard let root = Bundle.module.resourceURL,
              let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) else {
            return nil
        }
        for entry in enumerator {
            if let url = entry as? URL, url.lastPathComponent == fileName {
                return url
            }
        }
        return nil
    }

    /// 取某一帧裁好的图。`palette` 决定要不要换色（深色皮肤直接用原图）。
    func frameImage(_ expression: PetExpression, frame: Int, palette: IslandPalette) -> CGImage? {
        let key = "\(expression.rawValue)|\(palette.light)|\(palette.cacheToken)"
        let full: CGImage
        if let cached = recolored[key] {
            full = cached
        } else {
            guard let base = sheet(expression) else { return nil }
            let mapped = Self.recolor(base, palette: palette)
            recolored[key] = mapped
            full = mapped
        }
        let frameHeight = full.height / 16
        guard frameHeight > 0 else { return full }
        let rect = CGRect(x: 0, y: frame * frameHeight, width: full.width, height: frameHeight)
        return full.cropping(to: rect) ?? full
    }

    /// 浅色皮肤换色：近白近灰的线稿按亮度在纸色、墨色之间插值（和 Color.ink/.paper 同一套思路）；
    /// 带颜色的点缀（比如眨眼的高光）在浅底上稍微加深，不做角度更复杂的处理。深色皮肤原样返回。
    private static func recolor(_ image: CGImage, palette: IslandPalette) -> CGImage {
        guard palette.light else { return image }
        let width = image.width, height = image.height
        guard width > 0, height > 0 else { return image }
        let bytesPerRow = width * 4
        let count = bytesPerRow * height
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: count)
        buffer.initialize(repeating: 0, count: count)
        defer { buffer.deallocate() }
        guard let context = CGContext(
            data: buffer, width: width, height: height, bitsPerComponent: 8, bytesPerRow: bytesPerRow,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return image }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

        let paper = palette.paperComponents
        let ink = palette.inkComponents
        var index = 0
        while index < count {
            let a = buffer[index + 3]
            if a > 0 {
                let af = Double(a) / 255
                let r = min(1, Double(buffer[index]) / 255 / af)
                let g = min(1, Double(buffer[index + 1]) / 255 / af)
                let b = min(1, Double(buffer[index + 2]) / 255 / af)
                let maxc = max(r, g, b), minc = min(r, g, b)
                var out: (Double, Double, Double)
                if maxc - minc < 0.16 || maxc < 0.14 {
                    let t = 0.299 * r + 0.587 * g + 0.114 * b
                    out = (paper.0 + (ink.0 - paper.0) * t, paper.1 + (ink.1 - paper.1) * t, paper.2 + (ink.2 - paper.2) * t)
                } else {
                    out = (r * 0.78, g * 0.78, b * 0.78)
                }
                buffer[index] = UInt8(max(0, min(255, (out.0 * af * 255).rounded())))
                buffer[index + 1] = UInt8(max(0, min(255, (out.1 * af * 255).rounded())))
                buffer[index + 2] = UInt8(max(0, min(255, (out.2 * af * 255).rounded())))
            }
            index += 4
        }
        return context.makeImage() ?? image
    }
}
