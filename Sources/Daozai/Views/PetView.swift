import AppKit
import SwiftUI

/// 岛仔的脸：两只胶囊眼睛，按状态换眼形、上下浮动、眨眼；听歌时张嘴唱、拿麦克风或冒音符，
/// 犯困冒 z，开心冒小星星，喝水冒水滴，担心冒感叹号。
/// 移植自岛仔 src/pet.rs 的矢量画法（坐标沿用原版：画布 46×28，眼睛在中线两侧 5.6、高 14.5）。
/// 日常待机、悬停、喝水满足、完成开心这几类会偶尔换成原版的十二组表情序列图（见 Pet/PetExpressions.swift），
/// 播完自动切回矢量脸；专注、听歌、担心、犯困、睡着仍然只用矢量画法。
struct PetView: View {
    @ObservedObject var pet: PetModel
    /// 画多高（宽度按 46:28 等比）。
    var height: CGFloat = 24

    var body: some View {
        let face = PetFace.shared
        let reduced = Motion.reduced
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduced)) { context in
            let cursorGaze = reduced ? .zero : PetFace.sampleCursorGaze(now: context.date)
            let frame = PetFace.Frame(
                now: context.date,
                state: pet.state,
                since: pet.since,
                musicAge: pet.currentMusicAge(context.date),
                reduced: reduced,
                cursorGaze: cursorGaze,
                expressions: pet.expressions,
                palette: IslandPalette.current
            )
            Canvas { canvas, size in
                face.draw(in: &canvas, size: size, frame: frame)
            }
        }
        .frame(width: height * 46 / 28, height: height)
        .accessibilityLabel("岛仔：" + pet.state.title)
    }
}

/// 眼睛的形状：高度、左右展开、弯曲、上下偏移、倾斜。
struct PetEye: Equatable {
    var height: Double
    var spread: Double = 0
    var curve: Double = 0
    var y: Double = 0
    var tilt: Double = 0

    static func open(_ height: Double) -> PetEye { PetEye(height: height) }
    static func arc(_ spread: Double, _ curve: Double) -> PetEye { PetEye(height: 0, spread: spread, curve: curve) }

    mutating func follow(_ goal: PetEye, dt: Double) {
        height = PetFace.approach(height, goal.height, 17, dt)
        spread = PetFace.approach(spread, goal.spread, 17, dt)
        curve = PetFace.approach(curve, goal.curve, 17, dt)
        y = PetFace.approach(y, goal.y, 12, dt)
        tilt = PetFace.approach(tilt, goal.tilt, 12, dt)
    }
}

/// 逐帧平滑过渡的眼睛位置。整个应用只有一个岛仔，用一个共享实例保存过渡状态（只在界面线程上画）。
final class PetFace: @unchecked Sendable {
    static let shared = PetFace()

    /// 画一帧需要的数据（在界面线程上取好再交给 Canvas）。
    struct Frame {
        var now: Date
        var state: PetState
        var since: Date
        var musicAge: Double
        var reduced: Bool
        /// 鼠标相对岛体中心（主屏顶部居中近似位置）的平滑视线偏移。
        var cursorGaze: CGPoint = .zero
        /// 当前播放到的表情序列图（和矢量表情互斥）。
        var expressions: PetExpressionPlayer
        var palette: IslandPalette
    }

    static func sampleCursorGaze(now: Date) -> CGPoint {
        guard let screen = NSScreen.screens.first else { return .zero }
        let mouse = NSEvent.mouseLocation
        let anchorX = screen.frame.midX
        let anchorY = screen.frame.maxY - 22
        let nx = max(-1, min(1, (mouse.x - anchorX) / 480))
        let ny = max(-1, min(1, (anchorY - mouse.y) / 380))
        return CGPoint(x: nx * 2.2, y: ny * 1.1)
    }

    private var eyes = [PetEye.open(4.4), PetEye.open(4.4)]
    private var gaze = [0.0, 0.0]
    private var bob = 0.0
    private var last: Date?
    private var reduced = false
    /// 上一帧的状态：刚从听歌切回醒着 / 好奇时，清一次表情轮换，避免接上听歌之前排队的那个。
    private var previousState: PetState?

    static func approach(_ value: Double, _ goal: Double, _ rate: Double, _ dt: Double) -> Double {
        value + (goal - value) * (1 - exp(-rate * dt))
    }

    static func smoothstep(_ a: Double, _ b: Double, _ x: Double) -> Double {
        let t = min(max((x - a) / (b - a), 0), 1)
        return t * t * (3 - 2 * t)
    }

    static func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }

    /// 0–1 之间的伪随机数（同一个输入总是同一个结果）。
    static func hash01(_ n: UInt64) -> Double {
        var x = n &* 0x9E37_79B9_7F4A_7C15
        x ^= x >> 30
        x = x &* 0xBF58_476D_1CE4_E5B9
        x ^= x >> 27
        x = x &* 0x94D0_49BB_1331_11EB
        x ^= x >> 31
        return Double(x % 10_000) / 10_000
    }

    /// 某个状态在某一时刻的目标眼形、视线和浮动。也用于自检。
    static func goal(state: PetState, age: Double, musicAge: Double, t: Double) -> (eyes: [PetEye], look: [Double], bob: Double) {
        var eyes = [PetEye.open(4.4), PetEye.open(4.4)]
        var bob = sin(t * 1.7) * 0.35
        var look = [0.0, 0.0]
        switch state {
        case .awake:
            break
        case .curious:
            eyes[0].height = 5.6; eyes[1].height = 6.3
            eyes[0].y = 0.6; eyes[1].y = -0.6
        case .waking:
            eyes[0].height = lerp(0, 4.4, smoothstep(0.1, 0.65, age))
            eyes[1].height = lerp(0, 4.4, smoothstep(0.4, 1.1, age))
            bob = 1 - smoothstep(0, 1.2, age)
        case .happy:
            eyes = [.arc(2.6, -1.8), .arc(2.6, -1.8)]
            bob = -abs(sin(age * 7.5)) * 2 * exp(-age * 0.65)
        case .satisfied:
            eyes = [.arc(2.2, -1.2), .arc(2.2, -1.2)]
            bob = sin(age * 8) * 1.2 * exp(-age * 0.8)
        case .music:
            let sway = sin(musicAge * 1.4)
            bob = -0.5 + sway * 0.25
            switch MusicPose.at(musicAge).pose {
            case .microphone:
                eyes = [.arc(2.5, 0.7), .arc(2.5, 0.7)]
            case .sideSing:
                eyes = [.open(1.6), .open(1.6)]
                eyes[0].y = -0.5; eyes[1].y = 0.5
                look = [0.4, 0]
                bob = sway * 0.35
            case .highNote:
                eyes = [.arc(2.3, -0.7), .arc(2.3, -0.7)]
                eyes[0].tilt = -0.3; eyes[1].tilt = 0.3
                bob = -1.5 + sway * 0.2
            case .hum:
                eyes = [.arc(2.5, 0.7), .arc(2.5, 0.7)]
                bob = sway * 0.3
            case .squint:
                eyes = [.arc(1.6, 0), .arc(1.6, 0)]
                bob = sway * 0.45
            case .smile:
                eyes = [.arc(2.3, -0.8), .arc(2.3, -0.8)]
                eyes[0].y = -0.5; eyes[1].y = 0.5
                look = [sway * 0.5, 0]
            }
        case .worried:
            eyes[0] = PetEye(height: 2.8, spread: -0.6, curve: 0, y: 0.4, tilt: -0.7)
            eyes[1] = PetEye(height: 1.8, spread: 0.6, curve: 0, y: 1.0, tilt: 0.7)
        case .focused:
            eyes = [.open(1.8), .open(1.8)]
            bob = 0
        case .dozing:
            eyes = [.open(0.6), .open(0.6)]
            bob = 1
        case .sleeping:
            eyes = [.arc(2.4, 1.0), .arc(2.4, 1.0)]
            bob = 0.8 + sin(t * 1.2) * 0.4
        }
        // 眨眼：每 5.6 秒里随机一个时刻眨一下。
        if [.awake, .curious, .focused, .worried].contains(state) {
            let start = 2 + hash01(UInt64(max(t / 5.6, 0))) * 2.7
            let blink = (t.truncatingRemainder(dividingBy: 5.6) - start) / 0.18
            if blink >= 0 && blink < 1 {
                for index in eyes.indices { eyes[index].height *= 1 - sin(blink * .pi) }
            }
        }
        return (eyes, look, bob)
    }

    func draw(in canvas: inout GraphicsContext, size: CGSize, frame: Frame) {
        let now = frame.now
        let t = now.timeIntervalSinceReferenceDate
        let dt = min(max(now.timeIntervalSince(last ?? now), 0), 0.1)
        last = now
        let state = frame.state
        let age = now.timeIntervalSince(frame.since)
        let musicAge = frame.musicAge
        reduced = frame.reduced
        // 刚从听歌切回醒着 / 好奇：清一次表情轮换，不接上听歌之前排队的那个。
        if previousState == .music, state == .awake || state == .curious {
            frame.expressions.clear()
        }
        previousState = state
        frame.expressions.step(state: state, dt: dt, visible: true, reduced: frame.reduced)
        var goal = Self.goal(state: state, age: age, musicAge: musicAge, t: t)
        if !frame.reduced, state == .awake || state == .curious {
            goal.look[0] += Double(frame.cursorGaze.x)
            goal.look[1] += Double(frame.cursorGaze.y)
        }
        // 听歌时眼形慢慢过渡，不跟着节拍乱跳。
        let eyeDt = state == .music ? dt * 0.2 : dt
        if frame.reduced {
            eyes = goal.eyes; gaze = goal.look; bob = goal.bob
        } else {
            for index in 0..<2 { eyes[index].follow(goal.eyes[index], dt: eyeDt) }
            for axis in 0..<2 { gaze[axis] = Self.approach(gaze[axis], goal.look[axis], 10, dt) }
            bob = Self.approach(bob, goal.bob, 14, dt)
        }

        // 原版坐标系 46×28 → 实际尺寸。
        let scale = min(size.width / 46, size.height / 28)
        canvas.translateBy(x: (size.width - 46 * scale) / 2, y: (size.height - 28 * scale) / 2)
        canvas.scaleBy(x: scale, y: scale)
        let cx = 21.0

        // 播放序列图表情时整张脸换成插画，不叠加矢量眼睛和下面的状态装饰。
        if let expression = frame.expressions.current,
           let image = PetExpressionImages.shared.frameImage(expression, frame: expression.frame(at: frame.expressions.currentTime), palette: frame.palette) {
            canvas.draw(Image(decorative: image, scale: 1, orientation: .up), in: CGRect(x: cx - 24, y: 0, width: 48, height: 30))
            return
        }

        // 眼睛
        for (index, eye) in eyes.enumerated() {
            let x = cx + (index == 0 ? -5.6 : 5.6) + gaze[0]
            let y = 14.5 + bob + eye.y + gaze[1]
            var path = Path()
            for n in 0...12 {
                let q = Double(n) / 6 - 1
                let point = CGPoint(x: x + q * eye.spread, y: y + q * (eye.height / 2 + eye.tilt) + (1 - q * q) * eye.curve)
                if n == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            let stroke = state == .music ? 3.6 - 0.8 * Self.smoothstep(0.5, 1.5, abs(eye.spread)) : 3.6
            canvas.stroke(path, with: .color(Color.ink), style: StrokeStyle(lineWidth: stroke, lineCap: .round, lineJoin: .round))
        }

        switch state {
        case .dozing, .sleeping:
            let hour = Calendar.current.component(.hour, from: now)
            let isNight = hour >= 22 || hour < 6
            if state == .sleeping || (state == .dozing && isNight) {
                drawBlanket(&canvas, cx: cx, bob: bob, t: t)
            }
            let lift = (sin(t * 1.4) + 1) * 0.7
            let violet = Color(red: 170 / 255, green: 160 / 255, blue: 1)
            canvas.draw(Text("z").font(.system(size: 7, weight: .bold)).foregroundColor(violet), at: CGPoint(x: cx + 16, y: 11 - lift))
            if state == .sleeping {
                canvas.draw(Text("z").font(.system(size: 5.5, weight: .bold)).foregroundColor(violet), at: CGPoint(x: cx + 21, y: 6.5 - lift))
            }
        case .happy:
            let k = Self.smoothstep(0, 0.2, age) * (1 - Self.smoothstep(1.5, 2.5, age))
            for (dx, y, r) in [(-18.0, 9.0, 2.1), (18.0, 8.0, 2.8)] {
                var cross = Path()
                cross.move(to: CGPoint(x: cx + dx - r, y: y)); cross.addLine(to: CGPoint(x: cx + dx + r, y: y))
                cross.move(to: CGPoint(x: cx + dx, y: y - r)); cross.addLine(to: CGPoint(x: cx + dx, y: y + r))
                canvas.stroke(cross, with: .color(Color.green.opacity(k)), style: StrokeStyle(lineWidth: 1, lineCap: .round))
            }
        case .satisfied:
            Self.droplet(&canvas, x: cx + 18, y: 12, size: 5)
        case .worried:
            let yellow = Color(red: 1, green: 0.8, blue: 0.2)
            canvas.fill(Path(roundedRect: CGRect(x: cx + 16.2, y: 5.9, width: 1.6, height: 4.2), cornerRadius: 0.8), with: .color(yellow))
            canvas.fill(Path(ellipseIn: CGRect(x: cx + 16.1, y: 11.6, width: 1.8, height: 1.8)), with: .color(yellow))
        case .music:
            let segment = MusicPose.at(musicAge)
            var faded = canvas
            faded.opacity = Self.smoothstep(0, 1, segment.elapsed)
            drawMusic(&faded, cx: cx, pose: segment.pose, age: musicAge)
        default:
            break
        }
    }

    private func drawMusic(_ canvas: inout GraphicsContext, cx: Double, pose: MusicPose, age: Double) {
        let y = bob + gaze[1]
        let pulse = sin(age * 2) * 0.5 + 0.5
        // 头戴式耳机：随节奏轻轻起伏
        var headband = Path()
        headband.move(to: CGPoint(x: cx - 12.2, y: 13.8 + y))
        headband.addQuadCurve(to: CGPoint(x: cx + 12.2, y: 13.8 + y), control: CGPoint(x: cx, y: 1.8 + y))
        canvas.stroke(headband, with: .color(Color.ink.opacity(0.68)), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
        canvas.fill(Path(roundedRect: CGRect(x: cx - 14.3, y: 11.4 + y, width: 3.6, height: 6.4), cornerRadius: 1.7), with: .color(Color.ink.opacity(0.88)))
        canvas.fill(Path(roundedRect: CGRect(x: cx + 10.7, y: 11.4 + y, width: 3.6, height: 6.4), cornerRadius: 1.7), with: .color(Color.ink.opacity(0.88)))
        func mouth(_ rx: Double, _ ry: Double) {
            let rect = CGRect(x: cx - 0.8 - rx, y: 20.7 + y - ry, width: rx * 2, height: ry * 2)
            canvas.stroke(Path(ellipseIn: rect), with: .color(Color.ink), lineWidth: 0.9)
        }
        func line(_ points: [(Double, Double)], _ width: Double) {
            var path = Path()
            for (index, point) in points.enumerated() {
                let p = CGPoint(x: cx + point.0, y: point.1 + y)
                if index == 0 { path.move(to: p) } else { path.addLine(to: p) }
            }
            canvas.stroke(path, with: .color(Color.ink), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
        }
        switch pose {
        case .microphone: mouth(1.1, 0.8 + pulse * 0.5)
        case .sideSing: mouth(1.5, 0.8 + pulse * 0.3)
        case .highNote: mouth(1.7, 1.6 + pulse * 0.5)
        case .hum: line([(-2.7, 20.7), (-1.8, 21.4), (-0.8, 21.0), (0.2, 21.4), (1.1, 20.7)], 0.9)
        case .squint: mouth(1.2, 0.4 + pulse * 0.6)
        case .smile: line([(-2.5, 20.6), (-1.6, 21.6), (-0.5, 21.9), (0.6, 21.6), (1.5, 20.6)], 1.0)
        }
        if pose == .microphone || pose == .sideSing || pose == .highNote {
            microphone(&canvas, cx: cx, y: y, age: age)
        } else {
            // 音符
            let noteY = 8.5 + sin(age * 1.4) * 0.6
            var stem = Path()
            stem.move(to: CGPoint(x: cx + 16, y: noteY - 3)); stem.addLine(to: CGPoint(x: cx + 16, y: noteY + 3))
            stem.move(to: CGPoint(x: cx + 16, y: noteY - 3)); stem.addLine(to: CGPoint(x: cx + 19, y: noteY - 2))
            canvas.stroke(stem, with: .color(Color.ink), style: StrokeStyle(lineWidth: 1.1, lineCap: .round))
            canvas.fill(Path(ellipseIn: CGRect(x: cx + 13.3, y: noteY + 1.5, width: 3, height: 3)), with: .color(Color.ink))
        }
    }

    /// 睡觉或夜间打盹时盖上柔和的小被子，随呼吸轻微起伏。
    private func drawBlanket(_ canvas: inout GraphicsContext, cx: Double, bob: Double, t: Double) {
        let breathe = sin(t * 1.2) * 0.55
        let topY = 20.6 + bob * 0.45 + breathe
        var quilt = Path()
        quilt.move(to: CGPoint(x: cx - 14.5, y: 27.6))
        quilt.addLine(to: CGPoint(x: cx - 14.5, y: topY + 1.2))
        quilt.addQuadCurve(to: CGPoint(x: cx, y: topY - 0.6), control: CGPoint(x: cx - 7, y: topY - 1.2))
        quilt.addQuadCurve(to: CGPoint(x: cx + 14.5, y: topY + 1.2), control: CGPoint(x: cx + 7, y: topY - 1.2))
        quilt.addLine(to: CGPoint(x: cx + 14.5, y: 27.6))
        quilt.closeSubpath()
        canvas.fill(quilt, with: .color(Color(red: 145 / 255, green: 162 / 255, blue: 225 / 255).opacity(0.32)))
        var trim = Path()
        trim.move(to: CGPoint(x: cx - 13.8, y: topY + 1.2))
        trim.addQuadCurve(to: CGPoint(x: cx, y: topY - 0.6), control: CGPoint(x: cx - 7, y: topY - 1.2))
        trim.addQuadCurve(to: CGPoint(x: cx + 13.8, y: topY + 1.2), control: CGPoint(x: cx + 7, y: topY - 1.2))
        canvas.stroke(trim, with: .color(Color.white.opacity(0.45)), style: StrokeStyle(lineWidth: 1.0, lineCap: .round))
    }

    /// 麦克风：麦头在嘴边，麦柄朝外，跟着轻轻摆动。
    private func microphone(_ canvas: inout GraphicsContext, cx: Double, y: Double, age: Double) {
        let moving = reduced ? 0 : age
        let head = (5.9 + sin(moving * 0.95) * 0.2, 20.8 + sin(moving * 1.35) * 0.45)
        let angle = 35.0 * .pi / 180 + sin(moving * 1.1) * 0.07
        func point(_ s: Double) -> CGPoint {
            CGPoint(x: cx + head.0 + s * cos(angle), y: y + head.1 + s * sin(angle))
        }
        func capsule(_ start: Double, _ end: Double, _ width: Double, _ color: Color) {
            var path = Path()
            path.move(to: point(start)); path.addLine(to: point(end))
            canvas.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round))
        }
        capsule(2.3, 7.0, 1.9, Color(red: 176 / 255, green: 183 / 255, blue: 197 / 255))
        capsule(2.5, 6.8, 1.45, Color(red: 76 / 255, green: 84 / 255, blue: 101 / 255))
        capsule(2.05, 2.65, 2.6, Color(red: 126 / 255, green: 137 / 255, blue: 157 / 255))
        let center = point(0)
        canvas.fill(Path(ellipseIn: CGRect(x: center.x - 2.6, y: center.y - 2.6, width: 5.2, height: 5.2)),
                    with: .color(Color(red: 222 / 255, green: 228 / 255, blue: 238 / 255)))
        canvas.fill(Path(ellipseIn: CGRect(x: center.x - 2.15, y: center.y - 2.15, width: 4.3, height: 4.3)),
                    with: .color(Color(red: 164 / 255, green: 176 / 255, blue: 194 / 255)))
    }

    private static func droplet(_ canvas: inout GraphicsContext, x: Double, y: Double, size: Double) {
        var path = Path()
        path.move(to: CGPoint(x: x, y: y - size))
        path.addCurve(to: CGPoint(x: x, y: y + size * 0.55),
                      control1: CGPoint(x: x + size * 0.9, y: y - size * 0.1),
                      control2: CGPoint(x: x + size * 0.7, y: y + size * 0.55))
        path.addCurve(to: CGPoint(x: x, y: y - size),
                      control1: CGPoint(x: x - size * 0.7, y: y + size * 0.55),
                      control2: CGPoint(x: x - size * 0.9, y: y - size * 0.1))
        canvas.fill(path, with: .color(.cyan))
    }
}
