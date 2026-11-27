import AppKit
import Combine

/// 一个有未读消息的应用。
struct UnreadItem: Identifiable, Equatable {
    /// bundle 标识；没有时用名字。
    var id: String
    var messenger: MessengerApp?
    var name: String
    var appURL: URL?
    var count: UnreadCount

    var bundleID: String? { id.contains(".") ? id : nil }
}

/// 未读提醒：每 1.5 秒读一次 Dock 红点，汇总勾选的应用。
@MainActor
final class UnreadMonitor: ObservableObject {
    enum Status: Equatable {
        case off
        case needsPermission
        case dockUnavailable
        case running
    }

    @Published private(set) var status: Status = .off
    /// 当前有未读的应用，按支持列表的顺序排，其他应用排在后面。
    @Published private(set) var items: [UnreadItem] = []

    /// 新消息到达（红点从无到有，或数字变大）。
    var onNewMessages: ((UnreadItem) -> Void)?

    private let reader = DockBadgeReader()
    private let queue = DispatchQueue(label: "daozai.dockbadges", qos: .utility)
    private var timer: Timer?
    private var reading = false
    private var lastCounts: [String: UnreadCount] = [:]
    private var primed = false
    private weak var prefs: Preferences?
    private var cancellables = Set<AnyCancellable>()

    var totalText: String {
        let numbers = items.compactMap { $0.count.value }
        if numbers.isEmpty { return "•" }
        let total = numbers.reduce(0, +)
        return items.contains { $0.count.atLeast || $0.count.value == nil } ? "\(total)+" : "\(total)"
    }

    func start(prefs: Preferences) {
        self.prefs = prefs
        prefs.$unreadEnabled
            .removeDuplicates()
            .sink { [weak self] enabled in
                enabled ? self?.resume() : self?.pause()
            }
            .store(in: &cancellables)
        // 勾选的应用变了：马上重读一次，让岛上立即反映。
        Publishers.Merge(
            prefs.$unreadApps.map { _ in () },
            prefs.$unreadOtherApps.map { _ in () }
        )
        .dropFirst()
        .receive(on: RunLoop.main)
        .sink { [weak self] in self?.poll() }
        .store(in: &cancellables)
    }

    func stop() {
        cancellables.removeAll()
        pause()
    }

    func requestPermission() {
        if status == .needsPermission && !DockBadgeReader.isTrusted {
            DockBadgeReader.requestTrust()
        }
        poll()
    }

    /// 打开应用并切到它的窗口（等同于点 Dock 图标）。
    func open(_ item: UnreadItem) {
        let workspace = NSWorkspace.shared
        let url = item.appURL ?? item.bundleID.flatMap { workspace.urlForApplication(withBundleIdentifier: $0) }
        guard let url else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        workspace.openApplication(at: url, configuration: configuration)
    }

    private func resume() {
        guard timer == nil else { return }
        primed = false
        let timer = Timer(timeInterval: 1.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        timer.tolerance = 0.3
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        poll()
    }

    private func pause() {
        timer?.invalidate()
        timer = nil
        items = []
        lastCounts = [:]
        status = .off
    }

    private func poll() {
        guard timer != nil, !reading else { return }
        reading = true
        let reader = self.reader
        queue.async { [weak self] in
            let result = Result { try reader.read() }
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.apply(result) }
            }
        }
    }

    private func apply(_ result: Result<[DockBadge], Error>) {
        reading = false
        guard timer != nil, let prefs else { return }
        let badges: [DockBadge]
        switch result {
        case .success(let found):
            badges = found
            if status != .running { status = .running }
        case .failure(let error):
            let next: Status = (error as? DockBadgeReader.Failure) == .notTrusted ? .needsPermission : .dockUnavailable
            if status != next { status = next }
            if !items.isEmpty { items = [] }
            return
        }

        let enabled = Set(prefs.unreadApps)
        var next: [UnreadItem] = []
        for badge in badges {
            let messenger = MessengerApp.match(badge)
            if let messenger {
                guard enabled.contains(messenger.rawValue) else { continue }
            } else {
                guard prefs.unreadOtherApps else { continue }
                // 不把岛仔自己、系统设置这类当成消息。
                if badge.bundleID == Bundle.main.bundleIdentifier || badge.bundleID == "com.apple.systempreferences" { continue }
            }
            let id = badge.bundleID ?? badge.name
            next.append(UnreadItem(
                id: id,
                messenger: messenger,
                name: messenger?.name ?? badge.name,
                appURL: badge.appURL,
                count: UnreadCount(label: badge.label)
            ))
        }
        let order = MessengerApp.allCases
        next.sort { a, b in
            let ia = a.messenger.flatMap { order.firstIndex(of: $0) } ?? order.count
            let ib = b.messenger.flatMap { order.firstIndex(of: $0) } ?? order.count
            return ia != ib ? ia < ib : a.name < b.name
        }

        // 第一次读到的是启动前就有的未读，只显示，不弹提示。
        if primed {
            for item in next where item.count.isIncrease(from: lastCounts[item.id]) {
                onNewMessages?(item)
            }
        }
        primed = true
        lastCounts = Dictionary(next.map { ($0.id, $0.count) }, uniquingKeysWith: { first, _ in first })
        if next != items { items = next }
    }
}
