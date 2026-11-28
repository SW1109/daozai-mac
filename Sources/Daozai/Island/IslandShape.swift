import SwiftUI

/// 岛体轮廓，移植自岛仔 `shape.rs::sections`：
/// 顶部向两侧外翻的「肩」+ 竖直侧边 + 底部圆角。肩部曲线用 (1-t)^2.4，比三次方更饱满。
/// 胶囊样式（`flare` 为 0）时顶部两角改成圆角，左右可以不一样（挨着刘海的一侧不能圆，见 IslandModel.metrics）。
///
/// 形状的外框左右各留出 `flare` 宽给肩部，岛体本身宽 = 外框宽 − 2 × flare。
struct IslandShape: Shape {
    var flare: CGFloat
    var flareHeight: CGFloat
    var radius: CGFloat
    var topLeft: CGFloat = 0
    var topRight: CGFloat = 0
    /// 底部停靠：整体垂直镜像，flare 挨着屏幕下边，圆角在上面。不参与动画（dock 边不会频繁切换）。
    var mirrorVertically: Bool = false

    var animatableData: AnimatablePair<CGFloat, AnimatablePair<CGFloat, AnimatablePair<CGFloat, AnimatablePair<CGFloat, CGFloat>>>> {
        get { AnimatablePair(flare, AnimatablePair(flareHeight, AnimatablePair(radius, AnimatablePair(topLeft, topRight)))) }
        set {
            flare = newValue.first
            flareHeight = newValue.second.first
            radius = newValue.second.second.first
            topLeft = newValue.second.second.second.first
            topRight = newValue.second.second.second.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let body = rect.insetBy(dx: flare, dy: 0)
        var rows = Self.sections(body: body, flare: flare, flareHeight: flareHeight, radius: radius, topLeft: topLeft, topRight: topRight)
        if mirrorVertically {
            rows = rows.map { Row(y: body.minY + body.maxY - $0.y, left: $0.left, right: $0.right) }.reversed()
        }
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
    static func sections(body: CGRect, flare: CGFloat, flareHeight: CGFloat, radius: CGFloat,
                         topLeft: CGFloat = 0, topRight: CGFloat = 0) -> [Row] {
        guard body.width > 0, body.height > 0 else { return [] }
        let x0 = body.minX, y0 = body.minY, x1 = body.maxX, y1 = body.maxY
        let r = max(0, min(radius, body.height * 0.5, body.width * 0.5))
        let tl = max(0, min(topLeft, body.height * 0.5, body.width * 0.5))
        let tr = max(0, min(topRight, body.height * 0.5, body.width * 0.5))
        var rows: [Row] = []
        rows.reserveCapacity(48)

        let topEnd: CGFloat
        if tl > 0 || tr > 0 {
            // 胶囊：顶部两角是圆弧，按同一组高度采样，左右各算各的。
            let height = max(tl, tr)
            func inset(_ rr: CGFloat, _ dy: CGFloat) -> CGFloat {
                guard rr > 0, dy < rr else { return 0 }
                let d = rr - dy
                return rr - (rr * rr - d * d).squareRoot()
            }
            let steps = 20
            for i in 0...steps {
                let dy = height * CGFloat(i) / CGFloat(steps)
                rows.append(Row(y: y0 + dy, left: x0 + inset(tl, dy), right: x1 - inset(tr, dy)))
            }
            topEnd = y0 + height
        } else {
            let fh = max(0.5, min(flareHeight, body.height * 0.5))
            let flareSteps = 20
            for i in 0...flareSteps {
                let t = CGFloat(i) / CGFloat(flareSteps)
                let wing = flare * pow(1 - t, 2.4)
                rows.append(Row(y: y0 + fh * t, left: x0 - wing, right: x1 + wing))
            }
            topEnd = y0 + fh
        }
        if y1 - r > topEnd {
            rows.append(Row(y: y1 - r, left: x0, right: x1))
        }
        let cornerSteps = 24
        for i in 1...cornerSteps {
            let a = CGFloat(i) / CGFloat(cornerSteps) * .pi / 2
            let y = y1 - r + r * sin(a)
            guard y > topEnd || r == 0 else { continue }
            rows.append(Row(
                y: y,
                left: x0 + r - r * cos(a),
                right: x1 - r + r * cos(a)
            ))
        }
        return rows
    }
}
