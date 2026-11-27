import Foundation
#if DAOZAI_RUST
import DaozaiCoreFFI
#endif

struct LunarInfo: Equatable {
    let label: String
    let solarTerm: String?
}

/// Rust 逻辑核心（core/）的 Swift 入口。
///
/// 用 `DAOZAI_RUST=1` 构建时调用复用自岛仔的 Rust 实现；否则走 Swift 备用实现，
/// 保证没有 Rust 工具链时界面也能跑起来。
enum DaozaiCore {
    static var isRustBacked: Bool {
        #if DAOZAI_RUST
        return true
        #else
        return false
        #endif
    }

    static var backendDescription: String {
        #if DAOZAI_RUST
        return "Rust \(String(cString: daozai_core_version()))（复用岛仔）"
        #else
        return "Swift 备用实现（未链接 Rust 核心）"
        #endif
    }

    /// 农历与节气。Rust 实现支持 1901–2100 年并带节气；备用实现用系统农历，不含节气。
    static func lunar(year: Int, month: Int, day: Int, date: Date) -> LunarInfo? {
        #if DAOZAI_RUST
        guard let labelPointer = daozai_lunar_label(Int32(year), UInt32(month), UInt32(day)) else { return nil }
        let label = String(cString: labelPointer)
        daozai_string_free(labelPointer)
        var term: String?
        if let termPointer = daozai_solar_term(Int32(year), UInt32(month), UInt32(day)) {
            term = String(cString: termPointer)
            daozai_string_free(termPointer)
        }
        return LunarInfo(label: label, solarTerm: term)
        #else
        return lunarFallback(date)
        #endif
    }

    /// 邮件验证码（岛仔加权打分算法）。第二阶段接入邮件时使用；备用实现不提供。
    static func extractOTP(subject: String, body: String) -> (code: String, score: Int)? {
        #if DAOZAI_RUST
        var score: Int32 = 0
        guard let pointer = daozai_otp_extract(subject, body, &score) else { return nil }
        let code = String(cString: pointer)
        daozai_string_free(pointer)
        return (code, Int(score))
        #else
        return nil
        #endif
    }

    // 与岛仔 lunar_calendar.rs 的 MONTH_NAMES / DAY_NAMES 一致。
    private static let monthNames = ["正", "二", "三", "四", "五", "六", "七", "八", "九", "十", "十一", "腊"]
    private static let dayNames = [
        "初一", "初二", "初三", "初四", "初五", "初六", "初七", "初八", "初九", "初十",
        "十一", "十二", "十三", "十四", "十五", "十六", "十七", "十八", "十九", "二十",
        "廿一", "廿二", "廿三", "廿四", "廿五", "廿六", "廿七", "廿八", "廿九", "三十",
    ]

    private static func lunarFallback(_ date: Date) -> LunarInfo? {
        let calendar = Calendar(identifier: .chinese)
        let parts = calendar.dateComponents([.month, .day], from: date)
        guard let month = parts.month, let day = parts.day,
              (1...12).contains(month), (1...30).contains(day) else { return nil }
        let leap = parts.isLeapMonth == true ? "闰" : ""
        return LunarInfo(label: "\(leap)\(monthNames[month - 1])月\(dayNames[day - 1])", solarTerm: nil)
    }
}

/// 农历按天缓存：时钟每秒刷新，但农历一天只算一次。
@MainActor
final class LunarCache {
    static let shared = LunarCache()

    private var key = ""
    private var value: LunarInfo?

    func info(for date: Date) -> LunarInfo? {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        let year = parts.year ?? 0, month = parts.month ?? 0, day = parts.day ?? 0
        let nextKey = "\(year)-\(month)-\(day)"
        if nextKey != key {
            key = nextKey
            value = DaozaiCore.lunar(year: year, month: month, day: day, date: date)
        }
        return value
    }
}
