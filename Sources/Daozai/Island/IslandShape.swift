import SwiftUI

/// 岛体轮廓，移植自岛仔 `shape.rs::sections`：
/// 顶部向两侧外翻的「肩」+ 竖直侧边 + 底部圆角。肩部曲线用 (1-t)^2.4，比三次方更饱满。
///
/// 形状的外框左右各留出 `flare` 宽给肩部，岛体本身宽 = 外框宽 − 2 × flare。
struct IslandShape: Shape {
    var flare: CGFloat
    var flareHeight: CGFloat
    var radius: CGFloat

    var animatableData: AnimatablePair<CGFloat, AnimatablePair<CGFloat, CGFloat>> {
        get { AnimatablePair(flare, AnimatablePair(flareHeight, radius)) }
        set {
            flare = newValue.first
            flareHeight = newValue.second.first
            radius = newValue.second.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let body = rect.insetBy(dx: flare, dy: 0)
        let rows = Self.sections(body: body, flare: flare, flareHeight: flareHeight, radius: radius)
        var path = Path()
        guard let first = rows.first else { return path }
        // 右侧自上而下，再左侧自下而上（与上游 outline 相同的顺时针顺序）。
        path.move(to: CGPoint(x: first.right, y: first.y))
        for row in rows.dropFirst() {
            path.addLine(to: CGPoint(x: row.right, y: row.y))
        }
        for row in rows.reversed() {
            path.addLine(to: CGPoint(x: row.left, y: row.y))
        }
        path.closeSubpath()
        return path
    }

    struct Row: Equatable {
        var y: CGFloat
        var left: CGFloat
        var right: CGFloat
    }

    /// (y, 左 x, 右 x) 轮廓采样行。坐标系 y 向下，与 egui 一致。
    static func sections(body: CGRect, flare: CGFloat, flareHeight: CGFloat, radius: CGFloat) -> [Row] {
        guard body.width > 0, body.height > 0 else { return [] }
        let x0 = body.minX, y0 = body.minY, x1 = body.maxX, y1 = body.maxY
        let r = max(0, min(radius, body.height * 0.5, body.width * 0.5))
        let fh = max(0.5, min(flareHeight, body.height * 0.5))
        var rows: [Row] = []
        rows.reserveCapacity(48)

        let flareSteps = 20
        for i in 0...flareSteps {
            let t = CGFloat(i) / CGFloat(flareSteps)
            let wing = flare * pow(1 - t, 2.4)
            rows.append(Row(y: y0 + fh * t, left: x0 - wing, right: x1 + wing))
        }
        if y1 - r > y0 + fh {
            rows.append(Row(y: y1 - r, left: x0, right: x1))
        }
        let cornerSteps = 24
        for i in 1...cornerSteps {
            let a = CGFloat(i) / CGFloat(cornerSteps) * .pi / 2
            rows.append(Row(
                y: y1 - r + r * sin(a),
                left: x0 + r - r * cos(a),
                right: x1 - r + r * cos(a)
            ))
        }
        return rows
    }
}
