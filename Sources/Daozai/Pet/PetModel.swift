import Combine
import Foundation

/// 岛仔的状态。移植自岛仔 src/pet.rs（v0.6.70）的 PetState。
enum PetState: String, Equatable {
    case awake, curious, waking, happy, satisfied, music, worried, focused, dozing, sleeping

    var title: String {
        switch self {
        case .awake: return "醒着"
        case .curious: return "好奇"
        case .waking: return "醒来"
        case .happy: return "开心"
        case .satisfied: return "满足"
        case .music: return "跟着唱"
        case .worried: return "担心"
        case .focused: return "专注"
        case .dozing: return "犯困"
        case .sleeping: return "睡着了"
        }
    }
}

/// 听歌时的六个演唱动作，每个停留 16 秒。
enum MusicPose: Int, CaseIterable {
    case microphone, hum, sideSing, squint, highNote, smile

    static let period: Double = 16

    static func at(_ age: Double) -> (pose: MusicPose, elapsed: Double) {
        let cycle = period * Double(allCases.count)
        let time = age.truncatingRemainder(dividingBy: cycle)
        let index = Int(time / period) % allCases.count
        return (allCases[index], time - Double(index) * period)
    }
}

/// 岛仔该是什么状态：每秒根据播放、专注、电量、空闲时长和指针判断一次。
/// 反馈（喝水、完成番茄）优先显示几秒。
@MainActor
final class PetModel: ObservableObject {
    @Published private(set) var state: PetState = .awake
    /// 进入当前状态的时间（动画按这个算）。
    private(set) var since = Date()
    /// 开始听歌的时间；暂停或切到别的状态后回来，接着上次的动作继续。
    private(set) var musicAge: Double = 0
    private var musicResumedAt: Date?

    private var reaction: (state: PetState, until: Date)?
    /// 十二组表情序列图的播放状态；按帧由 PetFace 每次画面读取、推进。
    let expressions = PetExpressionPlayer()
    private var wasAsleep = false
    private var wakingUntil = Date.distantPast
    private var timer: Timer?

    struct Inputs {
        var playing = false
        var focusing = false
        var worried = false
        var hovering = false
        var idle: TimeInterval = 0
    }

    /// 由 IslandModel 提供。
    var inputs: () -> Inputs = { Inputs() }

    /// 多久不动算犯困、睡着（秒）。
    static let dozeAfter: TimeInterval = 180
    static let sleepAfter: TimeInterval = 600

    func start() {
        guard timer == nil else { return }
        update()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.update() }
        }
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    /// 喝水 → 满足，完成番茄、完成待办 → 开心。立即切到对应的表情序列图，反馈状态保持这段表情播完的时长。
    func react(_ state: PetState) {
        let duration = expressions.react(state)
        reaction = (state, Date().addingTimeInterval(duration))
        update()
    }

    /// 当前听歌动作已经唱了多久（秒）。
    func currentMusicAge(_ now: Date) -> Double {
        if let musicResumedAt { return musicAge + now.timeIntervalSince(musicResumedAt) }
        return musicAge
    }

    func update(now: Date = Date()) {
        let input = inputs()
        var next: PetState
        if let reaction, reaction.until > now {
            next = reaction.state
        } else {
            reaction = nil
            if input.idle >= Self.sleepAfter && !input.playing {
                next = .sleeping
            } else if input.idle >= Self.dozeAfter && !input.playing && !input.focusing {
                next = .dozing
            } else if input.focusing {
                next = .focused
            } else if input.playing {
                next = .music
            } else if input.worried {
                next = .worried
            } else if input.hovering {
                next = .curious
            } else {
                next = .awake
            }
        }
        // 从犯困、睡着里回来：先睁眼。
        let asleep = next == .dozing || next == .sleeping
        if wasAsleep && !asleep && reaction == nil {
            wakingUntil = now.addingTimeInterval(1.2)
        }
        wasAsleep = asleep
        if now < wakingUntil && !asleep && reaction == nil { next = .waking }

        // 听歌进度：只在听歌时走。
        if next == .music {
            if musicResumedAt == nil { musicResumedAt = now }
        } else if let resumed = musicResumedAt {
            musicAge += now.timeIntervalSince(resumed)
            musicResumedAt = nil
        }

        if next != state {
            state = next
            since = now
        }
    }
}
