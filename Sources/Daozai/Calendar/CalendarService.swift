import AppKit
import Combine
import EventKit
import SwiftUI

struct AgendaEvent: Identifiable, Equatable {
    var id: String
    var title: String
    var start: Date
    var end: Date
    var isAllDay: Bool
    var location: String
    var calendarTitle: String
    var color: Color
    /// 识别出的线上会议链接（腾讯会议、飞书、钉钉、Zoom、Teams、Google Meet）。
    var meetingURL: URL?
    /// 系统日历里的事件标识（修改、删除用）。
    var eventID: String? = nil
    var calendarID: String = ""
    /// 所在日历允许修改，且不是重复日程（重复日程请在「日历」里改）。
    var editable: Bool = false
    var recurring: Bool = false
    /// 第一条提醒在开始前多少分钟（全天日程为空）。
    var alarmMinutes: Int? = nil

    func isOngoing(at now: Date = Date()) -> Bool { start <= now && now < end }
}

/// 月历的日期计算。周一在前，和岛仔一样。
enum MonthGrid {
    static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.firstWeekday = 2
        c.timeZone = .current
        return c
    }

    static func monthStart(_ date: Date) -> Date {
        let c = calendar
        return c.date(from: c.dateComponents([.year, .month], from: date)) ?? c.startOfDay(for: date)
    }

    /// 月历上的 42 天：从这个月第一天所在那周的周一开始。
    static func days(for month: Date) -> [Date] {
        let c = calendar
        let first = monthStart(month)
        let weekday = c.component(.weekday, from: first) // 1 = 周日
        let offset = (weekday + 5) % 7
        guard let start = c.date(byAdding: .day, value: -offset, to: first) else { return [] }
        return (0..<42).compactMap { c.date(byAdding: .day, value: $0, to: start) }
    }

    /// 日程经过的每一天（yyyy-MM-dd）。结束时间是开区间：正好在零点结束的不算进下一天。最多 62 天。
    static func dayKeys(start: Date, end: Date) -> [String] {
        let c = calendar
        let first = c.startOfDay(for: start)
        let lastMoment = end > start ? end.addingTimeInterval(-1) : start
        let last = c.startOfDay(for: lastMoment)
        var keys: [String] = []
        var day = first
        while day <= last && keys.count < 62 {
            keys.append(DayKey.string(day))
            guard let next = c.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return keys
    }

    /// 某天日程的时间说明：全天 / 跨天 / 09:00–10:00。
    static func timeText(_ event: AgendaEvent, on day: Date) -> String {
        if event.isAllDay { return "全天" }
        let c = calendar
        let startsToday = c.isDate(event.start, inSameDayAs: day)
        let endsToday = c.isDate(event.end.addingTimeInterval(-1), inSameDayAs: day)
        if startsToday && endsToday {
            return "\(Formatters.time.string(from: event.start))–\(Formatters.time.string(from: event.end))"
        }
        if startsToday { return "\(Formatters.time.string(from: event.start)) 开始 · 跨天" }
        if endsToday { return "\(Formatters.time.string(from: event.end)) 结束 · 跨天" }
        return "跨天"
    }
}

/// 新建或修改日程时填的内容。
struct EventDraft: Equatable {
    var id: String?
    var title: String
    var location: String = ""
    var allDay: Bool
    var start: Date
    var end: Date
    var calendarID: String
    /// 开始前多少分钟提醒；空表示不提醒。全天日程提醒在当天 9:00。
    var alarm: Int?

    /// 检查内容，返回要提示给用户的问题。
    func problem() -> String? {
        if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "请填写日程名称" }
        if allDay {
            if MonthGrid.calendar.startOfDay(for: end) < MonthGrid.calendar.startOfDay(for: start) { return "结束日期不能早于开始日期" }
        } else if end <= start {
            return "结束时间必须晚于开始时间"
        }
        return nil
    }
}

struct CalendarError: Error {
    var message: String
}

/// 日程：读取系统「日历」。
///
/// 岛仔 Windows 版自己实现了 CalDAV / Exchange / .ics 导入（calendar.rs）。macOS 的「日历」已经同步了用户在
/// 「系统设置 → 互联网账户」里添加的 iCloud、Google、Exchange、CalDAV 账户，所以这里直接读系统日历（EventKit），
/// 不再单独保存账号密码。
@MainActor
final class CalendarService: ObservableObject {
    enum Access: Equatable {
        case notDetermined
        case granted
        case denied
        case writeOnly
    }

    @Published private(set) var access: Access = .notDetermined
    /// 今天剩余 + 明天的日程，按开始时间排序。
    @Published private(set) var events: [AgendaEvent] = []

    // MARK: 月历
    /// 月历正在显示的月份（当月第一天）。
    @Published private(set) var month = MonthGrid.monthStart(Date())
    @Published private(set) var selectedDay = MonthGrid.calendar.startOfDay(for: Date())
    /// 月历 42 天里每天的日程（yyyy-MM-dd → 日程）。
    @Published private(set) var monthEvents: [String: [AgendaEvent]] = [:]
    /// 上一次翻月的方向（月历左右滑入用）。
    @Published private(set) var monthDirection = 1

    /// 新建日程默认放在哪个日历（空表示系统默认日历）。
    @Published var defaultCalendarID: String = UserDefaults.standard.string(forKey: "defaultCalendarID") ?? "" {
        didSet { UserDefaults.standard.set(defaultCalendarID, forKey: "defaultCalendarID") }
    }
    /// 新建日程默认提前几分钟提醒（-1 = 不提醒）。
    @Published var defaultAlarm: Int = UserDefaults.standard.object(forKey: "defaultEventAlarm") as? Int ?? 15 {
        didSet { UserDefaults.standard.set(defaultAlarm, forKey: "defaultEventAlarm") }
    }

    /// 日程即将开始（提前量由设置决定）。
    var onUpcoming: ((AgendaEvent, Int) -> Void)?
    var reminderLeadMinutes: () -> Int = { 5 }
    var remindersEnabled: () -> Bool = { true }

    private let store = EKEventStore()
    private var observer: NSObjectProtocol?
    private var timer: Timer?
    private var reminded: Set<String> = []
    private var loadedDay: Date?

    func start() {
        access = Self.currentAccess()
        observer = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
        let timer = Timer(timeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer.tolerance = 5
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        reload()
    }

    func stop() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        timer?.invalidate()
        timer = nil
    }

    /// 请求读取日历。系统只会弹一次；之后要去「系统设置」里改。
    func requestAccess() {
        switch access {
        case .denied, .writeOnly:
            Self.openPrivacySettings()
            return
        default:
            break
        }
        store.requestFullAccessToEvents { [weak self] _, _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.access = Self.currentAccess()
                    self.store.reset()
                    self.reload()
                }
            }
        }
    }

    static func openPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
            NSWorkspace.shared.open(url)
        }
    }

    func openCalendarApp(at event: AgendaEvent? = nil) {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iCal") {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    private static func currentAccess() -> Access {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: return .granted
        case .writeOnly: return .writeOnly
        case .denied, .restricted: return .denied
        case .notDetermined: return .notDetermined
        @unknown default: return .denied
        }
    }

    private func tick() {
        let today = Calendar.current.startOfDay(for: Date())
        if loadedDay != today {
            // 过了零点：选中的「今天」跟着换到新的一天。
            if let loadedDay, MonthGrid.calendar.isDate(selectedDay, inSameDayAs: loadedDay) {
                selectedDay = today
                month = MonthGrid.monthStart(today)
            }
            reload()
        } else {
            // 已经结束的日程从列表里去掉。
            let now = Date()
            let remaining = events.filter { $0.end > now }
            if remaining.count != events.count { events = remaining }
        }
        checkReminders()
    }

    func reload() {
        guard access == .granted else {
            events = []
            monthEvents = [:]
            return
        }
        loadMonth()
        let calendar = Calendar.current
        let now = Date()
        let today = calendar.startOfDay(for: now)
        loadedDay = today
        guard let end = calendar.date(byAdding: .day, value: 2, to: today) else { return }
        let predicate = store.predicateForEvents(withStart: today, end: end, calendars: nil)
        let found: [AgendaEvent] = store.events(matching: predicate)
            .filter { $0.endDate > now && $0.status != .canceled }
            .map { Self.agendaEvent($0) }
        // 全天日程放在每天最前面。
        events = found.sorted { lhs, rhs in
            let l = calendar.startOfDay(for: lhs.start), r = calendar.startOfDay(for: rhs.start)
            if l != r { return l < r }
            if lhs.isAllDay != rhs.isAllDay { return lhs.isAllDay }
            return lhs.start < rhs.start
        }
        checkReminders()
    }

    private func checkReminders() {
        guard remindersEnabled() else { return }
        let now = Date()
        let lead = TimeInterval(max(1, reminderLeadMinutes()) * 60)
        for event in events where !event.isAllDay && !reminded.contains(event.id) {
            let until = event.start.timeIntervalSince(now)
            // 只提醒「即将开始」的；错过开始时间超过 1 分钟就不再提醒。
            if until <= lead && until > -60 {
                reminded.insert(event.id)
                onUpcoming?(event, max(0, Int((until / 60).rounded(.up))))
            }
        }
        if reminded.count > 200 { reminded.removeAll() }
    }

    // MARK: - 月历

    func showMonth(offset: Int) {
        guard offset != 0, let next = MonthGrid.calendar.date(byAdding: .month, value: offset, to: month) else { return }
        monthDirection = offset > 0 ? 1 : -1
        month = MonthGrid.monthStart(next)
        // 换月时选中同一天（没有这一天就选最后一天），选中的日子始终在当前月里。
        let c = MonthGrid.calendar
        let day = c.component(.day, from: selectedDay)
        let count = c.range(of: .day, in: .month, for: month)?.count ?? 28
        selectedDay = c.date(byAdding: .day, value: min(day, count) - 1, to: month) ?? month
        loadMonth()
    }

    func select(_ day: Date) {
        let c = MonthGrid.calendar
        let start = c.startOfDay(for: day)
        if !c.isDate(start, equalTo: month, toGranularity: .month) {
            monthDirection = start > month ? 1 : -1
            month = MonthGrid.monthStart(start)
            loadMonth()
        }
        selectedDay = start
    }

    func showToday() { select(Date()) }

    func events(on day: Date) -> [AgendaEvent] { monthEvents[DayKey.string(day)] ?? [] }

    func loadMonth() {
        guard access == .granted else { return }
        let days = MonthGrid.days(for: month)
        guard let first = days.first, let last = days.last,
              let end = MonthGrid.calendar.date(byAdding: .day, value: 1, to: last) else { return }
        let predicate = store.predicateForEvents(withStart: first, end: end, calendars: nil)
        var map: [String: [AgendaEvent]] = [:]
        for event in store.events(matching: predicate) where event.status != .canceled {
            let item = Self.agendaEvent(event)
            for key in MonthGrid.dayKeys(start: item.start, end: item.end) {
                map[key, default: []].append(item)
            }
        }
        for key in map.keys {
            map[key]?.sort { lhs, rhs in
                if lhs.isAllDay != rhs.isAllDay { return lhs.isAllDay }
                return lhs.start < rhs.start
            }
        }
        monthEvents = map
    }

    // MARK: - 新建、修改、删除

    /// 可以写入的日历。
    var writableCalendars: [(id: String, title: String, color: Color)] {
        guard access == .granted || access == .writeOnly else { return [] }
        return store.calendars(for: .event)
            .filter { $0.allowsContentModifications }
            .sorted { (($0.source?.title ?? ""), $0.title) < (($1.source?.title ?? ""), $1.title) }
            .map { (id: $0.calendarIdentifier, title: $0.title, color: Color(nsColor: $0.color)) }
    }

    /// 新建日程用哪个日历：设置里选的，否则系统默认日历。
    var newEventCalendarID: String {
        if !defaultCalendarID.isEmpty, store.calendar(withIdentifier: defaultCalendarID)?.allowsContentModifications == true {
            return defaultCalendarID
        }
        return store.defaultCalendarForNewEvents?.calendarIdentifier ?? writableCalendars.first?.id ?? ""
    }

    func save(_ draft: EventDraft) throws {
        if let problem = draft.problem() { throw CalendarError(message: problem) }
        guard access == .granted || access == .writeOnly else { throw CalendarError(message: "没有日历权限，请先允许访问日历") }
        let event: EKEvent
        if let id = draft.id {
            guard let existing = store.event(withIdentifier: id) else { throw CalendarError(message: "这个日程已经不在了") }
            event = existing
        } else {
            event = EKEvent(eventStore: store)
        }
        guard let calendar = store.calendar(withIdentifier: draft.calendarID) ?? store.defaultCalendarForNewEvents,
              calendar.allowsContentModifications else {
            throw CalendarError(message: "这个日历不能写入，请换一个日历")
        }
        let c = MonthGrid.calendar
        event.title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedLocation = draft.location.trimmingCharacters(in: .whitespacesAndNewlines)
        event.location = trimmedLocation.isEmpty ? nil : trimmedLocation
        event.calendar = calendar
        event.isAllDay = draft.allDay
        if draft.allDay {
            let first = c.startOfDay(for: draft.start)
            let last = c.startOfDay(for: max(draft.end, draft.start))
            event.startDate = first
            event.endDate = c.date(byAdding: .second, value: 86399, to: last) ?? last
        } else {
            event.startDate = draft.start
            event.endDate = draft.end
        }
        event.alarms = nil
        if let minutes = draft.alarm {
            // 全天日程：当天 9:00 提醒（和岛仔本机日程一样）。
            event.addAlarm(EKAlarm(relativeOffset: draft.allDay ? 9 * 3600 : -Double(minutes * 60)))
        }
        do {
            try store.save(event, span: .thisEvent, commit: true)
        } catch {
            throw CalendarError(message: "保存失败：\(error.localizedDescription)")
        }
        reload()
    }

    /// 日历里是不是已经有这个日程（同名、开始时间相差不到一分钟）。邮件里的会议邀请用它判断要不要显示「加入日程」。
    func contains(title: String, start: Date) -> Bool {
        guard access == .granted else { return false }
        let predicate = store.predicateForEvents(withStart: start.addingTimeInterval(-60), end: start.addingTimeInterval(60), calendars: nil)
        return store.events(matching: predicate).contains { event in
            event.title == title && abs(event.startDate.timeIntervalSince(start)) < 60
        }
    }

    func delete(_ id: String) throws {
        guard let event = store.event(withIdentifier: id) else { return }
        do {
            try store.remove(event, span: .thisEvent, commit: true)
        } catch {
            throw CalendarError(message: "删除失败：\(error.localizedDescription)")
        }
        reload()
    }

    private static func agendaEvent(_ event: EKEvent) -> AgendaEvent {
        let color: Color = event.calendar.map { Color(nsColor: $0.color) } ?? .accentColor
        let recurring = event.hasRecurrenceRules || event.isDetached
        let offset = event.alarms?.first.map { $0.relativeOffset }
        return AgendaEvent(
            id: "\(event.calendarItemIdentifier)@\(Int(event.startDate.timeIntervalSince1970))",
            title: (event.title ?? "").isEmpty ? "（无标题）" : event.title,
            start: event.startDate,
            end: event.endDate,
            isAllDay: event.isAllDay,
            location: event.location ?? "",
            calendarTitle: event.calendar?.title ?? "",
            color: color,
            meetingURL: MeetingLink.find(in: [event.url?.absoluteString, event.location, event.notes]),
            eventID: event.eventIdentifier,
            calendarID: event.calendar?.calendarIdentifier ?? "",
            editable: (event.calendar?.allowsContentModifications ?? false) && !recurring && event.eventIdentifier != nil,
            recurring: recurring,
            alarmMinutes: event.isAllDay ? nil : offset.map { max(0, Int((-$0 / 60).rounded())) }
        )
    }
}

enum MeetingLink {
    private static let pattern = try! NSRegularExpression(
        pattern: #"https?://[^\s<>"'）)]*(?:meeting\.tencent\.com|voovmeeting\.com|vc\.feishu\.cn|feishu\.cn/[^\s]*meeting|larksuite\.com|dingtalk\.com|zoom\.us|zoom\.com\.cn|teams\.microsoft\.com|teams\.live\.com|meet\.google\.com|webex\.com)[^\s<>"'）)]*"#,
        options: [.caseInsensitive]
    )

    static func find(in texts: [String?]) -> URL? {
        for text in texts.compactMap({ $0 }) where !text.isEmpty {
            let range = NSRange(text.startIndex..., in: text)
            if let match = pattern.firstMatch(in: text, range: range), let r = Range(match.range, in: text) {
                return URL(string: String(text[r]))
            }
        }
        return nil
    }
}
