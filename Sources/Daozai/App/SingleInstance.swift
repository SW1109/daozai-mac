import Foundation

/// 只允许运行一个岛仔：`make run` 和安装好的 .app 也互斥。
///
/// 用文件锁而不是查进程列表：进程退出（包括崩溃）时系统自动释放锁，不会留下「假装还在运行」的残留。
enum SingleInstance {
    /// 第二个岛仔启动时发给已在运行的那个。
    static let anotherLaunch = Notification.Name("io.github.daozai.mac.anotherLaunch")

    private static var lockDescriptor: Int32 = -1

    static var lockURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("io.github.daozai.mac", isDirectory: true)
            .appendingPathComponent("instance.lock")
    }

    /// 拿到锁返回 true。拿不到锁文件（例如目录不可写）时也放行，不能因此让岛仔打不开。
    static func acquire() -> Bool {
        guard let url = lockURL else { return true }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let fd = open(url.path, O_CREAT | O_RDWR, 0o600)
        guard fd >= 0 else { return true }
        if flock(fd, LOCK_EX | LOCK_NB) != 0 {
            close(fd)
            return false
        }
        lockDescriptor = fd
        // 写入进程号，方便排查；锁随进程结束自动释放。
        _ = ftruncate(fd, 0)
        let pid = "\(getpid())\n"
        _ = pid.withCString { write(fd, $0, strlen($0)) }
        return true
    }

    /// 通知已在运行的岛仔，然后退出本进程。
    static func handOverAndExit() -> Never {
        DistributedNotificationCenter.default().postNotificationName(anotherLaunch, object: nil, userInfo: nil, deliverImmediately: true)
        // 给通知一点时间送达。
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        FileHandle.standardError.write(Data("岛仔已经在运行：已让它在刘海处提示一下。要重新启动，请先在菜单栏的胶囊图标里退出。\n".utf8))
        exit(0)
    }
}
