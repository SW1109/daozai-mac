import AppKit

/// 入口：菜单栏常驻应用（无 Dock 图标），界面由 AppDelegate 搭建。
@main
enum DaozaiMain {
    @MainActor
    static func main() {
        if CommandLine.arguments.contains("--selftest") {
            exit(SelfTest.run())
        }
        if CommandLine.arguments.contains("--mcp-stdio") {
            exit(MCPStdioBridge.run())
        }
        if !SingleInstance.acquire() {
            SingleInstance.handOverAndExit()
        }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) {
            app.run()
        }
    }
}

enum AppInfo {
    static var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "0.1.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        return "\(short) (\(build))"
    }
}
